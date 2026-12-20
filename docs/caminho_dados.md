# Caminho de dados das convoluções e das camadas densas (M2.4, passos 1 a 4)

O caminho de dados liga o controlador das convoluções, o controlador das camadas densas, a memória de parâmetros, os buffers de ativação, as 16 MACs, a requantização, o *pooling* 2 × 2 fundido, o banco de *logits* e o argmax. No passo 4 ele encadeia, para cada imagem, a conv1, a conv2, a fc1, a fc2 e a fc3: lê a imagem de 28 × 28 do buffer, grava o pool1 (6 × 14 × 14), lê o pool1 do buffer e grava o pool2 (16 × 5 × 5), lê o pool2 do buffer e grava a fc1 (120 neurônios), lê a fc1 do buffer e grava a fc2 (84 neurônios), lê a fc2 do buffer e grava os dez *logits* int32 da fc3 (com o viés somado, sem requantização) no banco de *logits* do `act_buf`, e entrega a classe prevista (índice do maior *logit*, desempate pelo primeiro máximo, como `argmax10` em `sw/lenet5_int8.c`). Os mapas de pool1, pool2, fc1 e fc2, os 1.000 *logits* e as 100 classes são bit a bit iguais à referência em C, que por sua vez coincide bit a bit com o *golden model* em Python. Os módulos são `rtl/requant.sv`, `rtl/conv_datapath.sv` e `rtl/ctrl_dense.sv`, os bancos de testes são `tb/tb_requant.sv`, `tb/tb_conv1.sv`, `tb/tb_conv2.sv`, `tb/tb_fc12.sv` e `tb/tb_rede.sv` e a verificação roda no Icarus Verilog 12 com `make sim-requant`, `make sim-requant-bug`, `make sim-conv1`, `make sim-conv1-bug`, `make sim-conv2`, `make sim-conv2-bug`, `make sim-fc12`, `make sim-fc12-bug`, `make sim-rede` e `make sim-rede-bug`. O banco `tb_rede` confere ainda, fora das 1.500 verificações, o controle de `rd1_off` nas 4.004 leituras densas de cada imagem (400.400 no total).

O passo 1 cobriu a conv1 isolada (`CONV1_ONLY = 1` no caminho de dados). O passo 2 acrescentou a conv2 no recorte do passo 2 (`CONV1_ONLY = 0`, `DENSE_EN = 0`), com as duas camadas encadeadas por imagem. O passo 3 acrescentou a fc1 e a fc2 (`CONV1_ONLY = 0`, `DENSE_EN = 1`, `FC3_EN = 0` no recorte; `tb/tb_fc12.sv` preserva esse recorte, com 36.346 ciclos e 20.800 verificações). O passo 4 acrescenta a fc3 e os *logits* no modo padrão (`CONV1_ONLY = 0`, `DENSE_EN = 1`, `FC3_EN = 1`), que termina na fc3 e mede 36.432 ciclos por imagem. O parâmetro `CONV1_ONLY` preserva o recorte do passo 1; `DENSE_EN` desliga as densas e preserva o recorte do passo 2; `FC3_EN` desliga a fc3 e preserva o recorte do passo 3. O controlador das convoluções já era o mesmo `ctrl_conv`, cujo parâmetro `CONV1_ONLY` tem valor padrão 0 e emite a sequência completa de 8.400 + 24.000 = 32.400 ciclos. O recorte de 32.413 ciclos, encerrado no pool2, exige `CONV1_ONLY = 0` e `DENSE_EN = 0`; o de 36.346 ciclos, encerrado na fc2, exige `CONV1_ONLY = 0`, `DENSE_EN = 1` e `FC3_EN = 0`.

## Requantização

A conta, igual à da [especificação numérica](especificacao_numeros.md) e à da referência em C:

```
y = limitar( ((acc + bias) * M0 + 2^(SHIFT-1)) >>> SHIFT , 0 , 127 )
```

`acc` é o acumulador do MAC (int32 com sinal, sem o viés), `bias` é o viés int32 com sinal do canal (convoluções) ou do neurônio (camadas densas) e `m0` é o multiplicador da camada, com 31 bits de magnitude em porta de 32 bits com sinal, lido de `mem/quant_params.json` (conv1: 1.640.912.633; conv2: 1.323.818.692; fc1: 2.045.994.442; fc2: 1.810.515.054). `SHIFT` é parâmetro do módulo (R = 40 nas quatro camadas requantizadas), sem número mágico no corpo.

A interface do `requant` mudou no passo 2: `M0` deixou de ser parâmetro e passou a ser a entrada `m0` (32 bits com sinal), para que o mesmo multiplicador de 64 bits seja reutilizado pelas camadas. O caminho de dados escolhe o M0 pelo `layer` do grupo, registrado no contexto do estágio 2 (conv1, conv2, fc1 ou fc2; nas densas, a seleção é registrada em `rq_sel_r` e `rq_fc2_r`); o `tb/tb_requant.sv` continua injetando o M0 da conv1 na entrada e confere os mesmos 1.585 casos. O passo 3 não alterou o módulo `requant`: só acrescentou os dois valores de M0 das densas e o viés por neurônio na entrada de cada pista.

A aritmética é feita em quatro etapas registradas, com latência 4 em `valid_out`. A etapa 1 soma o viés ao acumulador em 33 bits com sinal (`soma_r = acc + bias`), com extensão de sinal explícita nos dois operandos, e registra o `m0` da camada na mesma borda (`m0_r`) para acompanhar a soma. A etapa 2 multiplica a soma pelas duas metades do M0 em paralelo, os 16 bits baixos sem sinal e os 16 altos com sinal, registrando `parc_lo_r` e `parc_hi_r`: o produto de 33 × 32 bits num só ciclo não cabe no período de 10 ns. A etapa 3 recombina (`(parc_hi_r << 16) + parc_lo_r`) e soma 2^39 (`prod_r`). A etapa 4 desloca aritmeticamente 40 bits, aplica a ReLU e satura em 127, registrando `y` e `valid_out`. Os registradores de dado das etapas 1 a 3 não têm reset, para que o Quartus possa usar os registradores internos dos DSPs; `y` e os sinalizadores de validade mantêm o reset assíncrono. A largura do produto inclui o viés: |acc| ≤ N × 127 × 127 e |bias| ≤ o maior viés da camada em `mem/`, portanto |acc + bias| cabe em 33 bits com sinal, porque o caso mais largo é a fc1, com 400 × 127 × 127 + 481 = 6.452.081, que ocupa 23 bits de magnitude e 24 bits na representação com sinal. M0 < 2^31, isto é, 31 bits de magnitude em porta de 32 bits com sinal; os valores das quatro camadas, 1.640.912.633, 1.323.818.692, 2.045.994.442 e 1.810.515.054, estão abaixo de 2^31 = 2.147.483.648. O produto de 33 × 32 bits ocupa 65 bits com sinal; o caso mais largo é o da fc1, 6.452.081 × 2.045.994.442 = 13.200.921.865.333.802, que ocupa 54 bits de magnitude e 55 bits na representação com sinal. O deslocamento é aritmético (`>>>`), que para valores negativos equivale ao piso da divisão por 2^40, o mesmo `floor_shift` da referência. A soma de 2^39 antes do deslocamento arredonda para o inteiro mais próximo; o limite inferior em 0 aplica a ReLU e o superior em 127 satura a faixa INT8.

O módulo é parametrizável em `ACC_W` e `SHIFT` e é usado tal como está pelas quatro camadas requantizadas; nas convoluções o viés é um só por grupo (o canal), e nas densas cada pista recebe o viés do seu neurônio. Como a latência é de 4 ciclos, o contexto que acompanha a saída `y` no caminho de dados (`s3_*` nas convoluções e `d_s3_*` nas densas) é o contexto do estágio 2 atrasado em quatro ciclos (`s2 -> s3a -> s3b -> s3c -> s3` e `d_s2 -> d_s3a -> d_s3b -> d_s3c -> d_s3`).

O viés entra aqui, e não no acumulador, para que o acumulador do MAC comece em zero e o produto escalar fique inteiro dentro da MAC.

## Estrutura do caminho de dados

```
ctrl_conv ──┬──> param_mem ── peso ── registro ──────────────┐
            ├──> act_buf (endereço, banco) ── 16 bytes ──────┤
            │                                                v
            └── comando + layer ──> s0 ──> s1 ──> operandos registrados ──> 16 × mac_int8 ──> s2 ──> 16 × requant ──> s3 ──> pooling 2×2 ──> escoamento ──> act_buf (POOL1 ou POOL2)
```

O `param_mem` responde um ciclo depois do pedido e o `act_buf`, dois: o primeiro ciclo calcula e registra o endereço de cada banco e o segundo lê o bloco M10K. No ciclo do pedido o controlador também emite `mac_clr`, `mac_en`, `lane_mask` e o contexto do grupo (`ch`, `row`, `grp`, `term`, `layer`). Os estágios `s0` e `s1` atrasam esse comando até as ativações chegarem, o peso e o viés são registrados para alinhar, e as 16 MACs recebem os operandos já registrados. O `layer` acompanha o contexto até `s2` (escolha do `m0`) e `s3` (destino do *pooling* e do escoamento). Os estágios a mais em relação à versão de 50 MHz são os da [temporização a 100 MHz](temporizacao.md).

| Ciclo | O que acontece |
|---|---|
| n | o controlador pede peso e 16 ativações e emite o comando do termo, com o `layer` |
| n+1 | o `act_buf` registra o endereço dos bancos; `param_mem` devolve peso e viés; `s0` leva o comando |
| n+2 | o `act_buf` devolve as 16 ativações; peso e viés estão registrados (`w_conv_q`, `bias_q1`); `s1` leva o comando |
| n+3 | os operandos das 16 MACs estão registrados (`mac_a`, `mac_b`, `mac_en`, `mac_clr`) |
| n+4 | a MAC acumulou o termo; no último termo do grupo (`term = 24` na conv1, `149` na conv2) sobe `valid_in` das requantizações apenas nas pistas habilitadas pelo `lane_mask` (16 ou 12 na conv1, 10 na conv2), com o `m0` da camada |
| n+8 | a requantização, em quatro etapas registradas, devolve `y` (0..127); o *pooling* junta os pares de pistas em máximos de coluna, com o contexto `s3_*` atrasado em quatro ciclos |
| n+9 | em linha ímpar do mapa, os bytes da linha do pool saem para o `act_buf`, um por ciclo, enquanto o grupo seguinte já acumula |

### Máscara das pistas e janela de *pooling*

A pista i das 16 MACs calcula a coluna `grp*16 + i` da linha `row`. O *pooling* é fundido: a linha par do mapa de saída guarda em `pmax` o maior de cada par de colunas e a linha ímpar combina `pmax` com o seu par, gravando o pool. Os mapas de saída da conv1 (6 × 28 × 28) e da conv2 (16 × 10 × 10) nunca são gravados, como `docs/buffers_ativacao.md` prevê.

Na **conv1**, com o grupo 0 (pistas 0..15) saem 8 colunas do pool1; com o grupo 1 só 12 pistas são válidas (`lane_mask = 0fff`) e saem as 6 colunas restantes. Na **conv2**, cada linha tem 10 saídas e 1 grupo por linha (`lane_mask = 03ff`, pistas 0..9 ativas); 5 pares alimentam 5 colunas do pool2. O par de pistas só alimenta o *pooling* quando as duas estão ativas (`s3_mask[2j] && s3_mask[2j+1]`), o que descarta as pistas desabilitadas sem lógica de borda separada. Os registradores `pmax` e `prow` (14 posições, o maior dos dois mapas) são compartilhados pelas duas camadas.

O *pooling* usa `s3_layer`: na conv1, o último termo do grupo é 24 e o escoamento sai do mapa `POOL1` (base 784, passo 196 por canal, 14 por linha); na conv2, o último termo é 149 e o escoamento sai do mapa `POOL2` (base 1960, passo 25 por canal, 5 por linha). O termo é comparado com 24 ou 149 conforme o `layer` do grupo no estágio `s1`, e o resultado segue registrado até `s2_end`; sem essa diferença a conv2 requantizaria no termo 24 e o pool2 ficaria errado. No *pooling* da linha ímpar, as comparações entre as duas pistas e entre cada pista e o parcial de `pmax` são feitas em paralelo, sem dois comparadores em série.

### Escoamento e fim

A linha do pool1 tem 14 bytes e a do pool2 tem 5 bytes, e o `act_buf` tem uma única porta de escrita de 1 byte por ciclo. Quando a linha ímpar fecha, na conv1 os bytes são escoados nos ciclos seguintes (8 do grupo 0, 6 do grupo 1); na conv2 são 5 bytes. O escoamento não custa ciclos de leitura: corre em paralelo ao grupo seguinte. Os bytes ficam em registradores (`pmax`, `prow`), e não em blocos M10K. Os mapas pool1, pool2, fc1 e fc2 são contíguos no buffer (bases 784, 1.960, 2.360 e 2.480) e são gravados nessa ordem, byte a byte em ordem de endereço, de modo que o endereço de escrita é um único contador (`act_waddr_r`), sem multiplicação nem soma no caminho até a memória. A imagem passa por um registrador antes da porta de escrita. O `act_buf` guarda as ativações em 16 bancos lógicos intercalados pelo endereço módulo 16, um por posição da faixa de 16; cada banco ocupa um bloco M10K desde os ensaios de 19/12 (ver `docs/buffers_ativacao.md`).

`done` sai quando o último grupo da última camada da sequência terminou de ser gravado no `act_buf`. Nos recortes das convoluções (`CONV1_ONLY = 1` ou `DENSE_EN = 0`) o fim vem do caminho do *pooling*: `end_seen` sobe quando o último grupo da última camada chega ao estágio de *pooling* (`ultimo_grupo`) e o `done` é `conv_end = end_seen & ~drain_we`, depois do escoamento do pool; no modo `CONV1_ONLY = 1`, no último grupo da conv1 (canal 5, linha 27, grupo 1), e no recorte `CONV1_ONLY = 0` e `DENSE_EN = 0`, no último grupo da conv2 (canal 15, linha 9, grupo 0). No modo padrão (`CONV1_ONLY = 0`, `DENSE_EN = 1`, `FC3_EN = 1`), o `done` vem do caminho da fc3: a fc3 não passa pela requantização; no último termo do seu único grupo (`layer = 4`), `d_s2_end` registra `lg_res[0..9]`; a árvore registrada de argmax 10 → 5 → 3 → 2 → 1 registra `pred_class` quatro ciclos depois, em paralelo às gravações de *logit*, e o `done` é `d_final_done = fc3_end_seen & ~lg_wr_we`, depois da décima gravação de *logit*; `fc3_end_seen` sobe em `lg_wr_we` quando `lg_wr_idx = FC3_OUT - 1` (a décima gravação, endereço 9). Só no recorte `FC3_EN = 0` o fim volta ao caminho da fc2: a fc2 não passa pelo *pooling*; o último grupo da fc2 vai da requantização ao registrador `d_res`, sem `s3_end`, e escoa um byte por ciclo pelo `d_drain_we`; `d_end_seen` sobe em `d_s3_end` no último termo do último grupo da fc2 (`layer = 3`, `grp = G_D2 - 1`) e o `done` é `d_final_done = d_end_seen & ~d_drain_we`, depois dos 4 bytes válidos do último grupo. Nos dois modos o `conv_end` continua existindo, mas marca apenas o fim do pool2 (a sua última escrita) e é o que arma o controlador denso; na imagem 0, na borda 36.342, `d_s3_end = 1` e `s3_end = 0`, seguidos das quatro escritas do último grupo da fc2. O pulso sobe logo após a última escrita, sem ciclo próprio de pulso. O registro de execução `run` é armado no aceite do `start` (`start` com `run = 0`) e só cai depois do `done`; `busy = run | start`, de modo que `busy` já vale 1 no próprio ciclo do pulso `start` aceito, quando `run` ainda é 0, e permanece em 1 até o ciclo do `done`, sem lacuna, descendo no ciclo seguinte. O sinal cobre a leitura e o que vem depois do último pedido: quando a sequência encerra na conv1, na conv2 ou na fc2, os oito ciclos em que o último grupo ainda atravessa o endereço e a leitura do `act_buf`, os operandos, a MAC e as quatro etapas da requantização, mais o escoamento; no modo padrão (`FC3_EN = 1`), em que a fc3 encerra a sequência, os quatro ciclos em que o último grupo atravessa o endereço, a leitura, os operandos e a MAC, sem requantização, mais as dez gravações de *logit* (na imagem 0, última leitura em 36.418, `d_s2_end = 1` em 36.422, primeira gravação em 36.423 e décima em 36.432). Um pulso de `start` com `run = 1` é ignorado por inteiro: não chega ao controlador, não zera `drain_left`, não zera `pool_writes` e não encurta o escoamento; a condição de aceite (`start` com `run = 0`) vale para o controlador, para o registro de execução, para o escoamento e para o contador de bytes. A porta da imagem fica fechada enquanto `busy = 1`. A imagem é escrita pela porta de 1 byte antes do `start` (o byte é gravado no ciclo seguinte ao da porta); no sistema completo será a carga da M3.1.

### Encadeamento da conv1 e da conv2

No recorte `CONV1_ONLY = 0` e `DENSE_EN = 0` (passo 2), o controlador passa dos 8.400 pedidos da conv1 para os 24.000 da conv2 sem ciclo morto: a `layer` muda de 0 para 1 no ciclo seguinte ao último pedido da conv1. O último grupo da conv1 e o escoamento do pool1 atravessam o caminho em paralelo aos primeiros pedidos da conv2, de modo que o total entre o `start` e o `done` é 8.400 + 24.000 + 8 + 5 = 32.413 ciclos, só até o pool2. No recorte `CONV1_ONLY = 0`, `DENSE_EN = 1` e `FC3_EN = 0`, a fc1 e a fc2 são emendadas depois do pool2 e o total é 36.346 ciclos; no modo padrão (`FC3_EN = 1`), a fc3 é emendada depois da fc2 e o total é 36.432 ciclos, como as seções de ciclos mostram. A conv2 lê o `pool1` que a conv1 acabou de gravar no `act_buf` e grava o `pool2` no mesmo buffer; não há cópia intermediária.

### Contagem de ciclos

A ordem adotada (hipótese 2) gasta 8.400 ciclos de leitura na conv1 (6 canais × 28 linhas × 2 grupos × 25 termos) e 24.000 na conv2 (16 canais × 10 linhas × 1 grupo × 150 termos), 32.400 no total. O banco mede os ciclos entre o aceite do `start` e o ciclo em que `done` sobe, que somam:

| Medida | Ciclos |
|---|---:|
| leitura da conv1 e da conv2 na ordem adotada (8.400 + 24.000) | 32.400 |
| latência depois do último pedido: endereço, memória, operandos, MAC e quatro etapas da requantização | 8 |
| escoamento dos 5 bytes da última linha do pool2 | 5 |
| medido entre o `start` e o `done` no recorte `DENSE_EN = 0`, mínimo e máximo nas 100 imagens | 32.400 + 8 + 5 = 32.413 |

A diferença de 13 ciclos é a mesma nas 100 imagens (mínimo = máximo = 32.413) e não é leitura a mais. O ponto de contagem é explícito: o intervalo começa no aceite do `start` e termina no ciclo em que `done` sobe. Dentro do encadeamento, os ciclos com `layer = 1` (a parte da conv2, sem o ciclo do pulso `done`) somam 24.013 = 24.000 + 8 + 5 em todas as 100 imagens. Os 24.000 ciclos de leitura da conv2 são a estimativa analítica da ordem adotada (160 grupos × 150 termos); os 13 ciclos a mais são os 8 de latência depois do último pedido e os 5 do escoamento das 5 colunas da última linha do pool2. A conv1 isolada (`CONV1_ONLY = 1`) mede 8.414 = 8.400 + 8 + 6, com 6 bytes de escoamento do pool1; no encadeamento esse escoamento da conv1 corre em paralelo à conv2 e não soma ao total. O banco imprime as parcelas lado a lado e reprova se o número medido passar de 32.400 + 64. No recorte `DENSE_EN = 1` e `FC3_EN = 0`, o mesmo par de convoluções é seguido da fc1 e da fc2 e o total entre o `start` e o `done` sobe para 36.346 ciclos; no modo padrão (`FC3_EN = 1`), a fc3 vem depois e o total é 36.432 ciclos.

## Camadas densas fc1 e fc2

O passo 3 acrescenta o controlador `rtl/ctrl_dense.sv`, que emite, para cada imagem, a sequência da fc1 seguida da fc2. São 8 grupos de 16 neurônios na fc1 (⌈120/16⌉ = 8), cada grupo com K = 400 termos (400 entradas), e 6 grupos na fc2 (⌈84/16⌉ = 6), cada grupo com K = 120 termos (120 entradas). A leitura é 3.200 + 720 = 3.920 ciclos, sem ciclo morto entre as duas camadas. Cada ciclo pede a palavra de 16 pesos em `param_mem` (`addr_w = grupo × K + termo`, `layer = 2` na fc1 e `3` na fc2), uma ativação pela porta `rd1` (`rd1_map = 2` POOL2 na fc1 e `3` FC1 na fc2, `rd1_off = termo`) e, nos termos k < 16 em que o neurônio 16 × grupo + k existe, um viés por ciclo (`addr_b = grupo × 16 + termo`, `re_b = 1`; nas pistas sem neurônio do último grupo, `re_b = 0`). O caminho de dados atrasa o comando por dois ciclos (`d_s0` e `d_s1`), como nas convoluções, e registra os pesos e o viés para que cheguem junto com a ativação do `act_buf`. O endereço da palavra de pesos (`grupo × K + termo`) é gerado em `ctrl_dense` por um contador sequencial, sem multiplicador no caminho até a ROM.

Os três pontos que o passo 3 precisou resolver:

1. **Os 16 vieses do grupo.** `param_mem` tem uma única porta de viés, com um viés por ciclo. A porta é usada nos termos 0 a 15 do grupo e cada viés é guardado no registrador da sua pista (`bias_d[0..15]`); no último termo do grupo (399 na fc1, 119 na fc2), muito depois dos 16 primeiros, os 16 vieses já estão prontos para os 16 módulos `requant`, cada um recebendo o viés do seu neurônio. A gravação é feita no estágio dos operandos (n+3): a requantização do grupo anterior amostra os vieses na mesma borda em que o primeiro viés do grupo seguinte é gravado, e gravar um estágio antes trocaria o viés da pista 0 (o banco `tb_fc12` reprova com esse erro). O endereço de viés só é pedido para neurônios válidos: no último grupo da fc1 há 8 neurônios (112 a 119, 8 pistas sem neurônio) e no último grupo da fc2 há 4 (80 a 83, 12 pistas sem neurônio); `re_b` fica em 0 para as pistas inexistentes e a leitura não entra no viés da camada seguinte.
2. **A porta `rd1` compartilhada.** Até o passo 2 a porta `rd1` do `act_buf` era a porta de conferência do testbench (`chk_en`, `chk_map`, `chk_off`). No passo 3 ela é do controlador denso enquanto `d_busy = 1` (a leitura das ativações de entrada) e volta a ser a porta de conferência quando o caminho está ocioso (`chk_en` é habilitado apenas com `run = 0`). A saída `rd1_data` é a mesma para os dois usos; o testbench lê os mapas depois do `done`, quando `d_busy` já caiu.
3. **Pistas sem neurônio e momento da leitura.** O último grupo da fc1 tem 8 pistas válidas (`lane_mask = 00ff`) e o da fc2 tem 4 (`lane_mask = 000f`); as pistas desabilitadas não acumulam (`en` mascarado), não recebem `valid_in` na requantização e não entram na contagem de bytes a escoar, de modo que não gravam. A fc1 só começa depois que o pool2 está completo no `act_buf`: ela é armada no ciclo de fim da conv2, que só ocorre depois do escoamento dos 5 bytes da última linha do pool2. A fc2 começa no ciclo seguinte ao último pedido da fc1; os valores de fc1 que ela pede estão gravados porque cada grupo da fc1 é escoado logo depois do seu último termo, e a fc2 só chega aos neurônios 112 a 119 depois de 112 ciclos de leitura, quando os 8 bytes do último grupo da fc1 já foram gravados (8 ciclos de latência e 8 de escoamento, dentro de 112 ciclos).

### Fluxo de um grupo denso

| Ciclo | O que acontece |
|---|---|
| n | o controlador denso pede a palavra de 16 pesos, a ativação k (`rd1`) e, se k < 16 e o neurônio 16 × grupo + k existe, o viés desse neurônio; emite `mac_clr`, `mac_en`, `lane_mask` e o contexto (`layer`, `grp`, `term`) |
| n+2 | chegam a ativação (`d_s1`) e, registrados, os pesos e o viés |
| n+3 | operandos das MACs registrados, com a ativação compartilhada e o peso da pista; o viés é guardado em `bias_d[term]` |
| n+4 | a MAC acumulou o termo; no último termo do grupo (399 na fc1, 119 na fc2) sobe `valid_in` das requantizações nas pistas da máscara, com `M0` da camada (2.045.994.442 na fc1, 1.810.515.054 na fc2) e o viés da pista |
| n+8 | a requantização, em quatro etapas registradas, devolve `y` (0 a 127); os bytes válidos são guardados em `d_res` e escoados ao `act_buf`, um por ciclo, no mapa FC1 (base 2.360) ou FC2 (base 2.480), com o contexto `d_s3_*` atrasado em quatro ciclos |

O escoamento de cada grupo ocupa no máximo 16 ciclos, muito menos que os K = 120 ou 400 ciclos até o resultado do grupo seguinte; por isso não atrasa a leitura. O último grupo da fc2 tem 4 bytes válidos; no recorte `FC3_EN = 0` o `done` sobe depois deles, e no modo padrão (`FC3_EN = 1`) esse escoamento corre em paralelo à leitura da fc3, que termina o `done` depois da décima gravação de *logit*.

### Ciclos do encadeamento até a fc2 (recorte `FC3_EN = 0`)

A leitura das quatro camadas soma 32.400 (convoluções) + 3.200 (fc1) + 720 (fc2) = 36.320 ciclos. No recorte `FC3_EN = 0` (o de `tb/tb_fc12.sv`), o banco mede, entre o aceite do `start` e o ciclo em que `done` sobe:

| Medida | Ciclos |
|---|---:|
| leitura da conv1, conv2, fc1 e fc2 | 32.400 + 3.200 + 720 = 36.320 |
| fim da conv2: latência depois do último pedido (8), mais o escoamento do pool2 (5) | 8 + 5 = 13 |
| transição entre o pool2 e a fc1: `conv_end` arma o controlador denso (`d_start`), com `d_busy = 0` e sem leitura | 1 |
| fim da fc2: latência depois do último pedido, mais os 4 bytes válidos do último grupo | 8 + 4 = 12 |
| **medido entre o `start` e o `done` (mínimo = máximo nas 100 imagens)** | **36.346** |

Tomando o aceite do `start` como borda 0, a última escrita do pool2 ocorre em 32.413, o controlador denso parte sem leitura em 32.414 e a primeira leitura da fc1 sai em 32.415. Esse é o único ciclo de transição entre o pool2 e a fc1: nele `conv_end` vale 1 e arma `ctrl_dense` (`d_start`), mas `d_busy` ainda é 0, de modo que nenhum pedido é emitido. A última leitura da fc2 ocorre em 36.334; depois dela vêm 8 ciclos de latência e 4 escritas, e a última escrita ocorre em 36.346. O pulso `done` sobe logo após essa mesma borda, sem ciclo próprio. Os contadores por camada excluem o ciclo do `done` por convenção (só somam com `done = 0`), e por isso as densas dentro do encadeamento somam 3.932 ciclos medidos (`layer = 2` e `layer = 3`): a fc1 tem 3.200 ciclos de leitura e a fc2 tem 732 = 720 + 8 + 4. A diferença de 12 ciclos em relação aos 3.920 estimados é a latência de 8 ciclos depois do último pedido da fc2 e o escoamento dos 4 bytes válidos do último grupo da fc2 (84 = 5 × 16 + 4, 12 pistas sem neurônio). O último grupo da fc2 tem 4 bytes, não 16. A fc1 não acrescenta ciclos depois dos seus 3.200 pedidos porque o seu escoamento final (8 bytes) corre em paralelo aos primeiros pedidos da fc2. A diferença total de 26 ciclos em relação aos 36.320 é 13 (fim da conv2) + 1 (transição para a fc1) + 12 (fim da fc2). Os três pulsos de `start` espúrio aplicados por imagem (ciclo 100 na conv1, ciclo 32.410 no escoamento do pool2 e o 4º byte da fc1, durante a gravação das densas) foram ignorados; `busy` ficou alto sem lacuna do `start` ao `done` e `done` saiu uma vez por imagem.

## Camada densa fc3, logits e classe prevista (passo 4)

O passo 4 acrescenta a fc3 ao controlador `rtl/ctrl_dense.sv` e a gravação dos *logits* e o argmax ao caminho de dados. A fc3 tem 84 entradas, 10 saídas e 1 grupo de 16 pistas (10 pistas com neurônio, 6 desabilitadas), com K = 84 termos. A leitura é de 84 ciclos, sem ciclo morto depois da fc2: a leitura densa passa a 3.200 + 720 + 84 = 4.004 ciclos. Cada ciclo pede a palavra de 16 pesos em `param_mem` (`addr_w = termo`, `layer = 4`), uma ativação da fc2 pela porta `rd1` (`rd1_map = 4` FC2, `rd1_off = termo`) e, nos termos k < 10, um viés por ciclo (`addr_b = termo`, `re_b = 1`); os 10 vieses ficam em `bias_d[0..9]`, como nas densas anteriores.

A fc3 **não passa pela requantização**: no último termo (83), quatro ciclos depois do pedido, `acc[i]` tem o produto escalar completo e `logit[i] = acc[i] + bias_d[i]`, em 32 bits com sinal, é registrado em `lg_res[0..9]` (a soma termina nesse registrador, que corta o caminho crítico). O argmax usa comparação com sinal e estrito (`>`), de modo que, em empate, fica o primeiro índice, o mesmo desempate de `argmax10` em `sw/lenet5_int8.c`. A classe prevista sai de uma árvore registrada de quatro estágios sobre `lg_res`, com um comparador por estágio: 10 → 5 (pares), 5 → 3, 3 → 2 e 2 → 1, com `pred_class` registrada no último estágio. A árvore roda em paralelo às gravações e termina antes do `done`, sem acrescentar ciclos à contagem. Nos dez ciclos seguintes os dez *logits* são gravados no banco de logits do `act_buf` (`lg_en = 1`, `lg_we = 1`, endereço 0 a 9, um por ciclo); o `done` sobe depois da décima gravação, sem ciclo próprio. A porta `lg_chk_*` lê um *logit* de 32 bits por vez para o testbench depois do `done`.

A leitura da fc2 pela fc3 começa no ciclo seguinte ao último pedido da fc2, antes de o último grupo da fc2 terminar de escoar, mas cada neurônio k é lido na borda 36.335 + k (k de 0 a 83), quando já foi gravado: o grupo 0 da fc2 termina de escoar mais de 500 ciclos antes do início da fc3, e o último grupo (4 bytes) termina de escoar no ciclo 36.346, antes da leitura dos neurônios 80 a 83 (que ocorrem nas bordas 36.415 a 36.418). O escoamento do último grupo da fc2 corre em paralelo aos primeiros pedidos da fc3 e não soma ciclos ao total.

### Ciclos da inferência completa

A leitura das cinco camadas soma 32.400 (convoluções) + 3.200 (fc1) + 720 (fc2) + 84 (fc3) = 36.404 ciclos, a estimativa analítica de `docs/buffers_ativacao.md`. O banco `tb/tb_rede.sv` mede, entre o aceite do `start` e o ciclo em que `done` sobe:

| Medida | Ciclos |
|---|---:|
| leitura da conv1, conv2, fc1, fc2 e fc3 | 32.400 + 3.200 + 720 + 84 = 36.404 |
| fim da conv2: latência depois do último pedido (8), mais o escoamento do pool2 (5) | 8 + 5 = 13 |
| transição entre o pool2 e a fc1: `conv_end` arma o controlador denso (`d_start`), com `d_busy = 0` e sem leitura | 1 |
| fim da fc3: latência de endereço, memória, operandos e MAC (sem requantização), mais as 10 gravações de *logit* | 4 + 10 = 14 |
| **medido entre o `start` e o `done` (mínimo = máximo nas 100 imagens)** | **36.432** |

A diferença de 28 ciclos em relação aos 36.404 de leitura é 13 (fim da conv2) + 1 (transição para a fc1) + 14 (fim da fc3). A última leitura das convoluções ocorre na borda 32.400 e a primeira leitura da fc1 na borda 32.415, com catorze ciclos sem leitura entre as duas (os 13 ciclos do fim da conv2 e o ciclo de transição); a partir daí, as 4.004 leituras densas seguem sem interrupção até a borda 36.418, onde ocorre a 36.404ª e última leitura. Depois dela vêm 4 ciclos de latência (a fc3 não tem requantização) e 10 ciclos de gravação dos *logits*, com o `done` subindo no ciclo da última gravação. Os contadores por camada, que excluem o ciclo do `done` por convenção, somam 4.018 nas densas (`layer = 2`, `3` e `4`): a fc1 tem 3.200 ciclos de leitura, a fc2 tem 720 e a fc3 tem 98 = 84 + 4 + 10. No recorte `FC3_EN = 0`, o banco `tb/tb_fc12.sv` mede 36.346 ciclos (seção anterior), e a fc2 mostra os 732 = 720 + 8 + 4 do fim dela; com a fc3 encadeada, esse fim da fc2 corre em paralelo à leitura da fc3 e não aparece como parcela própria. Os três pulsos de `start` espúrio aplicados por imagem (ciclo 100 na conv1, ciclo 32.410 no escoamento do pool2 e o 4º byte da fc1) foram ignorados; `busy` ficou alto sem lacuna do `start` ao `done` e `done` saiu uma vez por imagem. O banco confere também o controle de `rd1_off` nas 4.004 leituras densas de cada imagem (400.400 no total): `rd1_en = 1`, `rd1_off` sem X/Z e igual ao termo (0 a 399 na fc1, 0 a 119 na fc2, 0 a 83 na fc3), com mapa e `layer` da camada da vez; 0 erros de controle.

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

A opção `--exportar-pool2` foi acrescentada à referência em C no passo 2, ao lado de `--exportar-pool1`, e não altera a saída padrão (`sw/lenet5_int8 mem 30`: 0 de 1.000 logits divergentes, APROVADO, checksum das predições 13.454).

`sim/vetores/fc1_ref.mem` e `sim/vetores/fc2_ref.mem`, gravados pela referência em C (`make vetores-fc1` e `make vetores-fc2`), no mesmo formato `$readmemh`:

- `fc1_ref.mem`: 12.000 valores, um por linha, dois dígitos hexadecimais, 8 bits com sinal em complemento de dois; ordem `[img][neuronio]`, 120 valores por imagem (100 × 120 = 12.000); soma de controle 112.795;
- `fc2_ref.mem`: 8.400 valores no mesmo formato; ordem `[img][neuronio]`, 84 valores por imagem (100 × 84 = 8.400); soma de controle 72.592;
- cabeçalho com a ordem e o comando que gerou cada arquivo.

As opções `--exportar-fc1` e `--exportar-fc2` foram acrescentadas à referência em C no passo 3 e não alteram a saída padrão nem os vetores do pool1 e do pool2: `sw/lenet5_int8 mem 30` continua com 0 de 1.000 logits divergentes, APROVADO e checksum 13.454.

O banco da rede completa (`tb/tb_rede.sv`) lê diretamente os vetores esperados de `mem/`, sem cópia intermediária:

- `mem/test_logits_int8.mem`: 1.000 valores, um por linha, 32 bits com sinal em complemento de dois, 8 dígitos hexadecimais; ordem `[img][classe]`, 10 valores por imagem (100 × 10 = 1.000); cabeçalho com a ordem e o sinal;
- `mem/test_pred_int8.mem`: 100 valores, um por linha, 8 bits com sinal em complemento de dois, 2 dígitos hexadecimais; ordem `[img]`, a classe prevista pelo *golden model*.

`sim/vetores/requant_conv1.mem`, gravado por `scripts/gerar_vetores_requant.py` a partir de `mem/quant_params.json`:

- uma palavra de 72 bits por linha, em 18 dígitos hexadecimais: `acc[71:40]`, `bias[39:8]`, `y[7:0]`;
- 1.585 casos com semente fixa (20261211), cobrindo toda a faixa do acumulador, a saturação nos dois extremos, a borda da ReLU e casos em que arredondar e truncar diferem.

Os cinco arquivos de vetores (pool1, pool2, fc1, fc2 e requant) ficam em `sim/vetores/`, fora de `mem/`, que não é alterado. Outro caminho confere o vetor do pool1 sem usar o código do C: `scripts/conferir_pool1.py` recalcula o pool1 das 100 imagens direto de `mem/`, valor a valor.

## Verificação

```bash
make vetores-pool1      # grava sim/vetores/pool1_ref.mem pela referência em C
make vetores-pool2      # grava sim/vetores/pool2_ref.mem pela referência em C
make vetores-fc1        # grava sim/vetores/fc1_ref.mem pela referência em C
make vetores-fc2        # grava sim/vetores/fc2_ref.mem pela referência em C
make vetores-requant    # grava sim/vetores/requant_conv1.mem
make conferir-pool1     # recalcula o pool1 direto de mem/ e compara com o vetor
make sim-requant        # RTL correto: TEST PASSED, 3172 verificações, 0 erros, vvp 0
make sim-requant-bug    # falha injetada: TEST FAILED, 216 erros, vvp 1
make sim-conv1          # RTL correto: TEST PASSED, 118000 verificações, 0 erros, vvp 0
make sim-conv1-bug      # falha injetada só em conv_datapath.sv: TEST FAILED, 36744 erros, vvp 1
make sim-conv2          # RTL correto: TEST PASSED, 40400 verificações, 0 erros, vvp 0
make sim-conv2-bug      # falha injetada só em conv_datapath.sv: TEST FAILED, 17189 erros, vvp 1
make sim-fc12           # RTL correto: TEST PASSED, 20800 verificações, 0 erros, vvp 0
make sim-fc12-bug       # falha injetada só em conv_datapath.sv: TEST FAILED, 4764 erros, vvp 1
make sim-rede           # RTL correto: TEST PASSED, 1500 verificações (1000 logits + 100 classes + 4 por imagem), 0 erros, vvp 0
make sim-rede-bug       # falha injetada só em conv_datapath.sv: TEST FAILED, 454 erros, vvp 1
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
  minimo: 8414 | maximo: 8414 | media: 8414.00 | soma: 841400
  leitura da conv1 na ordem adotada: 8400 (336 grupos x 25 termos)
  6 canais x 28 linhas x 2 grupos x 25 termos = 8.400 ciclos
  diferenca: 14 ciclos por imagem = 8 de latencia depois do ultimo
  pedido (endereco, memoria, operandos, MAC e 4 da requantizacao) mais 6 do
  escoamento dos ultimos bytes do pool1: 8.400 + 8 + 6 = 8.414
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
FATAL: tb/tb_conv1.sv:292: testbench detectou divergencia no pool1
Código de saída do vvp: 1
```

Log do RTL correto do caminho de dados completo das convoluções, `sim/logs/conv2_ok.log` (recorte `CONV1_ONLY = 0` e `DENSE_EN = 0`, conv1 e conv2 encadeadas até o pool2):

```text
conv1 + conv2 com 16 MACs, ordem adotada (hipotese 2):
  conv1: 336 grupos x 25 termos = 8.400 ciclos de leitura
  conv2: 160 grupos x 150 termos = 24.000 ciclos de leitura

ciclos entre o start e o done, por imagem:
  minimo: 32413 | maximo: 32413 | media: 32413.00 | soma: 3241300
  leitura da conv1 + conv2 na ordem adotada: 32400 (8.400 + 24.000)
  6 canais x 28 linhas x 2 grupos x 25 termos = 8.400
  16 canais x 10 linhas x 1 grupo x 150 termos = 24.000
  diferenca: 13 ciclos por imagem = 8 de latencia depois do ultimo
  pedido (endereco, memoria, operandos, MAC e 4 da requantizacao) mais 5 do
  escoamento dos ultimos bytes do pool2: 8.400 + 24.000 + 8 + 5 = 32.413
  ponto de contagem: aceite do start e ciclo em que done sobe

ciclos da conv2 dentro do encadeamento:
  minimo: 24013 | maximo: 24013 (24.000 de leitura + 8 + 5)
  a conv1 termina os pedidos em 8.400 ciclos e a conv2 comeca no
  ciclo seguinte, sem ciclo morto: o ultimo grupo da conv1 e o
  escoamento do pool1 correm em paralelo aos primeiros pedidos da conv2

ocupacao: busy conferido a cada ciclo entre o start e o done,
          sem lacuna, e start espurio ignorado em cada imagem
          (pulsos no ciclo 100 e no ciclo 32410, durante o escoamento)

pool2: 40000 valores conferidos (100 imagens x 400 bytes)
Verificacoes: 40400 | Erros: 0
 *** TEST PASSED ***
Código de saída do vvp: 0
```

Log da falha injetada no caminho de dados da conv2, `sim/logs/conv2_bug.log` (recorte `CONV1_ONLY = 0` e `DENSE_EN = 0`; a conv2 requantiza com o M0 da conv1, macro aplicada só a `rtl/conv_datapath.sv`):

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
FATAL: tb/tb_conv2.sv:323: testbench detectou divergencia no pool2
Código de saída do vvp: 1
```

As 40.400 verificações do banco da conv2 são 40.000 valores do pool2 (100 × 400, um a um) mais 4 por imagem: os 1.576 bytes gravados no total (1.176 do pool1 + 400 do pool2), o pulso único de `done`, o limite de ciclos e a ocupação (`busy` sem lacuna do `start` ao `done`). Em cada imagem são aplicados dois pulsos de `start` com o caminho ocupado, um estável por um ciclo no ciclo 100 e outro no ciclo 32.410 (durante o escoamento do pool2); os dois tem de ser ignorados, sem apagar a contagem de bytes nem antecipar o `done`. O mesmo vale para o banco da conv1, que aplica um pulso no ciclo 100. A linha de resumo sobre os pulsos só afirma que foram ignorados quando o teste termina com 0 erros; havendo divergência, o resumo apenas aponta as mensagens por imagem das linhas anteriores, sem atribuir a falha ao teste de `start` espúrio (na falha injetada, os resultados na imagem 0 são idênticos com e sem os pulsos, e a soma das divergências dos mapas explica o total de erros). As 118.000 verificações do passo 1 são 117.600 valores do pool1 (100 × 1.176, um a um) mais 4 por imagem: os 1.176 bytes gravados, o pulso único de `done`, o limite de ciclos e a ocupação. As 3.172 da requantização são 1.585 casos com `y` e `valid_out` conferidos cada, mais 2 de retenção no fim.

Log do RTL correto do caminho completo até a fc2, `sim/logs/fc12_ok.log`:

```text
conv1 + conv2 + fc1 + fc2 com 16 MACs:
  conv1: 336 grupos x 25 termos = 8.400 ciclos de leitura
  conv2: 160 grupos x 150 termos = 24.000 ciclos de leitura
  fc1:   8 grupos x 400 termos = 3.200 ciclos de leitura
  fc2:   6 grupos x 120 termos = 720 ciclos de leitura

ciclos entre o start e o done, por imagem:
  minimo: 36346 | maximo: 36346 | media: 36346.00 | soma: 3634600
  leitura das quatro camadas: 36320 (32.400 + 3.200 + 720)
  diferenca total: 26 ciclos por imagem
  13 no fim da conv2 (8 de latencia, com 4 etapas de requantizacao, + 5 de escoamento do pool2)
  1 de transicao entre o pool2 e a fc1: conv_end arma ctrl_dense
  sem leitura; a primeira leitura da fc1 sai no ciclo seguinte
  12 no fim da fc2 (8 de latencia + 4 bytes validos do ultimo grupo:
  a fc2 tem 84 neuronios, 4 no ultimo grupo e 12 pistas sem neuronio)
  sem ciclo proprio do done: ele sobe apos a ultima escrita em 36.346
  32.400 + 8 + 5 + 1 + 3.200 + 720 + 8 + 4 = 36.346
  ponto de contagem: aceite do start e ciclo em que done sobe
  contadores por camada so somam com done = 0 (done excluido por convencao)

ciclos das densas dentro do encadeamento (layer = 2 e 3):
  fc1: minimo 3200 | maximo 3200 | media 3200.00 (estimativa 3.200)
  fc2: minimo 732 | maximo 732 | media 732.00 (estimativa 720)
  fc1 + fc2: minimo 3932 | maximo 3932 | media 3932.00 (estimativa 3.920)

ocupacao: busy conferido a cada ciclo entre o start e o done,
          sem lacuna, e start espurio ignorado em cada imagem
          (pulsos no ciclo 100, no ciclo 32410 e durante a
          gravacao da fc1, no 4o byte gravado)

fc1: 12000 valores conferidos (100 imagens x 120 neuronios)
fc2: 8400 valores conferidos (100 imagens x 84 neuronios)
controle de rd1_off (fora das 20800): 392000 leituras observadas (100 imagens x 3920) | erros de controle: 0 | offset conhecido e igual ao termo
pool2 (diagnostico da falha injetada): 40000 valores conferidos (100 imagens x 400 bytes)
Verificacoes: 20800 | Erros: 0
 *** TEST PASSED ***
Código de saída do vvp: 0
```

Log da falha injetada nas densas, `sim/logs/fc12_bug.log` (a fc1 usa o M0 da fc2 e a fc2 usa o M0 da fc1; macro aplicada só a `rtl/conv_datapath.sv`):

```text
DIVERGENCIA: img 0 fc1[0]: esperado 20, obtido 1c
DIVERGENCIA: img 0 fc1[2]: esperado 1a, obtido 17
DIVERGENCIA: img 0 fc1[5]: esperado 0e, obtido 0d
...
  imagem 0: 37 de 120 valores da fc1 divergentes
  imagem 0: 6 de 84 valores da fc2 divergentes
...
  imagem 99: 37 de 120 valores da fc1 divergentes
  imagem 99: 6 de 84 valores da fc2 divergentes
...
fc1: 12000 valores conferidos (100 imagens x 120 neuronios)
fc2: 8400 valores conferidos (100 imagens x 84 neuronios)
controle de rd1_off (fora das 20800): 392000 leituras observadas (100 imagens x 3920) | erros de controle: 0 | offset conhecido e igual ao termo
pool2 (diagnostico da falha injetada): 40000 valores conferidos (100 imagens x 400 bytes)
Verificacoes: 20800 | Erros: 4764
 *** TEST FAILED (4764 erros) ***
FATAL: tb/tb_fc12.sv:458: testbench detectou divergencia nas camadas densas
Código de saída do vvp: 1
```

As 20.800 verificações do banco do caminho completo até a fc2 são 12.000 valores da fc1 mais 8.400 da fc2 (100 × 120 e 100 × 84, um a um) mais 4 por imagem: os 1.780 bytes gravados no total (1.176 do pool1 + 400 do pool2 + 120 da fc1 + 84 da fc2), o pulso único de `done`, o limite de ciclos e a ocupação (`busy` sem lacuna do `start` ao `done`). À parte, fora dessas 20.800, o banco confere a porta `rd1` nas 3.920 leituras densas de cada imagem (100 × 3.920 = 392.000, 3.200 da fc1 e 720 da fc2): em todas, `rd1_en = 1`, `rd1_off` sem X/Z e igual ao termo esperado (0 a 399 na fc1, 0 a 119 na fc2), com mapa e camada da vez; a comparação é feita no valor entregue ao `act_buf`, antes da conversão para `int` que transformaria os X em zero. Com o `ctrl_dense` anterior, que levava `term_r[10:0]` de um sinal de 9 bits, o mesmo banco reprova com 392.000 erros de `rd1_off` com X/Z (`xx000000000` na primeira leitura) e o resumo do controle registra `392000 leituras observadas ... | erros de controle: 392000 | controle nao passou`, sem declarar o deslocamento conhecido; corrigido o endereço, os 392.000 controles passam nas execuções sem falha e com falha injetada, com `erros de controle: 0` e `offset conhecido e igual ao termo`. Os 40.000 valores do pool2 são conferidos à parte, como diagnóstico, em `sim/vetores/pool2_ref.mem`; eles ficam fora da contagem principal das densas e mostram que a falha injetada nas densas não toca as convoluções (no log `fc12_bug.log`, 0 divergências no pool2, e os 4.764 erros se dividem em 4.242 na fc1 e 522 na fc2). Em cada imagem são aplicados três pulsos de `start` com o caminho ocupado: um no ciclo 100 (conv1), um no ciclo 32.410 (escoamento do pool2) e um durante a gravação da fc1 (quando o 4º byte da fc1 já foi gravado, `pool_writes = 1.580`); os três tem de ser ignorados, sem apagar a contagem de bytes nem antecipar o `done`. No passo 4 o mesmo banco roda com `FC3_EN = 0` e mantém as 20.800 verificações, os 36.346 ciclos e os 4.764 erros da falha injetada do passo 3.

Log do RTL correto da rede completa, `sim/logs/rede_ok.log`:

```text
conv1 + conv2 + fc1 + fc2 + fc3 com 16 MACs (rede completa):
  conv1: 336 grupos x 25 termos = 8.400 ciclos de leitura
  conv2: 160 grupos x 150 termos = 24.000 ciclos de leitura
  fc1:   8 grupos x 400 termos = 3.200 ciclos de leitura
  fc2:   6 grupos x 120 termos = 720 ciclos de leitura
  fc3:   1 grupo x 84 termos = 84 ciclos de leitura (sem requantizacao)

ciclos entre o start e o done, por imagem:
  minimo: 36432 | maximo: 36432 | media: 36432.00 | soma: 3643200
  leitura das cinco camadas: 36404 (32.400 + 3.200 + 720 + 84)
  diferenca total: 28 ciclos por imagem
  13 no fim da conv2 (8 de latencia, com 4 etapas de requantizacao, + 5 de escoamento do pool2)
  1 de transicao entre o pool2 e a fc1: conv_end arma ctrl_dense
  sem leitura; a primeira leitura da fc1 sai no ciclo seguinte
  14 no fim da fc3: 4 de latencia (endereco, memoria, operandos e MAC)
  mais 10 da gravacao dos 10 logits no banco de logits
  32.400 + 8 + 5 + 1 + 3.200 + 720 + 84 + 4 + 10 = 36.432
  ponto de contagem: aceite do start e ciclo em que done sobe
  contadores por camada so somam com done = 0 (done excluido por convencao)

ciclos das densas dentro do encadeamento (layer = 2, 3 e 4):
  fc1: minimo 3200 | maximo 3200 | media 3200.00 (estimativa 3.200)
  fc2: minimo 720 | maximo 720 | media 720.00 (estimativa 720)
  fc3: minimo 98 | maximo 98 | media 98.00 (estimativa 84 + 4 + 10 = 98)

ocupacao: busy conferido a cada ciclo entre o start e o done,
          sem lacuna, e start espurio ignorado em cada imagem
          (pulsos no ciclo 100, no ciclo 32410 e durante a
          gravacao da fc1, no 4o byte gravado)

logits: 1000 valores conferidos (100 imagens x 10 classes)
classe prevista: 100 valores conferidos (100 imagens) | erros: 0
controle de rd1_off (fora das 1500): 400400 leituras observadas (100 imagens x 4004) | erros de controle: 0 | offset conhecido e igual ao termo
Verificacoes: 1500 | Erros: 0
 *** TEST PASSED ***
tb/tb_rede.sv:430: $finish called at 74460120000 (1ps)
Código de saída do vvp: 0
```

Log da falha injetada na fc3, `sim/logs/rede_bug.log` (extensão de zero nos 16 bits baixos do viés da fc3; os quatro vieses negativos, classes 0, 1, 4 e 6, viram valores positivos grandes):

```text
DIVERGENCIA: img 0 logit[0]: esperado ffffddf8, obtido 0000ddf8
DIVERGENCIA: img 0 logit[1]: esperado fffffcac, obtido 0000fcac
DIVERGENCIA: img 0 logit[4]: esperado ffffdd4b, obtido 0000dd4b
DIVERGENCIA: img 0 logit[6]: esperado ffff7f4b, obtido 00007f4b
  imagem 0: 4 de 10 logits divergentes
DIVERGENCIA: img 0 classe prevista: esperado 7, obtido 1
...
  imagem 99: 4 de 10 logits divergentes

logits: 1000 valores conferidos (100 imagens x 10 classes)
classe prevista: 100 valores conferidos (100 imagens) | erros: 54
controle de rd1_off (fora das 1500): 400400 leituras observadas (100 imagens x 4004) | erros de controle: 0 | offset conhecido e igual ao termo
Verificacoes: 1500 | Erros: 454
 *** TEST FAILED (454 erros) ***
FATAL: tb/tb_rede.sv:428: testbench detectou divergencia na rede (logits ou classe)
Código de saída do vvp: 1
```

As 1.500 verificações do banco da rede completa (`tb/tb_rede.sv`) são 1.000 *logits* int32 (100 × 10, lidos um a um pela porta `lg_chk_*`) mais 100 classes previstas (comparadas com `mem/test_pred_int8.mem`) mais 4 por imagem: os 1.780 bytes gravados nos mapas de ativação (os *logits* ficam no banco à parte e não entram em `pool_writes`), o pulso único de `done`, o limite de ciclos e a ocupação (`busy` sem lacuna do `start` ao `done`, inclusive no ciclo do `done`). Fora das 1.500, como no banco do passo 3, o controle de `rd1_off` confere as 4.004 leituras densas de cada imagem (100 × 4.004 = 400.400, 3.200 da fc1, 720 da fc2 e 84 da fc3): `rd1_en = 1`, `rd1_off` sem X/Z e igual ao termo, com mapa e `layer` da camada da vez (2 POOL2 / 3 FC1 / 4 FC2); 0 erros de controle. Em cada imagem são aplicados os mesmos três pulsos de `start` com o caminho ocupado (ciclos 100, 32.410 e o 4º byte da fc1); os três foram ignorados, sem apagar a contagem de bytes nem antecipar o `done`. Com `-DINJECT_BUG` (só em `rtl/conv_datapath.sv`, `FC3_EN = 1`), os 16 bits baixos do viés da fc3 são estendidos com zero em vez de sinal: os quatro vieses negativos da camada (classes 0, 1, 4 e 6) viram valores positivos grandes, cada *logit* dessas classes diverge por 65.536 (por exemplo, `img 0 logit[0]: esperado ffffddf8, obtido 0000ddf8`), as convoluções e as camadas fc1 e fc2 ficam corretas e a classe prevista muda em 54 das 100 imagens; o total é 454 erros (400 de *logit* + 54 de classe), `TEST FAILED` e código 1. O resumo do banco mede, nas 100 imagens, mínimo = máximo = 36.432 ciclos, fc1 = 3.200, fc2 = 720 e fc3 = 98.

São dois códigos de saída por alvo, e o critério de pronto usa os dois: o do `vvp` (0 no RTL correto, 1 na falha injetada, gravado no log) e o do `make` (0 quando o alvo reproduz o resultado esperado, inclusive a reprovação no `-bug`; diferente de 0 se o teste divergir do esperado). O alvo `sim-conv1-bug` confere ainda que a linha `*** TEST FAILED (N erros) ***` aparece com N > 0, de modo que uma falha injetada que passasse também reprovaria o `make`. A contagem de 36.744 erros é só da falha do *pooling* da conv1: com a macro aplicada aos seis módulos RTL, o mesmo comando contava 81.062 erros, somando as falhas dos outros módulos, o que não demonstra nada sobre o *pooling*. No recorte encadeado das convoluções (`CONV1_ONLY = 0` e `DENSE_EN = 0`), a macro em `rtl/conv_datapath.sv` injeta outra falha: a conv2 usa o M0 da conv1 (1.640.912.633 no lugar de 1.323.818.692); no recorte do passo 3 (`DENSE_EN = 1` e `FC3_EN = 0`), a macro troca o M0 das densas e a falha é a do banco `tb_fc12`; no modo padrão (`DENSE_EN = 1` e `FC3_EN = 1`), os M0 das densas ficam corretos e a macro estende com zero os 16 bits baixos do viés da fc3, falha do banco `tb_rede`. A conv1 e o pool1 não são tocados por essa escolha, e o erro aparece só no pool2; os 17.189 erros ficam nos 40.000 valores do pool2 comparados no log `conv2_bug.log`. A contagem de erros do `sim-conv2` (0) e a do `sim-conv2-bug` (17.189) são as do `vvp`, como nos demais alvos.

Como conferência da correção de ocupação, o mesmo banco foi recompilado com a expressão de `busy` anterior (`c_busy | drain_we | end_seen`, sem o registro de execução): reprovou nas 100 imagens com `busy caiu em 3 ciclos entre o start e o done`, exatamente a lacuna que liberava a porta da imagem antes do fim do escoamento.

## Opções de síntese

A síntese do acelerador completo foi executada em quatro compilações (cinco execuções) no Quartus Prime 25.1 Lite em 18/12/2026, com o projeto `quartus/acelerador/`. A primeira, executada duas vezes às 12:07, parou no erro 10686 (`IMG_FILE has an aggregate value`) antes da elaboração. A segunda, das 12:56 às 13:09, elaborou `top_de10`, terminou a análise e síntese com `0 errors, 51 warnings` e parou no Fitter no erro de capacidade 170011 (139.178 blocos combinacionais contra 83.820 do dispositivo), com `act_buf` em 119.820 ALUTs e `img_mem` não inferida como RAM; o relatório parcial do Fitter registrou 70 blocos M10K (69 das três ROMs de `param_mem` mais 1 de `altshift_taps`). A terceira, das 17:02 às 17:04, elaborou `top_de10` e falhou durante a elaboração de `act_buf` (`Warning (10240)`, `Error (10166)` e `Error (12152)`, 2 erros e 26 avisos, código 3), por um latch em `bank_ctl`, e não chegou ao Fitter. A quarta, das 17:33 às 17:47, concluiu análise e síntese, Fitter e temporização com 0 erros e 55 avisos e código 0: o `act_buf` ficou em lógica, com 0 M10K, 0 bits em bloco, 10.899 ALUTs e 20.763 registradores no Fitter (10.897 ALUTs e 20.762 registradores no mapa, 108.923 ALUTs a menos que na segunda), e a `img_mem` foi inferida em 80 blocos M10K, com profundidade de 78.400 palavras. O dispositivo usou 80 + 4 + 64 + 1 + 1 = 150 dos 553 blocos M10K (27,12%) e 1.167.709 bits de memória em bloco (20,62%), com 96 DSP, 15.802 ALMs, 22.805 registradores e 67 pinos; os avisos 276007 e 127005 não reapareceram. O erro de capacidade ficou resolvido, mas a temporização não atende a 50 MHz: `Critical Warning (332148): Timing requirements not met`, Fmax de 28,88 MHz e folga de setup de -14,627 ns no modelo lento de 1.100 mV e 85 °C; o código 0 não comprova operação a 50 MHz. Os logs e relatórios estão em `quartus/relatorios/` (sufixos `-2`, `-3` e `-4`) e o registro, com a causa e a correção, em `quartus/acelerador/README.md`.

A compilação de referência de 19/12/2026 fechou a temporização a 50 MHz com o RTL de então (36.427 ciclos por imagem). O RTL atual, com a PLL e o *pipeline* mais fundo, fechou os 100 MHz num ensaio, com `act_buf` em 16 blocos M10K e folga positiva nos quatro modelos (`docs/temporizacao.md`). São números de ensaio; a compilação de referência a 100 MHz, com o log em `entrada/`, ainda falta.

## O que fica de fora

- Compilação de referência do RTL atual, que confirma o fechamento dos 100 MHz obtido em ensaio, e medição na placa.
- A carga da imagem pelo mecanismo de memória (M3.1): aqui o testbench escreve os 784 bytes pela porta de escrita.
- O contador de ciclos em hardware e a saída da classe prevista na placa (M3.1 e M3.2): o `pred_class` existe no caminho de dados, mas não é exigido na verificação em placa deste passo.

## O que isto permite descrever no TCC

- Capítulo 3, seção de arquitetura do acelerador: a organização completa do caminho de dados (conv1, conv2, fc1, fc2 e fc3 encadeadas), com o comando atrasado até a chegada dos dados (latência de 2 ciclos no `act_buf` e de 1 no `param_mem`), a requantização em ponto fixo com o `m0` escolhido pelo `layer` e o viés por canal ou por neurônio, o *pooling* 2 × 2 fundido, o escoamento das densas um byte por ciclo, a fc3 sem requantização com os *logits* em int32 gravados no banco de *logits* do `act_buf` e o argmax da classe prevista, os 32.413 ciclos do par de convoluções no recorte `DENSE_EN = 0`, os 36.346 ciclos do recorte `FC3_EN = 0` e os 36.404 ciclos de leitura e 36.432 ciclos medidos da inferência completa, com a requantização em quatro etapas registradas e o argmax da fc3 em árvore registrada (10 → 5 → 3 → 2 → 1), descritos como **implementados e verificados em simulação**.
- Capítulo 4, seção de implementação e verificação funcional: as duas convoluções completas, com 117.600 valores do pool1 e 40.000 valores do pool2 conferidos bit a bit nas 100 imagens, as camadas densas fc1 e fc2, com 12.000 e 8.400 valores conferidos bit a bit (20.400 no total), e a fc3, com os 1.000 *logits* e as 100 classes conferidos bit a bit contra `mem/test_logits_int8.mem` e `mem/test_pred_int8.mem`, com as falhas injetadas demonstrando que os bancos reprovam. Com a rede inteira no repositório e a equivalência bit a bit nas 100 imagens documentada nos logs, **fica aberta a comporta da seção de implementação e verificação funcional do Capítulo 4**; os relatórios do Quartus do acelerador completo existem para recursos e temporização, inclusive a violação da meta de 50 MHz (Fmax de 28,88 MHz e folga de setup de -14,627 ns na quarta compilação, em `quartus/acelerador/README.md`), e continuam fechadas as comportas de latência e speedup (T_HW no contador de ciclos, M3.1 e M3.2) e de energia (Power Analyzer e EPE). A seção de recursos e temporização do Cap. 4 segue adiada até a compilação de referência do RTL atual.
