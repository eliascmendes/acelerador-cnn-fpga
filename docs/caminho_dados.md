# Caminho de dados das convoluções (M2.4, passos 1 e 2)

O caminho de dados liga o controlador das convoluções, a memória de parâmetros, os buffers de ativação, as 16 MACs, a requantização e o *pooling* 2 × 2 fundido. No passo 2 ele encadeia, para cada imagem, a conv1 e a conv2: lê a imagem de 28 × 28 do buffer, grava o pool1 (6 × 14 × 14), lê o pool1 do buffer e grava o pool2 (16 × 5 × 5), os dois mapas bit a bit iguais à referência em C, que por sua vez coincide bit a bit com o *golden model* em Python. Os módulos são `rtl/requant.sv` e `rtl/conv_datapath.sv`, os bancos de testes são `tb/tb_requant.sv`, `tb/tb_conv1.sv` e `tb/tb_conv2.sv` e a verificação roda no Icarus Verilog 12 com `make sim-requant`, `make sim-requant-bug`, `make sim-conv1`, `make sim-conv1-bug`, `make sim-conv2` e `make sim-conv2-bug`.

O passo 1 cobriu a conv1 isolada (`CONV1_ONLY = 1` no caminho de dados). O passo 2 acrescenta a conv2 no modo padrão (`CONV1_ONLY = 0`), com as duas camadas encadeadas por imagem; as camadas densas fc1, fc2 e fc3 ficam para o passo seguinte da M2.4. O controlador já era o mesmo `ctrl_conv`, cujo parâmetro `CONV1_ONLY` tem valor padrão 0 e emite a sequência completa de 8.400 + 24.000 = 32.400 ciclos.

## Requantização

A conta, igual à da [especificação numérica](especificacao_numeros.md) e à da referência em C:

```
y = limitar( ((acc + bias) * M0 + 2^(SHIFT-1)) >>> SHIFT , 0 , 127 )
```

`acc` é o acumulador do MAC (int32 com sinal, sem o viés), `bias` é o viés int32 com sinal do canal e `m0` é o multiplicador da camada, com 31 bits de magnitude em porta de 32 bits com sinal, lido de `mem/quant_params.json` (conv1: 1.640.912.633; conv2: 1.323.818.692). `SHIFT` é parâmetro do módulo (R = 40 nas quatro camadas requantizadas), sem número mágico no corpo.

A interface do `requant` mudou no passo 2: `M0` deixou de ser parâmetro e passou a ser a entrada `m0` (32 bits com sinal), para que o mesmo multiplicador de 64 bits seja reutilizado pela conv1 e pela conv2. O caminho de dados escolhe o M0 pelo `layer` do grupo, registrado no contexto do estágio 2; o `tb/tb_requant.sv` continua injetando o M0 da conv1 na entrada e confere os mesmos 1.585 casos.

A aritmética é feita em 64 bits com sinal, com extensão de sinal explícita nos três operandos (`acc64`, `bias64`, `m064`). A largura do produto inclui o viés: |acc| ≤ N × 127 × 127 e |bias| ≤ o maior viés da camada em `mem/`. O caso mais largo é a fc1, com (400 × 127 × 127 + 481) × 2.045.994.442 = 13.200.921.865.333.802, que ocupa 54 bits de magnitude e 55 bits na representação com sinal; na conv1, (403.225 + 6.426) × 1.640.912.633 = 672.201.501.021.083, 50 bits de magnitude. M0 < 2^31, isto é, 31 bits de magnitude em porta de 32 bits com sinal; os valores da conv1 e da conv2, 1.640.912.633 e 1.323.818.692, estão abaixo de 2^31 = 2.147.483.648. Os 64 bits implementados comportam as quatro camadas requantizadas com folga. O deslocamento é aritmético (`>>>`), que para valores negativos equivale ao piso da divisão por 2^40, o mesmo `floor_shift` da referência. A soma de 2^39 antes do deslocamento arredonda para o inteiro mais próximo; o limite inferior em 0 aplica a ReLU e o superior em 127 satura a faixa INT8.

A saída é registrada: `valid_out` acompanha `valid_in` um ciclo depois, o que deixa a requantização em um estágio próprio do caminho de dados. O módulo é parametrizável em `ACC_W` e `SHIFT` e já é usado tal como está pela conv2; será reutilizado pela fc1 e pela fc2 nos passos seguintes, cada uma fornecendo o seu `m0`.

O viés entra aqui, e não no acumulador, para que o acumulador do MAC comece em zero e o produto escalar fique inteiro dentro da MAC.

## Estrutura do caminho de dados

```
                 pedido (ciclo n)                 resposta (ciclo n+1)
ctrl_conv ──┬──> param_mem ── peso ────┐
            ├──> act_buf   ── 16 bytes ┘
            │                         │
            └── comando + layer ──> s1 ──> 16 × mac_int8 ──> s2 ──> 16 × requant ──> s3 ──> pooling 2×2 ──> escoamento ──> act_buf (POOL1 ou POOL2)
```

As duas memórias respondem um ciclo depois do pedido. No ciclo do pedido o controlador também emite `mac_clr`, `mac_en`, `lane_mask` e o contexto do grupo (`ch`, `row`, `grp`, `term`, `layer`); o estágio `s1` registra esse comando e o entrega no ciclo em que o peso e as ativações do pedido chegam. É o registro que `docs/controlador_conv.md` deixava como requisito da M2.4. O `layer` acompanha o contexto até `s2` (escolha do `m0`) e `s3` (destino do *pooling* e do escoamento).

| Ciclo | O que acontece |
|---|---|
| n | o controlador pede peso e 16 ativações e emite o comando do termo, com o `layer` |
| n+1 | as memórias devolvem os dados; `s1` entrega o comando registrado; o viés do canal é registrado em `bias_r` |
| n+2 | a MAC acumulou o termo; no último termo do grupo (`term = 24` na conv1, `149` na conv2) sobe `valid_in` das requantizações apenas nas pistas habilitadas pelo `lane_mask` (16 ou 12 na conv1, 10 na conv2), com o `m0` da camada |
| n+3 | a requantização devolve `y` (0..127); o *pooling* junta os pares de pistas em máximos de coluna |
| n+4 | em linha ímpar do mapa, os bytes da linha do pool saem para o `act_buf`, um por ciclo, enquanto o grupo seguinte já acumula |

### Máscara das pistas e janela de *pooling*

A pista i das 16 MACs calcula a coluna `grp*16 + i` da linha `row`. O *pooling* é fundido: a linha par do mapa de saída guarda em `pmax` o maior de cada par de colunas e a linha ímpar combina `pmax` com o seu par, gravando o pool. Os mapas de saída da conv1 (6 × 28 × 28) e da conv2 (16 × 10 × 10) nunca são gravados, como `docs/buffers_ativacao.md` prevê.

Na **conv1**, com o grupo 0 (pistas 0..15) saem 8 colunas do pool1; com o grupo 1 só 12 pistas são válidas (`lane_mask = 0fff`) e saem as 6 colunas restantes. Na **conv2**, cada linha tem 10 saídas e 1 grupo por linha (`lane_mask = 03ff`, pistas 0..9 ativas); 5 pares alimentam 5 colunas do pool2. O par de pistas só alimenta o *pooling* quando as duas estão ativas (`s3_mask[2j] && s3_mask[2j+1]`), o que descarta as pistas desabilitadas sem lógica de borda separada. Os registradores `pmax` e `prow` (14 posições, o maior dos dois mapas) são compartilhados pelas duas camadas.

O *pooling* usa `s3_layer`: na conv1, o último termo do grupo é 24 e o escoamento sai do mapa `POOL1` (base 784, passo 196 por canal, 14 por linha); na conv2, o último termo é 149 e o escoamento sai do mapa `POOL2` (base 1960, passo 25 por canal, 5 por linha). O `s2_end` do estágio 2 compara o termo com 24 ou 149 conforme o `layer` do grupo; sem essa diferença a conv2 requantizaria no termo 24 e o pool2 ficaria errado.

### Escoamento e fim

A linha do pool1 tem 14 bytes e a do pool2 tem 5 bytes, e o `act_buf` tem uma única porta de escrita de 1 byte por ciclo. Quando a linha ímpar fecha, na conv1 os bytes são escoados nos ciclos seguintes (8 do grupo 0, 6 do grupo 1); na conv2 são 5 bytes. O escoamento não custa ciclos de leitura: corre em paralelo ao grupo seguinte. Os bytes ficam em registradores (`pmax`, `prow`), e não em blocos M10K; a inferência de M10K para o `act_buf` é assunto da síntese (M2.5).

`done` sai quando o último grupo da última camada da sequência chega ao estágio de *pooling* e o escoamento termina, isto é, com o pool completo no `act_buf`: no modo `CONV1_ONLY = 1`, no último grupo da conv1 (canal 5, linha 27, grupo 1); no modo padrão, no último grupo da conv2 (canal 15, linha 9, grupo 0). `busy` sobe no aceite do `start` e fica alto em todos os ciclos seguintes, inclusive no ciclo em que `done` sobe; só desce no ciclo seguinte, sem lacuna: cobre a leitura, os três ciclos em que o último grupo ainda atravessa a memória, a MAC e a requantização depois do último pedido, e o escoamento. Um pulso de `start` com `busy = 1` (ou, de forma equivalente, com o registro de execução `run` em 1) é ignorado por inteiro: não chega ao controlador, não zera `drain_left`, não zera `pool_writes` e não encurta o escoamento; a mesma condição de aceite (`start` com `run = 0`) vale para o controlador, para o registro de execução, para o escoamento e para o contador de bytes. A porta da imagem fica fechada enquanto `busy = 1`. A imagem é escrita pela porta de 1 byte antes do `start`; no sistema completo será a carga da M3.1.

### Encadeamento da conv1 e da conv2

No modo padrão (`CONV1_ONLY = 0`), o controlador passa dos 8.400 pedidos da conv1 para os 24.000 da conv2 sem ciclo morto: a `layer` muda de 0 para 1 no ciclo seguinte ao último pedido da conv1. O último grupo da conv1 e o escoamento do pool1 atravessam o caminho em paralelo aos primeiros pedidos da conv2, de modo que o total entre o `start` e o `done` é 8.400 + 24.000 + 3 + 5 = 32.408 ciclos. A conv2 lê o `pool1` que a conv1 acabou de gravar no `act_buf` e grava o `pool2` no mesmo buffer; não há cópia intermediária.

### Contagem de ciclos

A ordem adotada (hipótese 2) gasta 8.400 ciclos de leitura na conv1 (6 canais × 28 linhas × 2 grupos × 25 termos) e 24.000 na conv2 (16 canais × 10 linhas × 1 grupo × 150 termos), 32.400 no total. O banco mede os ciclos entre o aceite do `start` e o ciclo em que `done` sobe, que somam:

| Medida | Ciclos |
|---|---:|
| leitura da conv1 e da conv2 na ordem adotada (8.400 + 24.000) | 32.400 |
| latência depois do último pedido: memória, MAC e requantização | 3 |
| escoamento dos 5 bytes da última linha do pool2 | 5 |
| medido entre o `start` e o `done`, mínimo e máximo nas 100 imagens | 32.400 + 3 + 5 = 32.408 |

A diferença de 8 ciclos é a mesma nas 100 imagens (mínimo = máximo = 32.408) e não é leitura a mais. O ponto de contagem é explícito: o intervalo começa no aceite do `start` e termina no ciclo em que `done` sobe. Dentro do encadeamento, os ciclos com `layer = 1` (a parte da conv2, sem o ciclo do pulso `done`) somam 24.008 = 24.000 + 3 + 5 em todas as 100 imagens. Os 24.000 ciclos de leitura da conv2 são a estimativa analítica da ordem adotada (160 grupos × 150 termos); os 8 ciclos a mais são os 3 de latência depois do último pedido e os 5 do escoamento das 5 colunas da última linha do pool2. A conv1 isolada (`CONV1_ONLY = 1`) tinha 8.409 = 8.400 + 3 + 6, com 6 bytes de escoamento do pool1; no encadeamento esse escoamento da conv1 corre em paralelo à conv2 e não soma ao total. O banco imprime as parcelas lado a lado e reprova se o número medido passar de 32.400 + 64.

## Formato dos vetores

`sim/vetores/pool1_ref.mem`, gravado pela referência em C (`make vetores-pool1`), no formato `$readmemh`:

- 117.600 valores, um por linha, dois dígitos hexadecimais, 8 bits com sinal em complemento de dois;
- ordem `[img][canal][linha][col]`: 6 canais × 14 × 14 = 1.176 valores por imagem e 100 × 1.176 = 117.600 valores no lote;
- cabeçalho com a ordem e o comando que gerou o arquivo;
- a soma de controle impressa pela exportação é 1.284.848.

`sim/vetores/pool2_ref.mem`, gravado pela referência em C (`make vetores-pool2`), no mesmo formato `$readmemh`:

- 40.000 valores, um por linha, dois dígitos hexadecimais, 8 bits com sinal em complemento de dois;
- ordem `[img][canal][linha][col]`: 16 canais × 5 × 5 = 400 valores por imagem e 100 × 400 = 40.000 valores no lote;
- cabeçalho com a ordem e o comando que gerou o arquivo;
- a soma de controle impressa pela exportação é 385.722.

A opção `--exportar-pool2` foi acrescentada à referência em C no passo 2, ao lado de `--exportar-pool1`, e não altera a saída padrão (`sw/lenet5_int8 mem 30`: 0 de 1.000 logits divergentes, APROVADO, checksum das predições 13454).

`sim/vetores/requant_conv1.mem`, gravado por `scripts/gerar_vetores_requant.py` a partir de `mem/quant_params.json`:

- uma palavra de 72 bits por linha, em 18 dígitos hexadecimais: `acc[71:40]`, `bias[39:8]`, `y[7:0]`;
- 1.585 casos com semente fixa (20261211), cobrindo toda a faixa do acumulador, a saturação nos dois extremos, a borda da ReLU e casos em que arredondar e truncar diferem.

Os três arquivos ficam em `sim/vetores/`, fora de `mem/`, que não é alterado. Outro caminho confere o vetor do pool1 sem usar o código do C: `scripts/conferir_pool1.py` recalcula o pool1 das 100 imagens direto de `mem/`, valor a valor.

## Verificação

```bash
make vetores-pool1      # grava sim/vetores/pool1_ref.mem pela referência em C
make vetores-pool2      # grava sim/vetores/pool2_ref.mem pela referência em C
make vetores-requant    # grava sim/vetores/requant_conv1.mem
make conferir-pool1     # recalcula o pool1 direto de mem/ e compara com o vetor
make sim-requant        # RTL correto: TEST PASSED, 3172 verificações, 0 erros, vvp 0
make sim-requant-bug    # falha injetada: TEST FAILED, 216 erros, vvp 1
make sim-conv1          # RTL correto: TEST PASSED, 118000 verificações, 0 erros, vvp 0
make sim-conv1-bug      # falha injetada só em conv_datapath.sv: TEST FAILED, 36744 erros, vvp 1
make sim-conv2          # RTL correto: TEST PASSED, 40400 verificações, 0 erros, vvp 0
make sim-conv2-bug      # falha injetada só em conv_datapath.sv: TEST FAILED, 17189 erros, vvp 1
```

Confirmação independente do vetor do pool1:

```text
imagens: 100; canais: 6; pool1 por imagem: 1176
valores conferidos: 117600
divergencias: 0
resultado: APROVADO
```

Log do RTL correto da requantização, `sim/logs/requant_ok.log`:

```text
requantizacao da conv1: M0 = 1640912633, SHIFT = 40
casos aplicados: 1585
Verificacoes: 3172 | Erros: 0
 *** TEST PASSED ***
Código de saída do vvp: 0
```

Log da falha injetada na requantização, `sim/logs/requant_bug.log` (sem a parcela 2^39, a divisão trunca):

```text
DIVERGENCIA: caso 173 (acc=62512 bias=-2277): esperado 90, obtido 89
DIVERGENCIA: caso 191 (acc=69439 bias=-1315): esperado 102, obtido 101
...
Verificacoes: 3172 | Erros: 216
 *** TEST FAILED (216 erros) ***
Código de saída do vvp: 1
```

Log do RTL correto do caminho de dados, `sim/logs/conv1_ok.log`:

```text
conv1 com 16 MACs, ordem adotada (hipotese 2): 336 grupos x 25 termos

ciclos entre o start e o done, por imagem:
  minimo: 8409 | maximo: 8409 | media: 8409.00 | soma: 840900
  leitura da conv1 na ordem adotada: 8400 (336 grupos x 25 termos)
  6 canais x 28 linhas x 2 grupos x 25 termos = 8.400 ciclos
  diferenca: 9 ciclos por imagem = 3 de latencia depois do ultimo
  pedido (memoria, MAC e requantizacao) mais 6 do escoamento dos
  ultimos bytes do pool1: 8.400 + 3 + 6 = 8.409
  ponto de contagem: aceite do start e ciclo em que done sobe

ocupacao: busy conferido a cada ciclo entre o start e o done,
          sem lacuna, e start espurio (ciclo 100) ignorado em cada imagem

pool1: 117600 valores conferidos (100 imagens x 1176 bytes)
Verificacoes: 118000 | Erros: 0
 *** TEST PASSED ***
Código de saída do vvp: 0
```

Log da falha injetada no caminho de dados, `sim/logs/conv1_bug.log` (janela do *pooling* deslocada em uma pista, macro aplicada só a `rtl/conv_datapath.sv`):

```text
DIVERGENCIA: img 0 pool1[30] (canal 0 linha 2 col 2): esperado 04, obtido 0d
DIVERGENCIA: img 0 pool1[31] (canal 0 linha 2 col 3): esperado 12, obtido 16
DIVERGENCIA: img 0 pool1[32] (canal 0 linha 2 col 4): esperado 16, obtido 10
...
  imagem 0: 311 de 1176 valores do pool1 divergentes
...
  imagem 99: 377 de 1176 valores do pool1 divergentes

ocupacao: busy conferido entre o start e o done; ha divergencias acima,
          ver as mensagens por imagem nas linhas anteriores

pool1: 117600 valores conferidos (100 imagens x 1176 bytes)
Verificacoes: 118000 | Erros: 36744
 *** TEST FAILED (36744 erros) ***
FATAL: tb/tb_conv1.sv:287: testbench detectou divergencia no pool1
Código de saída do vvp: 1
```

Log do RTL correto do caminho de dados completo das convoluções, `sim/logs/conv2_ok.log` (conv1 e conv2 encadeadas, `CONV1_ONLY = 0`):

```text
conv1 + conv2 com 16 MACs, ordem adotada (hipotese 2):
  conv1: 336 grupos x 25 termos = 8.400 ciclos de leitura
  conv2: 160 grupos x 150 termos = 24.000 ciclos de leitura

ciclos entre o start e o done, por imagem:
  minimo: 32408 | maximo: 32408 | media: 32408.00 | soma: 3240800
  leitura da conv1 + conv2 na ordem adotada: 32400 (8.400 + 24.000)
  diferenca: 8 ciclos por imagem = 3 de latencia depois do ultimo
  pedido (memoria, MAC e requantizacao) mais 5 do escoamento dos
  ultimos bytes do pool2: 8.400 + 24.000 + 3 + 5 = 32.408

ciclos da conv2 dentro do encadeamento:
  minimo: 24008 | maximo: 24008 (24.000 de leitura + 3 + 5)

ocupacao: busy conferido a cada ciclo entre o start e o done,
          sem lacuna, e start espurio ignorado em cada imagem
          (pulsos no ciclo 100 e no ciclo 32403, durante o escoamento)

pool2: 40000 valores conferidos (100 imagens x 400 bytes)
Verificacoes: 40400 | Erros: 0
 *** TEST PASSED ***
Código de saída do vvp: 0
```

O log traz também a linha de `ocupacao` (busy conferido a cada ciclo entre o start e o done, sem lacuna, e start espúrio ignorado em cada imagem, com os dois pulsos aplicados no ciclo 100 e no ciclo 32.403, dentro do escoamento do pool2) e as contas de cada camada, `6 canais x 28 linhas x 2 grupos x 25 termos = 8.400` e `16 canais x 10 linhas x 1 grupo x 150 termos = 24.000`.

Log da falha injetada no caminho de dados da conv2, `sim/logs/conv2_bug.log` (modo encadeado; a conv2 requantiza com o M0 da conv1, macro aplicada só a `rtl/conv_datapath.sv`):

```text
DIVERGENCIA: img 0 pool2[4] (canal 0 linha 0 col 4): esperado 02, obtido 03
DIVERGENCIA: img 0 pool2[5] (canal 0 linha 1 col 0): esperado 10, obtido 14
DIVERGENCIA: img 0 pool2[6] (canal 0 linha 1 col 1): esperado 0b, obtido 0e
...
  imagem 0: 163 de 400 valores do pool2 divergentes
...
  imagem 99: 182 de 400 valores do pool2 divergentes

ocupacao: busy conferido entre o start e o done; ha divergencias acima,
          ver as mensagens por imagem nas linhas anteriores

pool2: 40000 valores conferidos (100 imagens x 400 bytes)
Verificacoes: 40400 | Erros: 17189
 *** TEST FAILED (17189 erros) ***
FATAL: tb/tb_conv2.sv:313: testbench detectou divergencia no pool2
Código de saída do vvp: 1
```

As 40.400 verificações do banco da conv2 são 40.000 valores do pool2 (100 × 400, um a um) mais 4 por imagem: os 1.576 bytes gravados no total (1.176 do pool1 + 400 do pool2), o pulso único de `done`, o limite de ciclos e a ocupação (`busy` sem lacuna do `start` ao `done`). Em cada imagem são aplicados dois pulsos de `start` com o caminho ocupado, um estável por um ciclo no ciclo 100 e outro no ciclo 32.403 (durante o escoamento do pool2); os dois tem de ser ignorados, sem apagar a contagem de bytes nem antecipar o `done`. O mesmo vale para o banco da conv1, que aplica um pulso no ciclo 100. A linha de resumo sobre os pulsos só afirma que foram ignorados quando o teste termina com 0 erros; havendo divergência, o resumo apenas aponta as mensagens por imagem das linhas anteriores, sem atribuir a falha ao teste de `start` espúrio (na falha injetada, os resultados na imagem 0 são idênticos com e sem os pulsos, e a soma das divergências dos mapas explica o total de erros). As 118.000 verificações do passo 1 são 117.600 valores do pool1 (100 × 1.176, um a um) mais 4 por imagem: os 1.176 bytes gravados, o pulso único de `done`, o limite de ciclos e a ocupação. As 3.172 da requantização são 1.585 casos com `y` e `valid_out` conferidos cada, mais 2 de retenção no fim.

São dois códigos de saída por alvo, e o critério de pronto usa os dois: o do `vvp` (0 no RTL correto, 1 na falha injetada, gravado no log) e o do `make` (0 quando o alvo reproduz o resultado esperado, inclusive a reprovação no `-bug`; diferente de 0 se o teste divergir do esperado). O alvo `sim-conv1-bug` confere ainda que a linha `*** TEST FAILED (N erros) ***` aparece com N > 0, de modo que uma falha injetada que passasse também reprovaria o `make`. A contagem de 36.744 erros é só da falha do *pooling* da conv1: com a macro aplicada aos seis módulos RTL, o mesmo comando contava 81.062 erros, somando as falhas dos outros módulos, o que não demonstra nada sobre o *pooling*. No modo encadeado (`CONV1_ONLY = 0`), a macro em `rtl/conv_datapath.sv` injeta outra falha: a conv2 usa o M0 da conv1 (1.640.912.633 no lugar de 1.323.818.692). A conv1 e o pool1 não são tocados por essa escolha, e o erro aparece só no pool2; os 17.189 erros ficam nos 40.000 valores do pool2 comparados no log `conv2_bug.log`. A contagem de erros do `sim-conv2` (0) e a do `sim-conv2-bug` (17.189) são as do `vvp`, como nos demais alvos.

Como conferência da correção de ocupação, o mesmo banco foi recompilado com a expressão de `busy` anterior (`c_busy | drain_we | end_seen`, sem o registro de execução): reprovou nas 100 imagens com `busy caiu em 3 ciclos entre o start e o done`, exatamente a lacuna que liberava a porta da imagem antes do fim do escoamento.

## Opções de síntese (não executadas)

Não houve síntese desta etapa. Nenhum projeto Quartus inclui `conv_datapath.sv`: os dois projetos do repositório (`quartus/mac_int8.*` e `quartus/estimativa/`) são os da MAC e do arranjo de 16 MACs, já sintetizados nas metas anteriores. A síntese do caminho de dados, com a inferência de M10K para o `act_buf` e a conferência de Fmax a 50 MHz, é a M2.5.

## O que fica de fora

- as camadas densas fc1, fc2 e fc3: a fc1 e a fc2 reutilizam `requant` com os seus `m0`; a fc3 não é requantizada, entrega os dez logits em int32 e a classe é o maior valor. Juntas, cobrem os 4.004 ciclos restantes da sequência de leitura.
- argmax e saída da inferência.
- Síntese, Fmax, ocupação em M10K e medição na placa.
- A carga da imagem pelo mecanismo de memória (M3.1): aqui o testbench escreve os 784 bytes pela porta de escrita.

## O que isto permite descrever no TCC

- Capítulo 3, seção de arquitetura do acelerador: a organização do caminho de dados das convoluções (conv1 e conv2 encadeadas), com o registro do comando alinhado à latência de 1 ciclo das memórias, a requantização em ponto fixo com o `m0` escolhido pelo `layer`, o *pooling* 2 × 2 fundido e os 32.408 ciclos medidos do par de convoluções, descritos como **implementados e verificados em simulação**.
- Capítulo 4, seção de implementação e verificação funcional: as duas convoluções completas, com 117.600 valores do pool1 e 40.000 valores do pool2 conferidos bit a bit nas 100 imagens e as falhas injetadas demonstrando que os bancos reprovam. A comporta da seção continua fechada porque exige a rede inteira e a equivalência bit a bit de ponta a ponta (camadas densas ainda fora do caminho de dados).
