# Caminho de dados da conv1 (M2.4, passo 1)

O caminho de dados liga o controlador das convoluções, a memória de parâmetros, os buffers de ativação, as 16 MACs, a requantização e o *pooling* 2 × 2 fundido, no recorte da conv1. Para cada imagem de 28 × 28 ele produz o mapa do pool1 (6 × 14 × 14) bit a bit igual à referência em C, que por sua vez coincide bit a bit com o *golden model* em Python. Os módulos são `rtl/requant.sv` e `rtl/conv_datapath.sv`, os bancos de testes são `tb/tb_requant.sv` e `tb/tb_conv1.sv` e a verificação roda no Icarus Verilog 12 com `make sim-requant`, `make sim-requant-bug`, `make sim-conv1` e `make sim-conv1-bug`.

O passo cobre a conv1. A conv2 e as camadas densas ficam para os passos seguintes da M2.4; o controlador é instanciado com `CONV1_ONLY = 1`, um parâmetro acrescentado com valor padrão 0, de modo que a sequência de 32.400 ciclos já verificada continua idêntica.

## Requantização

A conta, igual à da [especificação numérica](especificacao_numeros.md) e à da referência em C:

```
y = limitar( ((acc + bias) * M0 + 2^(SHIFT-1)) >>> SHIFT , 0 , 127 )
```

`acc` é o acumulador do MAC (int32 com sinal, sem o viés), `bias` é o viés int32 com sinal do canal e `M0` e `SHIFT` são parâmetros do módulo, sem número mágico no corpo. O valor padrão é o da conv1, lido de `mem/quant_params.json`: M0 = 1.640.912.633, SHIFT = 40.

A aritmética é feita em 64 bits com sinal, com extensão de sinal explícita nos três operandos (`acc64`, `bias64`, `m064`). A largura do produto inclui o viés: |acc| ≤ N × 127 × 127 e |bias| ≤ o maior viés da camada em `mem/`. O caso mais largo é a fc1, com (400 × 127 × 127 + 481) × 2.045.994.442 = 13.200.921.865.333.802, que ocupa 54 bits de magnitude e 55 bits na representação com sinal; na conv1, (403.225 + 6.426) × 1.640.912.633 = 672.201.501.021.083, 50 bits de magnitude. M0 < 2^31, isto é, 31 bits de magnitude e 32 bits na representação com sinal; o valor da conv1, 1.640.912.633, está abaixo de 2^31 = 2.147.483.648. Os 64 bits implementados comportam as quatro camadas requantizadas com folga. O deslocamento é aritmético (`>>>`), que para valores negativos equivale ao piso da divisão por 2^40, o mesmo `floor_shift` da referência. A soma de 2^39 antes do deslocamento arredonda para o inteiro mais próximo; o limite inferior em 0 aplica a ReLU e o superior em 127 satura a faixa INT8.

A saída é registrada: `valid_out` acompanha `valid_in` um ciclo depois, o que deixa a requantização em um estágio próprio do caminho de dados. O módulo é parametrizável em `ACC_W`, `M0` e `SHIFT`, para ser reutilizado tal como está pela conv2, pela fc1 e pela fc2 nos passos seguintes.

O viés entra aqui, e não no acumulador, para que o acumulador do MAC comece em zero e o produto escalar fique inteiro dentro da MAC.

## Estrutura do caminho de dados

```
                 pedido (ciclo n)                 resposta (ciclo n+1)
ctrl_conv ──┬──> param_mem ── peso ────┐
            ├──> act_buf   ── 16 bytes ┘
            │                         │
            └── comando ──> s1 (registro) ──> 16 × mac_int8 ──> s2 ──> 16 × requant ──> s3 ──> pooling 2×2 ──> escoamento ──> act_buf (POOL1)
```

As duas memórias respondem um ciclo depois do pedido. No ciclo do pedido o controlador também emite `mac_clr`, `mac_en`, `lane_mask` e o contexto do grupo (`ch`, `row`, `grp`, `term`); o estágio `s1` registra esse comando e o entrega no ciclo em que o peso e as ativações do pedido chegam. É o registro que `docs/controlador_conv.md` deixava como requisito da M2.4.

| Ciclo | O que acontece |
|---|---|
| n | o controlador pede peso e 16 ativações e emite o comando do termo |
| n+1 | as memórias devolvem os dados; `s1` entrega o comando registrado; o viés do canal é registrado em `bias_r` |
| n+2 | a MAC acumulou o termo; no último termo do grupo (`term = 24`) sobe `valid_in` das 16 requantizações |
| n+3 | a requantização devolve `y` (0..127); o *pooling* junta os pares de pistas em máximos de coluna |
| n+4 | em linha ímpar do mapa, os bytes da linha do pool1 saem para o `act_buf`, um por ciclo, enquanto o grupo seguinte já acumula |

### Máscara das pistas e janela de *pooling*

A pista i das 16 MACs calcula a coluna `grp*16 + i` da linha `row`. O *pooling* é fundido: a linha par do mapa de saída guarda em `pmax` o maior de cada par de colunas e a linha ímpar combina `pmax` com o seu par, gravando o pool1. O mapa de saída da conv1 (6 × 28 × 28) nunca é gravado, como `docs/buffers_ativacao.md` prevê.

Com o grupo 0 (pistas 0..15) saem 8 colunas do pool1; com o grupo 1 só 12 pistas são válidas (`lane_mask = 0fff`) e saem as 6 colunas restantes. O par de pistas só alimenta o *pooling* quando as duas estão ativas (`s3_mask[2j] && s3_mask[2j+1]`), o que descarta as pistas desabilitadas sem lógica de borda separada.

### Escoamento e fim

A linha do pool1 tem 14 bytes e o `act_buf` tem uma única porta de escrita de 1 byte por ciclo. Quando a linha ímpar fecha, os bytes são escoados nos ciclos seguintes (8 do grupo 0, 6 do grupo 1), enquanto o grupo seguinte já acumula: o escoamento não custa ciclos de leitura. Os bytes ficam em registradores (`pmax`, `prow`), e não em blocos M10K; a inferência de M10K para o `act_buf` é assunto da síntese (M2.5).

`done` sai quando o último grupo da conv1 (canal 5, linha 27, grupo 1) chega ao estágio de *pooling* e o escoamento termina, isto é, com o pool1 completo no `act_buf`. `busy` sobe no aceite do `start` e só desce no ciclo do `done`, sem lacuna: cobre a leitura, os três ciclos em que o último grupo ainda atravessa a memória, a MAC e a requantização depois do último pedido, e o escoamento. O `start` só chega ao controlador com `busy = 0`; um pulso durante a conv1 é ignorado, e a porta da imagem fica fechada enquanto `busy = 1`. A imagem é escrita pela porta de 1 byte antes do `start`; no sistema completo será a carga da M3.1.

### Contagem de ciclos

A ordem adotada (hipótese 2) gasta 8.400 ciclos de leitura por imagem: 6 canais × 28 linhas × 2 grupos × 25 termos. O banco mede os ciclos entre o aceite do `start` e o ciclo em que `done` sobe, que somam as três parcelas:

| Medida | Ciclos |
|---|---:|
| leitura da conv1 na ordem adotada (336 grupos × 25 termos) | 8.400 |
| latência depois do último pedido: memória, MAC e requantização | 3 |
| escoamento dos 6 bytes da última linha do pool1 | 6 |
| medido entre o `start` e o `done`, mínimo e máximo nas 100 imagens | 8.400 + 3 + 6 = 8.409 |

A diferença de 9 ciclos é a mesma nas 100 imagens (mínimo = máximo = 8.409) e não é leitura a mais. O ponto de contagem é explícito: o intervalo começa no aceite do `start` e termina no ciclo em que `done` sobe, de modo que os 3 ciclos do último grupo atravessando o caminho e os 6 ciclos de escoamento aparecem separados do total de leitura, não somados a ele. O banco imprime as parcelas lado a lado e reprova se o número medido passar de 8.400 + 64.

## Formato dos vetores

`sim/vetores/pool1_ref.mem`, gravado pela referência em C (`make vetores-pool1`), no formato `$readmemh`:

- 117.600 valores, um por linha, dois dígitos hexadecimais, 8 bits com sinal em complemento de dois;
- ordem `[img][canal][linha][col]`: 6 canais × 14 × 14 = 1.176 valores por imagem e 100 × 1.176 = 117.600 valores no lote;
- cabeçalho com a ordem e o comando que gerou o arquivo;
- a soma de controle impressa pela exportação é 1.284.848.

`sim/vetores/requant_conv1.mem`, gravado por `scripts/gerar_vetores_requant.py` a partir de `mem/quant_params.json`:

- uma palavra de 72 bits por linha, em 18 dígitos hexadecimais: `acc[71:40]`, `bias[39:8]`, `y[7:0]`;
- 1.585 casos com semente fixa (20261211), cobrindo toda a faixa do acumulador, a saturação nos dois extremos, a borda da ReLU e casos em que arredondar e truncar diferem.

Os dois arquivos ficam em `sim/vetores/`, fora de `mem/`, que não é alterado. Um terceiro caminho confere o vetor do pool1 sem usar o código do C: `scripts/conferir_pool1.py` recalcula o pool1 das 100 imagens direto de `mem/`, valor a valor.

## Verificação

```bash
make vetores-pool1      # grava sim/vetores/pool1_ref.mem pela referência em C
make vetores-requant    # grava sim/vetores/requant_conv1.mem
make conferir-pool1     # recalcula o pool1 direto de mem/ e compara com o vetor
make sim-requant        # RTL correto: TEST PASSED, 3172 verificações, 0 erros, vvp 0
make sim-requant-bug    # falha injetada: TEST FAILED, 216 erros, vvp 1
make sim-conv1          # RTL correto: TEST PASSED, 118000 verificações, 0 erros, vvp 0
make sim-conv1-bug      # falha injetada só em conv_datapath.sv: TEST FAILED, 36744 erros, vvp 1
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
          sem lacuna, e start espurio ignorado em cada imagem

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

pool1: 117600 valores conferidos (100 imagens x 1176 bytes)
Verificacoes: 118000 | Erros: 36744
 *** TEST FAILED (36744 erros) ***
FATAL: tb/tb_conv1.sv:270: testbench detectou divergencia no pool1
Código de saída do vvp: 1
```

As 118.000 verificações do caminho de dados são 117.600 valores do pool1 (100 × 1.176, um a um) mais 4 por imagem: os 1.176 bytes gravados, o pulso único de `done`, o limite de ciclos e a ocupação (`busy` sem lacuna do `start` ao `done`, com o `start` espúrio ignorado). As 3.172 da requantização são 1.585 casos com `y` e `valid_out` conferidos cada, mais 2 de retenção no fim.

São dois códigos de saída por alvo, e o critério de pronto usa os dois: o do `vvp` (0 no RTL correto, 1 na falha injetada, gravado no log) e o do `make` (0 quando o alvo reproduz o resultado esperado, inclusive a reprovação no `-bug`; diferente de 0 se o teste divergir do esperado). O alvo `sim-conv1-bug` confere ainda que a linha `*** TEST FAILED (N erros) ***` aparece com N > 0, de modo que uma falha injetada que passasse também reprovaria o `make`. A contagem de 36.744 erros é só da falha do *pooling*: com a macro aplicada aos seis módulos RTL, o mesmo comando contava 81.062 erros, somando as falhas dos outros módulos, o que não demonstra nada sobre o *pooling*.

Como conferência da correção de ocupação, o mesmo banco foi recompilado com a expressão de `busy` anterior (`c_busy | drain_we | end_seen`, sem o registro de execução): reprovou nas 100 imagens com `busy caiu em 3 ciclos entre o start e o done`, exatamente a lacuna que liberava a porta da imagem antes do fim do escoamento.

## Opções de síntese (não executadas)

Não houve síntese desta etapa. Nenhum projeto Quartus inclui `conv_datapath.sv`: os dois projetos do repositório (`quartus/mac_int8.*` e `quartus/estimativa/`) são os da MAC e do arranjo de 16 MACs, já sintetizados nas metas anteriores. A síntese do caminho de dados, com a inferência de M10K para o `act_buf` e a conferência de Fmax a 50 MHz, é a M2.5.

## O que fica de fora

- conv2 e as camadas densas fc1, fc2 e fc3: a conv2, a fc1 e a fc2 reutilizam `requant` com os seus M0; a fc3 não é requantizada, entrega os dez logits em int32 e a classe é o maior valor. Juntas, cobrem os 24.000 + 4.004 ciclos restantes da sequência de leitura.
- argmax e saída da inferência.
- Síntese, Fmax, ocupação em M10K e medição na placa.
- A carga da imagem pelo mecanismo de memória (M3.1): aqui o testbench escreve os 784 bytes pela porta de escrita.

## O que isto permite descrever no TCC

- Capítulo 3, seção de arquitetura do acelerador: a organização do caminho de dados da conv1, com o registro do comando alinhado à latência de 1 ciclo das memórias, a requantização em ponto fixo e o *pooling* 2 × 2 fundido, descritos como **implementados e verificados em simulação**.
- Capítulo 4, seção de implementação e verificação funcional: a primeira camada completa, com 117.600 valores do pool1 conferidos bit a bit nas 100 imagens e as duas falhas injetadas demonstrando que os bancos reprovam. A comporta da seção continua fechada porque exige a rede inteira e a equivalência bit a bit de ponta a ponta (passos seguintes da M2.4).
