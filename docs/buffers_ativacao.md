# Buffers de ativação no chip (M2.3, passo 2)

Os buffers de ativação guardam os mapas de ativação INT8 com sinal da LeNet-5 e os logits da fc3 em INT32, e os entregam ao caminho de dados no formato do mapeamento base (a) da [especificação numérica](especificacao_numeros.md). O pooling 2×2 é fundido à convolução, de modo que os mapas de saída da conv1 e da conv2 nunca são gravados. O módulo é `rtl/act_buf.sv`, o banco de testes é `tb/tb_act_buf.sv` e a verificação roda no Icarus Verilog 12 com `make sim-act` e `make sim-act-bug`.

O passo 2 cobre apenas a memória. O controlador, a requantização e o caminho de dados são os passos seguintes da M2.3 e da M2.4. A imagem de entrada é aplicada na escrita; no sistema completo ela virá do mecanismo de carga da M3.1.

## Organização

Cinco mapas INT8 contíguos e um banco de logits INT32, com leitura síncrona (2 ciclos nos mapas, 1 nos logits):

| Mapa | Base (byte) | Bytes | Conteúdo |
|---|---:|---:|---|
| IMG | 0 | 784 | imagem 28 × 28, ordem `[lin][col]` |
| POOL1 | 784 | 1.176 | 6 canais × 14 × 14 |
| POOL2 | 1.960 | 400 | 16 canais × 5 × 5 |
| FC1 | 2.360 | 120 | 120 neurônios |
| FC2 | 2.480 | 84 | 84 neurônios |
| **Ativações INT8** | | **2.564** | |
| LOGITS | banco à parte | 10 × 4 = 40 | logits da fc3 em INT32 |
| **Total** | | **2.604** | |

Contas de conferência: 784 + 1.176 = 1.960; 1.960 + 400 = 2.360; 2.360 + 120 = 2.480; 2.480 + 84 = 2.564; 2.564 + 40 = 2.604 bytes.

O total de 2.604 B e o pico de 1.960 B (784 da imagem mais 1.176 do pool1) são os mesmos da Seção 6.3 e da seção "Memória" da especificação numérica. A fusão do pooling é o que permite o pico de 1.960 B: sem ela, o pool1 precisaria ler a saída inteira da conv1, com pico de 5.880 B.

Os logits ficam no próprio módulo, em um banco de 10 palavras de 32 bits. A decisão evita um segundo bloco de memória no caminho de dados: a fc3 grava os 10 logits e a lógica de argmax os lê pelo mesmo módulo. O custo são 40 B, já contados nos 2.604 B.

## Endereçamento e preenchimento

A escrita tem um byte por ciclo (`wr_en`, `wr_addr` de 12 bits, `wr_data`). Endereços a partir de 2.564 são ignorados, e o testbench confere que escrever um byte não altera os vizinhos.

A leitura tem dois modos, ambos com o mesmo byte para o mesmo endereço:

- **16 ativações por ciclo (128 bits)**, para as convoluções: `rd16_map`, `rd16_row` e `rd16_col` selecionam um mapa e uma faixa de 16 posições consecutivas de **uma linha**. O `rd16_row` é um índice único que percorre os canais em sequência, `linha global = canal × altura do canal + linha dentro do canal`, o que coincide com a ordem de armazenamento `[canal][lin][col]`.
- **1 ativação por ciclo (8 bits)**, para as camadas densas: `rd1_map` e `rd1_off` apontam um byte dentro do mapa.

O **preenchimento de 2 pixels da conv1 é feito por endereçamento dentro do módulo**, e não pelo controlador. Na leitura do mapa IMG as coordenadas são as da visão 32 × 32: as linhas 0 e 1 e as colunas 0 e 1, bem como as linhas 30 e 31 e as colunas 30 e 31, devolvem zero, e as demais devolvem o pixel `(linha − 2, coluna − 2)` da imagem 28 × 28. A escolha tem três motivos: o preenchimento não ocupa memória (os 784 B continuam sendo 784 B), o controlador não precisa tratar borda e o comportamento fica verificável de forma exaustiva no testbench. O custo é a lógica de endereço da porta de 16, que já precisa existir para o resto.

A mesma regra vale para as linhas mais curtas que 16 posições: nas faixas do pool1 (14 posições), do pool2 (5) e da fc1 e fc2 (120 e 84 em uma linha só), as posições além da largura devolvem zero. Isso permite ler uma linha inteira com uma faixa de 16 sem que o controlador mascare o resultado.

## Leitura e latência

Nas duas portas dos mapas (`rd1` e `rd16`) a latência é de **2 ciclos**: a primeira borda de subida que amostra o endereço e a habilitação calcula e registra o endereço de cada banco (estágio de endereço) e a segunda lê o bloco M10K; o dado novo aparece logo após essa segunda borda e, até lá, a saída mantém o valor anterior. O estágio de endereço foi acrescentado para a [temporização a 100 MHz](temporizacao.md). O banco de logits continua com 1 ciclo, o mesmo contrato da memória de parâmetros. A saída de uma porta só é válida depois de uma leitura habilitada dela; com a própria porta e a outra desabilitadas, a saída mantém o valor.

A leitura das ativações é organizada em 16 bancos lógicos (a palavra é o endereço dividido por 16 e o banco é o resto módulo 16), com uma porta de leitura cada; cada banco é uma instância do módulo `act_bank` e ocupa um bloco M10K (ensaios de 19/12, abaixo). Como `rd1` e `rd16` nunca são habilitadas no mesmo ciclo em `rtl/conv_datapath.sv` (`rd16` é o `busy` do `ctrl_conv`; `rd1` é o `rd1_en` do `ctrl_dense` ou a porta de conferência com `run = 0`; o `ctrl_dense` só é armado em `conv_end`, quando o `ctrl_conv` já está ocioso), as duas portas compartilham a porta de leitura de cada banco. Se as duas forem habilitadas juntas por engano, prevalece `rd16`. A saída inativa, portanto, só pode ser considerada válida quando a outra porta também está desabilitada; fora disso, uma leitura habilitada na outra porta pode alterar o banco correspondente e a saída inativa. Exemplo pelo código, com a imagem 0 carregada: `rd1` no deslocamento 0 devolve 0; em seguida, só `rd16` na linha 10 e coluna 18 lê o byte 240, de valor 99, no banco 0, e `rd1_data` passa a 99 com `rd1_en = 0`, duas bordas depois. O caminho de dados não usa a saída inativa; para a porta habilitada, o valor é sempre o da leitura dela naquela borda, ou zero antes da primeira leitura (`rd1_seen`, `rd16_seen`).

O registrador de saída de cada banco e os registradores de endereço não têm reset (só as habilitações atrasadas têm), condição adotada no projeto para permitir a inferência de M10K. A saída do módulo é forçada a zero por um sinalizador com reset (`rd1_seen`, `rd16_seen`, `lg_seen`) até a primeira leitura habilitada daquela porta, preservando o zero visto depois do `rst_n`. O banco de logits tem leitura registrada sem reset no registrador de dado e a mesma trava de zero na saída.

O testbench confere o contrato nas duas portas, instante a instante, em **todas as 86.773 leituras habilitadas** da simulação: 80.185 pela porta de 1 (78.400 da imagem, 1.780 dos mapas de padrão e 5 de retenção e isolamento), 6.578 pela porta de 16 (6.400 faixas da imagem e 178 faixas dos mapas, que cobrem 2.848 posições) e 10 leituras de logits. São 86.773 verificações de latência, 0 erros.

As habilitações são desligadas depois da borda que amostra o endereço. Sem isso, a porta continuaria habilitada durante as escritas e os intervalos entre fases e faria leituras que ninguém confere: na versão anterior do banco de testes eram 166.297 habilitações para 86.772 conferências. Agora um monitor independente conta, a cada borda de subida com `rst_n = 1`, as leituras habilitadas de cada porta, e o resumo exige igualdade com a contagem do testbench (`rd1=80185 rd16=6578 logits=10 total=86773`). Uma habilitação sem conferência reprova o teste, e a conferência do próprio monitor foi exercitada: com os desligamentos removidos de propósito, ele acusa `porta de 16: 86098 leituras habilitadas, 6578 conferidas` e o teste falha.

## Bits, estimativa e implementação em M10K

Três grandezas diferentes não se substituem: a capacidade em bits, a largura de leitura e a ocupação física em blocos, que só a síntese decide.

**Capacidade.** 2.604 B = 20.832 bits, dos quais 20.512 bits de ativações INT8 (2.564 B) e 320 bits de logits (10 × 32).

**Largura de leitura.** 128 bits por ciclo na porta das convoluções (16 posições de 8 bits) e 8 bits por ciclo na porta das densas. A capacidade não garante a largura: quem a sustenta é a organização dos bancos.

**Arredondamento dos bancos.** Cada uma das 16 posições da faixa vem de um banco próprio: o banco é o resto da divisão do endereço por 16 e a palavra é o quociente. Conta: ⌈2.564 / 16⌉ = 161 palavras por banco; 16 × 161 × 8 = 20.608 bits = 2.576 B, ou seja, 12 B de folga sobre os 2.564 B lógicos.

| Item | Bits |
|---|---:|
| 16 bancos de 161 × 8 | 20.608 |
| Logits 10 × 32 | 320 |
| **Total físico** | **20.928** |

**Piso por capacidade.** 20.928 bits são 0,37 % dos 5.662.720 bits de M10K do dispositivo. Com 10.240 bits por bloco, ⌈20.928 / 10.240⌉ = **3 blocos** é o menor número possível; a organização em 16 bancos independentes, um por posição da faixa, não aproveita esse piso.

**Estimativa feita antes da quarta compilação.** Cada banco é uma memória simples de duas portas (uma escrita e uma leitura registrada, sem reset na saída), de 161 palavras de 8 bits. No aspecto mais comum do M10K, 1.024 × 10, um banco de 161 palavras × 8 bits cabe num bloco (161 ≤ 1.024 na profundidade e 8 ≤ 10 na largura): são 16 blocos. O banco de logits (10 × 32) cabe em 1 bloco no aspecto 256 × 40 ou fica em 320 registradores, se o Quartus preferir lógica: 16 ou 17 blocos no total, 2,89 % a 3,07 % dos 553 M10K do dispositivo. **É estimativa; a contagem exata e a inferência dos blocos dependem da compilação.** A terceira compilação, executada em 18/12/2026 das 17:02 às 17:04, falhou durante a elaboração de `act_buf` (`Warning (10240)`, `Error (10166)` e `Error (12152)`, 2 erros e 26 avisos, código 3), sem chegar ao Fitter.

**O que a segunda compilação mostrou.** A análise e síntese da segunda compilação do acelerador, de 18/12/2026 (log em `quartus/relatorios/2026-12-18-quartus-acelerador-2.txt`), terminou com sucesso (`Quartus Prime Analysis & Synthesis was successful. 0 errors, 51 warnings`, linha 417); o Fitter é que falhou, com `Error (170011): Design contains 139178 blocks of type combinational node. However, the device contains only 83820 blocks.` (relatório em `quartus/relatorios/2026-12-18-quartus-acelerador-2-map.rpt` e `-2-fit.rpt`). Na tabela "Resource Utilization by Entity" do `.map.rpt`, `act_buf:u_act` aparecia com 119.820 ALUTs combinacionais (86,09 % dos 139.178 do topo: 100 × 119.820 / 139.178 = 86,09 %), 20.648 registradores e 0 bits de memória em bloco: as 17 portas de leitura de endereço livre tinham virado registradores com multiplexadores, e não blocos M10K. A organização em 16 bancos intercalados, com rotação das pistas na saída, foi a correção feita no código para esse erro; a terceira, das 17:02 às 17:04, falhou durante a elaboração de `act_buf`, sem chegar ao Fitter, e a redução de ALUTs e a ocupação em M10K foram avaliadas na quarta compilação.

**O que a quarta compilação mostrou.** A quarta compilação, de 18/12/2026 das 17:33 às 17:47 (log em `quartus/relatorios/2026-12-18-quartus-acelerador-4.txt`, relatórios `-4-map.rpt`, `-4-fit.rpt` e `-4-sta.rpt`), concluiu a análise e síntese, o Fitter e a temporização com 0 erros e 55 avisos, código 0. O `act_buf` usou **0 M10K** e 0 bits de memória em bloco, com 10.899 ALUTs combinacionais e 20.763 registradores no Fitter (10.897 ALUTs e 20.762 registradores no mapa); contra 119.820 ALUTs na segunda compilação, foram 119.820 - 10.897 = 108.923 ALUTs a menos no mapa. A queda de ALUTs resolveu o erro de capacidade 170011 sem converter as ativações em M10K: os 16 bancos lógicos e o banco de logits ficaram em lógica, e a estimativa de 16 a 17 blocos M10K não se confirmou. A `img_mem` foi inferida em 80 blocos M10K, com profundidade de 78.400 palavras e 627.200 bits; com as três ROMs de `param_mem` em 69 blocos M10K (4 + 64 + 1) e 1 bloco de `altshift_taps`, o dispositivo usou 80 + 69 + 1 = 150 dos 553 blocos M10K (27,12%) e 1.167.709 bits de memória em bloco. Os avisos `Info (276007)` e `Critical Warning (127005)` não reapareceram. A temporização, porém, não atende a 50 MHz: `Critical Warning (332148)`, Fmax de 28,88 MHz e folga de setup de -14,627 ns no modelo lento de 1.100 mV e 85 °C; o código 0 não comprova operação a 50 MHz.

**O que os ensaios de 19/12 mostraram.** Com o atributo `ramstyle = "M10K"` e a memória ainda declarada dentro do `generate`, os bancos continuaram em registradores, sem aviso do Quartus (ensaio 2). Com cada banco no módulo `act_bank`, o `act_buf` passou a ocupar **16 blocos M10K**, e o banco de logits fica em registradores (ensaio 3, código 0 de `compilar.sh`, modo de leitura durante escrita `OLD_DATA`, o mesmo da simulação). No mesmo passo, o endereço de cada banco passou a ser `base / 16`, mais 1 quando o banco vem antes de `base % 16`, sem um somador por pista. São números de ensaio; o registro está em `docs/temporizacao.md`.

A simulação comprova o conteúdo, o endereço de cada posição e as saídas registradas do RTL. Ela não comprova a organização em blocos, que é do sintetizador.

## Ordem das saídas adotada e custo da inferência

A ordem das saídas foi decidida em 09/12/2026: **a hipótese 2, grupos alinhados à linha, é a ordem adotada**. Nesta ordem, as convoluções custam **32.400 ciclos** (8.400 da conv1 mais 24.000 da conv2, 648,00 µs a 50 MHz). Somados aos 4.004 ciclos das camadas densas, os **36.404 ciclos (728,08 µs)** passam a ser a estimativa analítica do custo da inferência, ao lado dos 28.154 ciclos do modelo base, que continuam como número de referência da especificação numérica (`docs/especificacao_numeros.md`). A hipótese 1 fica registrada como alternativa estudada e descartada, com os números dela, porque é dela que sai a comparação que justifica a escolha.

A porta de 16 entrega 16 posições consecutivas de uma linha. Três coisas diferentes entram nessa conta e não podem ser confundidas: o grupo de 16 saídas do modelo, a janela de pooling 2 × 2 e a leitura por termo do kernel. A janela de pooling é consumida do fluxo de saída da convolução, no caminho de dados, e não gera leitura neste buffer; o buffer guarda só o resultado do pooling, lido linha a linha pela conv2 e pela fc1.

**O que a Seção 6.3 diz.** O modelo agrupa as saídas do mesmo canal e, na versão com pooling fundido, cada grupo de 16 saídas reúne quatro janelas 2 × 2 completas. Na conv1, a primeira janela precisa das posições 0, 1, 28 e 29 do mapa antes do pooling: um grupo não é, portanto, 16 posições consecutivas de uma linha. Como os resultados parciais de pooling serão guardados e combinados entre grupos é o que o modelo de ciclos não detalha, e é também o que falta para atribuir uma latência à arquitetura. O buffer implementado não decide essa questão.

**Hipótese 1: grupo linear.** Uma leitura possível enumera as saídas do mapa antes do pooling em ordem linear e toma 16 saídas consecutivas por grupo. Nessa enumeração, conferida por script:

- **conv1**: 28 saídas por linha, 49 grupos por canal. **21 dos 49 grupos de cada canal atravessam a fronteira de linha** (126 nos 6 canais), e cada um ocupa duas linhas. O padrão se repete a cada 7 grupos, que cobrem 112 saídas, ou 4 linhas.
- **conv2**: 10 saídas por linha, 100 saídas por canal, 7 grupos. **6 dos 7 grupos de cada canal atravessam** (96 nos 16 canais). Dois deles, os que começam nas saídas 16 e 48, ocupam **três linhas cada**; só o último, de 96 a 99, cabe em uma linha.

O custo de uma leitura extra não é por grupo, é por **termo do kernel**: o produto escalar de cada saída tem 25 termos na conv1 e 150 na conv2, e em cada termo as 16 entradas do grupo precisam ser lidas. Se um grupo que ocupa duas linhas exigir duas leituras por termo e um que ocupa três exigir três, as leituras extras condicionais seriam:

- conv1: 126 grupos × 25 termos × 1 leitura extra = 3.150 leituras;
- conv2: por canal, 4 grupos de duas linhas e 2 grupos de três linhas, isto é, (4 × 1) + (2 × 2) = 8 leituras extras por termo; 8 × 150 = 1.200 leituras por canal; × 16 canais = 19.200;
- soma condicional: 22.350 leituras extras.

Essas contas são de **leitura**, não de latência. Somá-las aos 28.154 ciclos do modelo base, ou derivar daí um tempo e um uso de MACs, pressupõe um cronograma de acessos e um acúmulo dos resultados parciais de *pooling* entre grupos. Esse cronograma está na Situação, e é dele que sai o total desta hipótese.

**Hipótese 2: grupos alinhados à linha.** Cada grupo de 16 saídas fica dentro de uma linha, com ⌈largura / 16⌉ grupos por linha e zero nas posições que sobram. Converter isso em um total de leituras exige fixar antes como as janelas fundidas se distribuem pelas linhas, e essa distribuição está na Situação, com a janela consumida entre a linha par e a ímpar. Há ainda pistas de saída a desabilitar: na conv2, uma leitura do pool1 a partir da coluna 0 pode fornecer 14 bytes válidos, embora a linha tenha apenas 10 saídas, e o caminho de dados precisa mascarar as quatro posições excedentes. Como na hipótese 1, a contagem de leituras só vira total com o cronograma da fusão do *pooling*, que está na Situação.

**Situação.** As duas hipóteses foram cronometradas, grupo a grupo e ciclo a ciclo, por `scripts/cronograma_saidas.py` (saída em `docs/logs/cronograma_saidas.log`), com as premissas da Seção 6.3: 16 MACs, 50 MHz, uma leitura de 16 posições de uma linha por ciclo e sem esperas de memória. A premissa de uma leitura por ciclo fixa o custo dos grupos que cruzam linha: um termo que precise de entradas de duas linhas ocupa dois ciclos, e de três linhas, três ciclos. Cada ciclo de leitura identifica o grupo, o termo do kernel, a linha de entrada servida pela porta `rd16` no endereço plano do buffer (com o preenchimento da conv1 e o canal de entrada do pool1) e a faixa de pistas que acumulam naquele ciclo; é dessa contagem que saem as pistas ociosas. O termo fixa o canal de entrada e o deslocamento vertical: na conv1, o termo 10 é o deslocamento 2 do filtro 5 × 5 e lê a linha 2; na conv2, o termo 25 abre o canal de entrada 1 e lê a linha 14 do `pool1`. A faixa de pistas mostra quais MACs trabalham: no grupo linear 1 da conv1, o termo 0 usa as pistas 0 a 11 na linha 0 e as pistas 12 a 15 na linha 1. Trecho literal da amostra padrão do script:

```text
      ciclo  grupo  termo  linha  pistas      uteis  ociosas
          0      0      0      0        0-15     16        0
         10      0     10      2        0-15     16        0
         25      1      0      0        0-11     12        4
         26      1      0      1       12-15      4       12
         45      1     10      2        0-11     12        4
         46      1     10      3       12-15      4       12
```

As camadas fc1, fc2 e fc3 entram com os valores do modelo, sem mudança, porque não dependem da ordem das saídas das convoluções.

**Conferência do modelo base.** O script reproduz os 28.154 ciclos: 7.350 + 16.800 + 3.200 + 720 + 84 = 28.154, com a linha de saída `conferencia com 28.154 ciclos da Secao 6.3: OK (28.154 ciclos)`. Os 7.350 e os 16.800 contam um ciclo por termo em todos os grupos, inclusive nos 126 grupos da conv1 e nos 96 da conv2 que cruzam linha; o custo desses cruzamentos é o que as contas abaixo medem. Como toda leitura ocupa um ciclo, as leituras e os ciclos das convoluções coincidem.

| Ordem | Camada | Ciclos | Leituras | Leituras a mais que o modelo base | Pistas ociosas (MAC-ciclo) | Pico de parciais de *pooling* |
|---|---|---:|---:|---:|---:|---:|
| Hipótese 1 | conv1 | 10.500 | 10.500 | 3.150 | 50.400 (30,00%) | 12 |
| Hipótese 1 | conv2 | 36.000 | 36.000 | 19.200 | 336.000 (58,33%) | 4 |
| Hipótese 2 | conv1 | 8.400 | 8.400 | 1.050 | 16.800 (12,50%) | 14 |
| Hipótese 2 | conv2 | 24.000 | 24.000 | 7.200 | 144.000 (37,50%) | 5 |

As pistas ociosas da hipótese 1 somam duas parcelas. A primeira são as posições de grupo sem saída válida: 0 na conv1 e 12 no último grupo de cada canal da conv2, o que dá 28.800 MAC-ciclos. A segunda são os ciclos de leitura extra, em que a linha servida não contém todas as saídas do grupo: 50.400 na conv1 (30,00% dos 168.000 MAC-ciclos) e 307.200 na conv2, que com os 28.800 das posições vazias fecham os 336.000 (58,33% dos 576.000). Na hipótese 2 não há leitura extra: as posições vazias são 0 no primeiro e 4 no segundo grupo de cada linha da conv1 (16 e 12 saídas válidas) e 6 no grupo único de cada linha da conv2.

**Hipótese 1.** 50.504 ciclos = 10.500 + 36.000 + 4.004, ou 1.010,08 µs, 79,38% acima do modelo base. Na conv1, 168 grupos ocupam uma linha e 126 ocupam duas: (28 × 1 + 21 × 2) × 25 = 1.750 ciclos por canal, × 6 = 10.500, dos quais 3.150 são leitura extra. Na conv2, 1 grupo ocupa uma linha, 4 ocupam duas e 2 ocupam três: (1 × 1 + 4 × 2 + 2 × 3) × 150 = 2.250 ciclos por canal, × 16 = 36.000, com 19.200 de leitura extra. As pistas ociosas são 50.400 na conv1 (30,00% dos 168.000 MAC-ciclos) e 336.000 na conv2 (58,33% dos 576.000), quase todas dos ciclos de leitura extra, e o pico de parciais de *pooling* fica em 12 e 4.

**Hipótese 2.** 36.404 ciclos = 8.400 + 24.000 + 4.004, ou 728,08 µs, 29,30% acima do modelo base. Na conv1, ⌈28/16⌉ = 2 grupos por linha: 28 × 2 = 56 grupos por canal, 56 × 25 = 1.400 ciclos por canal, × 6 = 8.400. Na conv2, ⌈10/16⌉ = 1 grupo por linha: 10 × 1 × 150 = 1.500 ciclos por canal, × 16 = 24.000. Nenhum grupo cruza linha, então não existe leitura extra: a diferença para o modelo base, 1.050 e 7.200 ciclos, vem dos grupos de linha com pistas desabilitadas, 12,50% das pistas na conv1 e 37,50% na conv2. O pico de parciais de *pooling* é 14 e 5, uma ou duas unidades acima da hipótese 1.

**Ordem adotada.** A hipótese 2, grupos alinhados à linha, adotada em 09/12/2026. Ela gasta 14.100 ciclos menos que a hipótese 1 (36.404 contra 50.504), isto é, 282,00 µs a menos, 27,92% do total da hipótese 1, com 14.100 leituras a menos e nenhuma leitura extra. O preço são 160.800 MAC-ciclos ociosos (16.800 + 144.000), contra 386.400 na hipótese 1 (50.400 + 336.000), dos quais 357.600 vêm dos 22.350 ciclos de leitura extra, a 16 pistas cada. A comparação, portanto, é de MAC-ciclos com MAC-ciclos: a hipótese 2 desperdiça 225.600 MAC-ciclos a menos, além de gastar 14.100 ciclos de relógio a menos. Ficam dois e um registradores de 8 bits a mais no acumulado do *pooling* (14 contra 12 na conv1, 5 contra 4 na conv2). A recomendação supõe a distribuição de janelas que o script adota: a janela 2 × 2 é consumida entre a linha par e a ímpar do mapa antes do *pooling*, e o pico de 14 e de 5 parciais cobre a troca de linha. A hipótese 1 fica como alternativa estudada e descartada, com os números dela, e a hipótese 2 é a ordem **adotada**.

**Números e limites.** Os 36.404 ciclos são estimativa analítica desta ordem. Aparecem ao lado dos 28.154 ciclos da Seção 6.3 e não os substituem. A quarta compilação concluiu a síntese e o posicionamento (ver `quartus/acelerador/README.md`): a segunda tinha parado no Fitter no erro 170011, a terceira falhou durante a elaboração de `act_buf` e a quarta resolveu a capacidade com o `act_buf` em lógica (0 M10K) e a `img_mem` em 80 blocos M10K, mas a temporização não atende a 50 MHz (Fmax de 28,88 MHz e folga de -14,627 ns). A latência de um ciclo por grupo e as esperas de memória reais continuam fora da conta, como no modelo base.

## Verificação

```bash
make sim-act        # RTL correto: TEST PASSED, 272.221 verificações, 0 erros, vvp retorna 0
make sim-act-bug    # falha injetada: TEST FAILED, 16.252 erros, vvp retorna 1
make cronograma     # conta analítica das duas ordens; refaz a conferência dos 28.154
make vetores-ctrl   # grava o rastro da hipótese 2 em sim/vetores/ctrl_conv_h2.mem
make sim-ctrl       # controlador contra o rastro: TEST PASSED, 421.230 verificações, 0 erros
make sim-ctrl-bug   # falha injetada: TEST FAILED, 4.200 erros, vvp retorna 1
```

Log do cronograma, `docs/logs/cronograma_saidas.log` (trecho da conferência e do resumo):

```text
[1] Conferencia do modelo base da Secao 6.3 (1 leitura por termo)
  conv1: 6 canais x 49 grupos x 25 termos = 7.350
  conv2: 16 canais x 7 grupos x 150 termos = 16.800
  fc1: 8 grupos x 400 = 3.200
  fc2: 6 grupos x 120 = 720
  fc3: 1 grupo x 84 = 84
  total = 7.350 + 16.800 + 3.200 + 720 + 84 = 28.154
  tempo a 50 MHz = 563,08 µs
  conferencia com 28.154 ciclos da Secao 6.3: OK (28.154 ciclos)

[2] Hipotese 1: grupo linear
  conv1:
    pistas ociosas (MAC sem saida util): 50.400 de 168.000 MAC-ciclos (30,00 %) = 0 das posicoes vazias dos grupos + 50.400 dos ciclos de leitura extra
  conv2:
    pistas ociosas (MAC sem saida util): 336.000 de 576.000 MAC-ciclos (58,33 %) = 28.800 das posicoes vazias dos grupos + 307.200 dos ciclos de leitura extra
  total cronometrado: 46.500 + 4.004 = 50.504 ciclos = 1.010,08 µs

[4] Comparacao e recomendacao
  hipotese 1: 50.504 ciclos = 1.010,08 µs; 46.500 leituras nas convolucoes
  hipotese 2: 36.404 ciclos = 728,08 µs; 32.400 leituras nas convolucoes
  a hipotese 2 gasta 14.100 ciclos a menos (282,00 µs), 27,92 % do total da hipotese 1
  e 14.100 leituras a menos

[5] Conferencia com docs/buffers_ativacao.md
  grupos que cruzam linha, hipotese 1: conv1 126, conv2 96; documento: 126, 96
  grupos que cruzam linha, hipotese 2: conv1 0, conv2 0 (por construcao)
  conferencia das contagens do documento: OK
```

Código de saída do `python3 scripts/cronograma_saidas.py`: 0.

Log do RTL correto, `sim/logs/act_buf_ok.log`:

```text
 imagem, 1 por ciclo (100 x 784):    78400 verificacoes,           0 erros
 imagem, 16 por ciclo (100 x 1024): 102400 canais conferidos,           0 erros
   dos quais preenchimento:           24000 canais conferidos,           0 erros
 pool1  1 por ciclo: 1176 verificacoes,           0 erros
 pool1 16 por ciclo: 1344 canais conferidos,           0 erros
 pool2  1 por ciclo:  400 verificacoes,           0 erros
 pool2 16 por ciclo: 1280 canais conferidos,           0 erros
 fc1    1 por ciclo:  120 verificacoes,           0 erros
 fc1   16 por ciclo:  128 canais conferidos,           0 erros
 fc2    1 por ciclo:   84 verificacoes,           0 erros
 fc2   16 por ciclo:   96 canais conferidos,           0 erros
 logits INT32:         10 verificacoes,           0 erros
 retencao/isolamento:   4 verificacoes,           0 erros
 latencia:            86773 leituras conferidas,           0 erros
 leituras habilitadas: rd1=80185 rd16=6578 logits=10 total=86773
 ciclos simulados: 167075
 *** TEST PASSED (272221 verificacoes, 0 erros) ***
Código de saída do vvp: 0
```

Log da falha injetada, `sim/logs/act_buf_bug.log`, com `-DINJECT_BUG` usando preenchimento de 1 pixel em vez de 2:

```text
 imagem, 1 por ciclo (100 x 784):    78400 verificacoes,           0 erros
 imagem, 16 por ciclo (100 x 1024): 102400 canais conferidos,       16252 erros
   dos quais preenchimento:           24000 canais conferidos,           0 erros
 latencia:            86773 leituras conferidas,           0 erros
 leituras habilitadas: rd1=80185 rd16=6578 logits=10 total=86773
 *** TEST FAILED (16252 erros) ***
FATAL: tb/tb_act_buf.sv:575: testbench detectou divergencia entre o buffer e o esperado
Código de saída do vvp: 1
```

Os 16.252 erros ficam todos na leitura da imagem pela porta de 16, como esperado de um deslocamento de borda: a porta de 1, que não usa o preenchimento, continua com 0 erros nos 78.400 valores, e os mapas de padrão não são afetados. O preenchimento em si não acusa erro porque o MNIST tem borda de zeros: com um pixel a menos, as posições de borda passam a ler pixels da coluna 0 ou da linha 0 da imagem, que também são zero. O deslocamento aparece no miolo, onde o valor muda.

O total de 272.221 é a soma de 3 verificações de reset, 78.400 da imagem pela porta de 1, 102.400 posições da imagem pela porta de 16 (24.000 delas de preenchimento), 1.176 + 400 + 120 + 84 valores dos mapas de padrão pela porta de 1, 1.344 + 1.280 + 128 + 96 posições dos mesmos mapas pela porta de 16, 10 logits, 4 de retenção e isolamento, 86.773 de latência e 3 de igualdade entre leituras habilitadas e conferidas.

A fase 5 relê a posição-alvo `FC2 + 1` antes e depois da tentativa de escrita com `wr_en = 0` e compara os dois valores; uma escrita indevida nessa posição muda o segundo valor e reprova. A comparação não depende de a saída ter ficado retida: ela olha o conteúdo, lido pela porta de 1.

## O que isto permite descrever no TCC

- Capítulo 3, seção de arquitetura do acelerador: a organização das ativações no chip, com os cinco mapas, o mapa de endereços, o preenchimento por endereçamento, a banda de 128 bits e os 16 bancos intercalados por endereço módulo 16, descritos como **implementados e verificados em simulação**; na quarta compilação os 16 bancos lógicos ficaram em lógica, com 0 blocos M10K para o `act_buf` (10.899 ALUTs e 20.763 registradores no Fitter), e a estimativa anterior de 16 a 17 blocos de M10K não se confirmou. Nos ensaios de 19/12/2026, o `act_buf` passou a ocupar 16 blocos M10K, um por banco (`docs/temporizacao.md`).
- Capítulo 4, seção de implementação e verificação funcional: a parte das ativações, com 78.400 valores da imagem e os mapas de saída conferidos contra o padrão. Na etapa deste documento a comporta ainda estava fechada, porque exigia também o controlador e o caminho de dados (M2.3 e M2.4); com a rede completa e a equivalência bit a bit nas 100 imagens documentadas em `docs/caminho_dados.md`, a seção está liberada.
- A ordem das saídas está decidida: hipótese 2, grupos alinhados à linha, **adotada**. Os 36.404 ciclos (728,08 µs) são a estimativa analítica desta ordem, ao lado dos 28.154 do modelo base, que continuam como número de referência. O controlador que gera as leituras desta ordem está em `rtl/ctrl_conv.sv`, verificado contra o rastro ciclo a ciclo em `docs/controlador_conv.md`; o caminho de dados completo (M2.4, passos 1 a 4) está em `docs/caminho_dados.md`, verificado em simulação, com 36.432 ciclos medidos entre o start e o done. A compilação no Quartus do acelerador foi executada em quatro compilações (cinco execuções) em 18/12/2026: a primeira, executada duas vezes às 12:07, parou no erro 10686 antes da elaboração; a segunda elaborou o topo, terminou a análise e síntese com 0 erros e 51 avisos e parou no Fitter no erro de capacidade 170011; a terceira falhou durante a elaboração de `act_buf` (latch em `bank_ctl`, erro 10166) e não chegou ao Fitter; a quarta, das 17:33 às 17:47, concluiu todas as etapas com 0 erros e 55 avisos e código 0, com o `act_buf` em lógica (0 M10K) e a `img_mem` em 80 blocos M10K, o que resolveu a capacidade, mas não atendeu à temporização de 50 MHz (Fmax de 28,88 MHz e folga de -14,627 ns). Nos ensaios de 19/12/2026, o RTL fechou os 50 MHz, com `act_buf` em 16 blocos M10K e folga não negativa nos quatro modelos, e depois os 100 MHz com PLL e uma pipeline mais funda; são números de ensaio (`docs/temporizacao.md`), e a referência a 50 MHz é a compilação com o log em `entrada/`. O registro completo está em `quartus/acelerador/README.md`.
