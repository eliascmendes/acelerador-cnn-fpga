// ============================================================================
// conv_datapath.sv - Caminho de dados das convolucoes (conv1 e conv2) e das
// camadas densas (fc1, fc2 e fc3), com requantizacao, pooling 2 x 2 fundido,
// logits int32 e argmax da classe prevista
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 4)
//
//   Liga os controladores das convolucoes (ctrl_conv) e das densas
//   (ctrl_dense), a memoria de parametros (param_mem), o buffer de ativacoes
//   (act_buf), as 16 MACs (mac_int8), a requantizacao (requant) e o max
//   pooling 2 x 2 fundido. No modo padrao (CONV1_ONLY = 0, DENSE_EN = 1,
//   FC3_EN = 1) encadeia, para cada imagem, conv1, conv2, fc1, fc2 e fc3: le a
//   imagem de 28 x 28 no act_buf, grava o pool1 (6 x 14 x 14), le o pool1 e
//   grava o pool2 (16 x 5 x 5), le o pool2 e grava a fc1 (120), le a fc1 e
//   grava a fc2 (84), le a fc2 e grava os 10 logits da fc3 (int32, sem
//   requantizacao, com o vies somado), todos bit a bit iguais a referencia em
//   C (sw/lenet5_int8.c). A classe prevista (indice do maior logit, primeiro
//   maximo em empate, como o argmax10 da referencia em C) sai em pred_class.
//   Com CONV1_ONLY = 1 encerra no fim da conv1 (tb/tb_conv1.sv); com DENSE_EN
//   = 0 encerra no fim do pool2 (tb/tb_conv2.sv); com FC3_EN = 0 encerra no
//   fim da fc2 (tb/tb_fc12.sv).
//
//   Fluxo de um grupo de 16 saidas (ordem da hipotese 2, grupos alinhados a
//   linha), com 1 leitura por ciclo. O pipeline e o da temporizacao a 100 MHz:
//
//     ciclo n    o controlador pede o peso (addr_w), as 16 ativacoes (rd16) e
//                emite o comando do termo (mac_clr, mac_en, lane_mask) e o
//                contexto do grupo (ch, row, grp, term, layer)
//     ciclo n+1  (s0) o act_buf tem o endereco calculado e registrado;
//                param_mem devolve peso e vies do pedido n
//     ciclo n+2  (s1) o act_buf devolve as ativacoes do pedido n; peso e vies
//                foram registrados uma vez para chegar no mesmo ciclo
//     ciclo n+3  (so) operandos das 16 MACs registrados (a, b, en, clr)
//     ciclo n+4  (s2) a MAC ja acumulou o termo n; no ultimo termo do grupo
//                sobe valid_in das requantizacoes nas pistas habilitadas pelo
//                lane_mask, com o M0 da camada do grupo (conv1 ou conv2)
//     ciclo n+8  (s3) a requantizacao, em quatro etapas registradas (soma com
//                o vies, produto pelo M0 em duas metades, recombinacao com
//                arredondamento e deslocamento/ReLU/saturacao), devolve y
//                (0..127) e o pooling junta os pares de pistas em maximos de
//                coluna (contexto atrasado em 4 ciclos)
//     ciclo n+9  em linha impar do mapa, os bytes da linha do pool saem para o
//                act_buf, um por ciclo, escoados enquanto o grupo seguinte ja
//                acumula
//
//   Max pooling fundido: a linha par do mapa de saida guarda, em pmax, o
//   maior de cada par de colunas; a linha impar combina pmax com o seu par e
//   grava o pool. O mapa de saida da conv1 (6 x 28 x 28) e o da conv2
//   (16 x 10 x 10) nunca sao gravados, como docs/buffers_ativacao.md preve.
//
//   As camadas densas seguem o mesmo esquema de estagios, com 1 ativacao
//   (rd1) e 16 pesos (w_dense, palavra de 128 bits) por ciclo, um grupo de 16
//   neuronios por vez:
//     ciclo n    o controlador denso pede a palavra de pesos (addr_w), a
//                ativacao k (rd1) e, nos 16 primeiros termos do grupo, um
//                vies por ciclo (addr_b); emite o comando das MACs (mac_clr,
//                mac_en, lane_mask) e o contexto (layer, grp, term)
//     ciclo n+2  chegam a ativacao, os pesos e o vies (s1)
//     ciclo n+3  operandos registrados (so), com a ativacao compartilhada e o
//                peso da pista; o vies e guardado no registrador da pista do
//                termo (bias_d)
//     ciclo n+4  no ultimo termo do grupo (399 na fc1, 119 na fc2) sobe
//                valid_in das requantizacoes nas pistas habilitadas, com o M0
//                da camada (M0_FC1 ou M0_FC2)
//     ciclo n+8  a requantizacao devolve y (0..127) e os bytes validos sao
//                guardados (contexto d_s3 atrasado em 4 ciclos) para escoar ao
//                act_buf, um por ciclo, no mapa FC1 ou FC2; as pistas sem
//                neuronio no ultimo grupo (8 de 16 na fc1, 12 de 16 na fc2)
//                nao entram na mascara e nao gravam
//   A fc1 so comeca quando o pool2 esta completo no act_buf (fim do escoamento
//   da conv2); a fc2 comeca no ciclo seguinte ao ultimo pedido da fc1, quando
//   os valores que ela pede do mapa FC1 ja foram gravados (a fc1 grava cada
//   grupo ao fim do seu ultimo termo, inclusive o ultimo grupo com 8
//   neuronios, e a fc2 so chega aos neuronios 112..119 depois de 112 ciclos
//   de leitura, quando os 8 bytes ja estao gravados).
//
//   A fc3 (84 entradas, 10 saidas, 1 grupo x 84 termos = 84 ciclos, sem
//   requantizacao) comeca no ciclo seguinte ao ultimo pedido da fc2 e le o
//   mapa FC2 pela porta rd1 (rd1_map = 4), termo a termo (0..83). As 10 pistas
//   ativas das 16 MACs (10 de 16 na palavra de 128 bits; pistas 10..15 sem neuronio)
//   acumulam o produto escalar e os 10 vieses ficam em bias_d[0..9] desde os
//   primeiros termos do grupo. No ultimo termo (83), quatro ciclos depois do
//   pedido, logit[i] = acc[i] + bias_d[i], em 32 bits com sinal, e registrado
//   em lg_res[0..9] (a soma termina aqui no caminho critico). A classe
//   prevista (argmax com desempate pelo primeiro maximo, igual ao argmax10 de
//   sw/lenet5_int8.c) sai de uma arvore registrada de quatro estagios sobre
//   lg_res, 10 -> 5 -> 3 -> 2 -> 1, um comparador por estagio, em paralelo
//   as 10 gravacoes dos logits; pred_class e registrada no ultimo estagio,
//   antes do done. Nos 10 ciclos seguintes os 10 logits sao gravados no banco
//   de logits do act_buf (lg_en/lg_we, um por ciclo); o done sobe depois da
//   decima escrita. A leitura dos neuronios da fc2 pela
//   fc3 comeca antes de o ultimo grupo da fc2 terminar de escoar, mas cada
//   neuronio k e lido k ciclos depois do primeiro pedido da fc3 (k de 0 a 83),
//   quando ele ja foi gravado (o grupo 0 da fc2 termina de escoar mais de 500
//   ciclos antes do inicio da fc3, e o ultimo grupo, 4 bytes, termina bem antes
//   da leitura dos neuronios 80..83).
//
//   Mapa das pistas: a pista i das 16 MACs calcula a coluna grp*16 + i da
//   linha row. A coluna pc do pool recebe as pistas 2*(pc - grp*8) e
//   2*(pc - grp*8) + 1:
//     conv1: 2 grupos por linha, 28 colunas; grupo 0 grava 8 colunas do
//            pool1 (pistas 0..15) e grupo 1 grava as 6 restantes (pistas
//            0..11 validas, 12..15 desabilitadas pelo lane_mask);
//     conv2: 1 grupo por linha, 10 colunas; 10 pistas validas (0..9) dao
//            5 colunas do pool2, com as pistas 10..15 desabilitadas.
//
//   Escrita no act_buf: os bytes escoados saem sempre em ordem crescente de
//   endereco (pool1 a partir de 784, 1.176 bytes; pool2, 400; fc1, 120; fc2,
//   84, os quatro mapas contiguos ate 2.563), porque os grupos sao produzidos
//   nessa ordem. Por isso o endereco de escrita e um contador (act_waddr_r),
//   sem multiplicacao nem soma no caminho ate a memoria. A imagem passa por um
//   registrador antes da porta de escrita.
//
//   As duas camadas sao encadeadas sem ciclo morto: os 8.400 pedidos da conv1
//   sao seguidos imediatamente pelos 24.000 da conv2 (32.400 pedidos no
//   total). O escoamento do pool1 e o ultimo grupo da conv1 atravessam o
//   caminho em paralelo com os primeiros pedidos da conv2, de modo que, no
//   recorte das convolucoes (CONV1_ONLY = 0 e DENSE_EN = 0), o total entre o
//   start e o done e 8.400 + 24.000 + 8 + 5 = 32.413 ciclos (latencia de 8
//   depois do ultimo pedido: endereco, memoria, operandos, MAC e quatro etapas
//   da requantizacao). No modo padrao (DENSE_EN = 1), a fc1, a fc2 e a fc3 sao
//   emendadas depois do pool2: ha 1 ciclo de transicao entre a ultima escrita
//   do pool2 e a primeira leitura da fc1 (o ciclo em que conv_end arma o
//   controlador denso, com d_busy = 0 e sem leitura), e o total de leitura
//   denso e 3.200 + 720 + 84 = 4.004 ciclos; a fc3 ainda acrescenta a latencia
//   depois do ultimo pedido (4) e os 10 ciclos de gravacao dos logits. Os
//   numeros medidos estao no log de sim/logs/rede_ok.log e em
//   docs/caminho_dados.md.
//
// Interface:
//   start         pulso de 1 ciclo que inicia a sequencia de uma imagem (no
//                 modo padrao, conv1, conv2, fc1, fc2 e fc3); so e aceito com
//                 run = 0 (o pulso com run = 1 e ignorado; busy = run | start)
//   run           registro de execucao: sobe no aceite do start e so cai
//                 depois do done
//   busy          run | start: vale 1 ja no ciclo do pulso start aceito e
//                 fica em 1 ate o ciclo do done, sem lacuna: cobre a leitura
//                 e o que vem depois do ultimo pedido: 8 ciclos (endereco,
//                 memoria, operandos, MAC e quatro etapas da requantizacao) e
//                 escoamento em conv1, conv2 ou fc2; na fc3, 4 ciclos
//                 (endereco, memoria, operandos e MAC) e 10 gravacoes de logit
//   done          pulso de 1 ciclo quando a ultima camada da sequencia esta
//                 completa no act_buf (inclui o escoamento): no modo padrao
//                 (DENSE_EN = 1, FC3_EN = 1), apos a decima escrita dos logits
//                 da fc3; com FC3_EN = 0, apos a ultima escrita da fc2; com
//                 DENSE_EN = 0, o pool2; com CONV1_ONLY = 1, o pool1. Sobe
//                 logo apos a ultima escrita, sem ciclo proprio de pulso
//   conv_done     pulso de 1 ciclo do controlador (fim dos pedidos da ultima
//                 camada), sem esperar o escoamento; serve para separar as
//                 duas parcelas na contagem de ciclos
//   layer         3 bits, camada do trabalho corrente: 0 conv1, 1 conv2,
//                 2 fc1, 3 fc2, 4 fc3 (o testbench separa os ciclos por camada)
//   chk_en/chk_map/chk_off/chk_data  porta de leitura de 1 byte do act_buf,
//                 usada para conferir o pool1 (mapa 1), o pool2 (mapa 2), a
//                 fc1 (mapa 3) e a fc2 (mapa 4); a porta rd1 e compartilhada:
//                 com o caminho ocupado ela e do controlador denso, e ocioso
//                 ela e a porta de conferencia (chk_en so le com run = 0)
//   pred_class    4 bits, classe prevista da ultima inferencia (indice 0..9 do
//                 maior logit, desempate pelo primeiro maximo, como argmax10
//                 de sw/lenet5_int8.c); registrada na arvore de argmax, antes
//                 do done, e valida a partir do done ate o start seguinte
//   lg_chk_en/lg_chk_addr/lg_chk_data  porta de leitura de 1 logit do banco
//                 de logits do act_buf (4 bits de endereco, 0..9; 32 bits com
//                 sinal), usada pelo testbench depois do done, quando a fc3
//                 nao esta gravando
//   pool_writes   numero de bytes gravados nos mapas de ativacao desde o
//                 ultimo start (no modo padrao, 1.176 do pool1 + 400 do pool2
//                 + 120 da fc1 + 84 da fc2 = 1.780; com DENSE_EN = 0, 1.576;
//                 no modo CONV1_ONLY, 1.176; os 10 logits ficam no banco a
//                 parte e nao entram nesta contagem)
//
// Premissas:
//   - 16 MACs em paralelo, output-stationary e INT8 com sinal: a arquitetura
//     nao muda aqui. O relogio do nucleo vem de rtl/clk_core.sv.
//   - CONV1_ONLY = 0, DENSE_EN = 1 e FC3_EN = 1 (padrao): conv1, conv2, fc1,
//     fc2 e fc3 encadeadas, com os 1.000 logits e as 100 classes conferidos
//     bit a bit. CONV1_ONLY = 0 e DENSE_EN = 0 preserva o recorte da conv2
//     verificado no passo 2 (32.413 ciclos, so ate o pool2); CONV1_ONLY = 1
//     preserva o recorte da conv1 verificado no passo 1 (8.414 ciclos);
//     FC3_EN = 0 preserva o recorte do passo 3 (36.346 ciclos, so ate a fc2).
//   - A interface de requant nao mudou desde o passo 2: M0 e entrada de 32
//     bits (m0), escolhido entre os quatro valores (M0_CONV1, M0_CONV2,
//     M0_FC1 e M0_FC2, lidos de mem/quant_params.json, sem numero magico no
//     corpo). O vies das convolucoes e um por canal (bias_r); o das densas e
//     um por neuronio, carregado em 16 registradores (bias_d) nos 16
//     primeiros termos de cada grupo, pela unica porta de vies de param_mem.
//     A fc3 nao passa pela requantizacao: soma o vies em 32 bits e grava os
//     logits no banco de logits do act_buf.
//   - pmax, prow, d_res, bias_d, lg_res e os registradores de linha do pool
//     sao registradores, e nao blocos M10K; os logits ficam no banco do
//     act_buf. A inferencia de M10K e assunto da sintese (M2.5); aqui a
//     simulacao prova o comportamento.
//   - Injecao de falha (somente para demonstrar o testbench):
//       CONV1_ONLY = 1, -DINJECT_BUG desloca a janela do pooling da conv1 em
//       1 pista (2j+1, 2j+2), o mesmo erro do passo 1;
//       CONV1_ONLY = 0 e DENSE_EN = 0, -DINJECT_BUG faz a conv2 requantizar
//       com o M0 da conv1 (s2_layer = 1 usa M0_CONV1): o pool1 continua certo
//       e o pool2 diverge, falha especifica do tb_conv2;
//       CONV1_ONLY = 0, DENSE_EN = 1 e FC3_EN = 0, -DINJECT_BUG troca o M0
//       das densas: a fc1 usa M0_FC2 e a fc2 usa M0_FC1. As convolucoes e o
//       pool2 ficam corretos e as camadas densas divergem, falha especifica
//       do tb_fc12;
//       CONV1_ONLY = 0, DENSE_EN = 1 e FC3_EN = 1, -DINJECT_BUG estende com
//       zero os 16 bits baixos do vies da fc3 ao somar o logit (extensao de
//       zero em vez de sinal): os vieses negativos viram valores positivos
//       grandes, os logits divergem e a classe pode mudar; falha especifica
//       do tb_rede.
// ============================================================================
`timescale 1ns/1ps

module conv_datapath #(
    parameter int N_LANES  = 16,
    parameter int KERNEL   = 5,
    parameter int C1       = 6,
    parameter int H1       = 28,
    parameter int W1       = 28,
    parameter int P1_W     = 14,
    parameter int C2       = 16,
    parameter int H2       = 10,
    parameter int W2       = 10,
    parameter int P2_W     = 5,
    parameter int M0_CONV1 = 1640912633,
    parameter int M0_CONV2 = 1323818692,
    parameter int M0_FC1   = 2045994442,
    parameter int M0_FC2   = 1810515054,
    parameter int FC3_IN   = 84,
    parameter int FC3_OUT  = 10,
    parameter int SHIFT    = 40,
    parameter bit CONV1_ONLY = 1'b0,
    parameter bit DENSE_EN   = 1'b1,
    parameter bit FC3_EN     = 1'b1
) (
    input  logic                  clk,
    input  logic                  rst_n,
    input  logic                  start,
    output logic                  busy,
    output logic                  done,
    output logic                  conv_done,
    output logic [2:0]            layer,

    input  logic                  img_we,
    input  logic [10:0]           img_addr,
    input  logic [7:0]            img_data,

    input  logic                  chk_en,
    input  logic [2:0]            chk_map,
    input  logic [10:0]           chk_off,
    output logic signed [7:0]     chk_data,
    output logic [31:0]           pool_writes,
    output logic [3:0]            pred_class,

    input  logic                  lg_chk_en,
    input  logic [3:0]            lg_chk_addr,
    output logic signed [31:0]    lg_chk_data
);

    // ---------------- geometria ----------------
    localparam int K_TERM   = KERNEL * KERNEL;        // 25 termos por canal
    localparam int P1_BASE  = 784;                    // base do pool1 no act_buf
    localparam int FC1_IN   = 400;                    // 16 x 5 x 5
    localparam int FC1_OUT  = 120;
    localparam int FC2_IN   = 120;
    localparam int FC2_OUT  = 84;
    localparam int G_D1     = (FC1_OUT + N_LANES - 1) / N_LANES;  // 8 grupos
    localparam int G_D2     = (FC2_OUT + N_LANES - 1) / N_LANES;  // 6 grupos
    localparam int G_D3     = (FC3_OUT + N_LANES - 1) / N_LANES;  // 1 grupo
    localparam int N_PAIRS  = N_LANES / 2;            // 8 pares por grupo
    localparam int G1       = (W1 + N_LANES - 1) / N_LANES;  // 2 grupos/linha
    localparam int G2       = (W2 + N_LANES - 1) / N_LANES;  // 1 grupo/linha

    localparam logic signed [31:0] M0_C1 = M0_CONV1;
    localparam logic signed [31:0] M0_C2 = M0_CONV2;
    localparam logic signed [31:0] M0_F1 = M0_FC1;
    localparam logic signed [31:0] M0_F2 = M0_FC2;
    localparam bit DENSE_ACT = DENSE_EN && !CONV1_ONLY;

    // ---------------- controlador das convolucoes ----------------
    // run cobre o caminho de dados inteiro: e armado no aceite do start e so
    // cai no ciclo do done. O busy do controlador sozinho nao serve, porque
    // ele volta a 0 quando o ultimo pedido sai, antes de o ultimo grupo
    // atravessar as memorias, a MAC e as quatro etapas da requantizacao e antes
    // de os ultimos bytes do pool serem gravados.
    logic          run;
    logic          idle;
    logic          start_ok;   // pedido aceito: start com o caminho de dados ocioso

    logic          c_busy, c_done;
    logic  [2:0]   c_layer;
    logic  [11:0]  c_addr_w;
    logic          c_re_w, c_rd16_en;
    logic  [2:0]   c_rd16_map;
    logic  [6:0]   c_rd16_row, c_rd16_col;
    logic  [15:0]  c_lane_mask;
    logic          c_mac_clr, c_mac_en;
    logic [4:0]   c_ch, c_row;
    logic          c_grp;
    logic [7:0]   c_term;

    // ---------------- controlador das camadas densas ----------------
    logic          conv_end;            // fim da sequencia de convolucoes (com escoamento)
    logic          d_start;
    logic          d_busy, d_done;
    logic  [2:0]   d_layer;
    logic  [11:0]  d_addr_w;
    logic          d_re_w;
    logic  [7:0]   d_addr_b;
    logic          d_re_b;
    logic          d_rd1_en;
    logic  [2:0]   d_rd1_map;
    logic  [10:0]  d_rd1_off;
    logic  [15:0]  d_lane_mask;
    logic  [3:0]   d_grp;
    logic  [8:0]   d_term;
    logic          d_mac_clr, d_mac_en;

    assign start_ok = start & ~run;
    assign d_start  = conv_end & DENSE_ACT;

    ctrl_conv #(
        .N_LANES   (N_LANES),
        .KERNEL    (KERNEL),
        .C1        (C1),
        .H1        (H1),
        .W1        (W1),
        .C2        (C2),
        .H2        (H2),
        .W2        (W2),
        .CONV1_ONLY(CONV1_ONLY)
    ) u_ctrl (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (start_ok),
        .busy     (c_busy),
        .done     (c_done),
        .ch       (c_ch),
        .row      (c_row),
        .grp      (c_grp),
        .term     (c_term),
        .layer    (c_layer),
        .addr_w   (c_addr_w),
        .re_w     (c_re_w),
        .rd16_en  (c_rd16_en),
        .rd16_map (c_rd16_map),
        .rd16_row (c_rd16_row),
        .rd16_col (c_rd16_col),
        .lane_mask(c_lane_mask),
        .mac_clr  (c_mac_clr),
        .mac_en   (c_mac_en)
    );

    ctrl_dense #(
        .N_LANES (N_LANES),
        .FC1_IN  (FC1_IN),
        .FC1_OUT (FC1_OUT),
        .FC2_IN  (FC2_IN),
        .FC2_OUT (FC2_OUT),
        .FC3_IN  (FC3_IN),
        .FC3_OUT (FC3_OUT),
        .FC3_EN  (FC3_EN)
    ) u_dense (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (d_start),
        .busy     (d_busy),
        .done     (d_done),
        .layer    (d_layer),
        .addr_w   (d_addr_w),
        .re_w     (d_re_w),
        .addr_b   (d_addr_b),
        .re_b     (d_re_b),
        .rd1_en   (d_rd1_en),
        .rd1_map  (d_rd1_map),
        .rd1_off  (d_rd1_off),
        .lane_mask(d_lane_mask),
        .grp      (d_grp),
        .term     (d_term),
        .mac_clr  (d_mac_clr),
        .mac_en   (d_mac_en)
    );

    assign conv_done = c_done;

    // ---------------- memoria de parametros ----------------
    logic signed [7:0]   pm_w_conv;
    logic signed [127:0] pm_w_dense;
    logic signed [31:0]  pm_bias;

    // Durante a leitura densa os enderecos e habilitacoes vem do controlador
    // denso; nas convolucoes, do controlador das convolucoes. As duas fases
    // nao se sobrepoem (a fc1 so comeca depois do escoamento do pool2).
    logic [2:0]  pm_layer_i;
    logic [11:0] pm_addr_w_i;
    logic [7:0]  pm_addr_b_i;
    logic        pm_re_w_i, pm_re_b_i;

    assign pm_layer_i  = d_busy ? d_layer  : c_layer;
    assign pm_addr_w_i = d_busy ? d_addr_w : c_addr_w;
    assign pm_addr_b_i = d_busy ? d_addr_b : {3'b000, c_ch};
    assign pm_re_w_i   = d_busy ? d_re_w   : c_re_w;
    assign pm_re_b_i   = d_busy ? d_re_b   : c_busy;

    param_mem u_param (
        .clk     (clk),
        .rst_n   (rst_n),
        .layer   (pm_layer_i),
        .addr_w  (pm_addr_w_i),
        .addr_b  (pm_addr_b_i),
        .re_w    (pm_re_w_i),
        .re_b    (pm_re_b_i),
        .w_conv  (pm_w_conv),
        .w_dense (pm_w_dense),
        .bias    (pm_bias)
    );

    // ---------------- buffers de ativacao ----------------
    logic signed [127:0] ab_rd16;
    logic signed [7:0]   ab_rd1;
    logic                ab_wr_en;
    logic [11:0]         ab_wr_addr;
    logic [7:0]          ab_wr_data;

    // Banco de logits do act_buf: a fc3 grava os 10 logits, um por ciclo
    // (lg_wr_we = 1), e o testbench le pela porta lg_chk_* depois do done. As
    // duas fases nao se sobrepoem: o teste so le com o caminho ocioso.
    logic                lg_wr_we;
    logic [3:0]          lg_wr_idx;
    logic signed [31:0]  lg_wr_data;
    logic                lg_en_i, lg_we_i;
    logic [3:0]          lg_addr_i;
    logic signed [31:0]  lg_wdata_i;

    assign lg_en_i    = lg_wr_we ? 1'b1      : lg_chk_en;
    assign lg_we_i    = lg_wr_we;
    assign lg_addr_i  = lg_wr_we ? lg_wr_idx : lg_chk_addr;
    assign lg_wdata_i = lg_wr_data;

    // A porta rd1 e compartilhada: durante a leitura densa (d_busy) ela e do
    // controlador denso; com o caminho ocioso ela e a porta de conferencia do
    // testbench (chk_en so e aceito com run = 0).
    logic        rd1_en_i;
    logic [2:0]  rd1_map_i;
    logic [10:0] rd1_off_i;

    assign rd1_en_i  = d_busy ? d_rd1_en  : (chk_en & ~run);
    assign rd1_map_i = d_busy ? d_rd1_map : chk_map;
    assign rd1_off_i = d_busy ? d_rd1_off : chk_off;

    act_buf u_act (
        .clk      (clk),
        .rst_n    (rst_n),
        .wr_en    (ab_wr_en),
        .wr_addr  (ab_wr_addr),
        .wr_data  (ab_wr_data),
        .rd1_en   (rd1_en_i),
        .rd1_map  (rd1_map_i),
        .rd1_off  (rd1_off_i),
        .rd1_data (ab_rd1),
        .rd16_en  (c_rd16_en),
        .rd16_map (c_rd16_map),
        .rd16_row (c_rd16_row),
        .rd16_col (c_rd16_col),
        .rd16_data(ab_rd16),
        .lg_en    (lg_en_i),
        .lg_we    (lg_we_i),
        .lg_addr  (lg_addr_i),
        .lg_wdata (lg_wdata_i),
        .lg_data  (lg_chk_data)
    );
    assign chk_data = ab_rd1;

    // ---------------- estagio s0: endereco (n+1) --------------------------
    // Comando do termo atrasado enquanto o act_buf registra o endereco.
    logic        s0_v, s0_clr, s0_en;
    logic [15:0] s0_mask;
    logic [4:0]  s0_ch, s0_row;
    logic        s0_grp;
    logic [7:0]  s0_term;
    logic        s0_layer;                          // 0 conv1, 1 conv2

    // ---------------- estagio s1: dados das memorias (n+2) ----------------
    logic        s1_v, s1_clr, s1_en;
    logic [15:0] s1_mask;
    logic [4:0]  s1_ch, s1_row;
    logic        s1_grp;
    logic [7:0]  s1_term;
    logic        s1_layer;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s0_v     <= 1'b0;
            s0_clr   <= 1'b0;
            s0_en    <= 1'b0;
            s0_mask  <= '0;
            s0_ch    <= '0;
            s0_row   <= '0;
            s0_grp   <= 1'b0;
            s0_term  <= '0;
            s0_layer <= 1'b0;
            s1_v     <= 1'b0;
            s1_clr   <= 1'b0;
            s1_en    <= 1'b0;
            s1_mask  <= '0;
            s1_ch    <= '0;
            s1_row   <= '0;
            s1_grp   <= 1'b0;
            s1_term  <= '0;
            s1_layer <= 1'b0;
        end else begin
            s0_v     <= c_re_w;
            s0_clr   <= c_mac_clr;
            s0_en    <= c_mac_en;
            s0_mask  <= c_lane_mask;
            s0_ch    <= c_ch;
            s0_row   <= c_row;
            s0_grp   <= c_grp;
            s0_term  <= c_term;
            s0_layer <= c_layer[0];
            s1_v     <= s0_v;
            s1_clr   <= s0_clr;
            s1_en    <= s0_en;
            s1_mask  <= s0_mask;
            s1_ch    <= s0_ch;
            s1_row   <= s0_row;
            s1_grp   <= s0_grp;
            s1_term  <= s0_term;
            s1_layer <= s0_layer;
        end
    end

    // ---------------- estagios s0 e s1 das camadas densas ----------------
    logic        d_s0_v, d_s0_clr, d_s0_en;
    logic [15:0] d_s0_mask;
    logic [3:0]  d_s0_grp;
    logic [8:0]  d_s0_term;
    logic [2:0]  d_s0_layer;                        // 2 fc1, 3 fc2, 4 fc3
    logic        d_s1_v, d_s1_clr, d_s1_en;
    logic [15:0] d_s1_mask;
    logic [3:0]  d_s1_grp;
    logic [8:0]  d_s1_term;
    logic [2:0]  d_s1_layer;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            d_s0_v     <= 1'b0;
            d_s0_clr   <= 1'b0;
            d_s0_en    <= 1'b0;
            d_s0_mask  <= '0;
            d_s0_grp   <= 4'd0;
            d_s0_term  <= 9'd0;
            d_s0_layer <= 3'd0;
            d_s1_v     <= 1'b0;
            d_s1_clr   <= 1'b0;
            d_s1_en    <= 1'b0;
            d_s1_mask  <= '0;
            d_s1_grp   <= 4'd0;
            d_s1_term  <= 9'd0;
            d_s1_layer <= 3'd0;
        end else begin
            d_s0_v     <= d_re_w;
            d_s0_clr   <= d_mac_clr;
            d_s0_en    <= d_mac_en;
            d_s0_mask  <= d_lane_mask;
            d_s0_grp   <= d_grp;
            d_s0_term  <= d_term;
            d_s0_layer <= d_layer;
            d_s1_v     <= d_s0_v;
            d_s1_clr   <= d_s0_clr;
            d_s1_en    <= d_s0_en;
            d_s1_mask  <= d_s0_mask;
            d_s1_grp   <= d_s0_grp;
            d_s1_term  <= d_s0_term;
            d_s1_layer <= d_s0_layer;
        end
    end

    // param_mem tem latencia 1 (dado valido em s0); um registrador alinha os
    // pesos com as ativacoes do act_buf, que chegam em s1.
    logic signed [7:0]   w_conv_q;
    logic signed [127:0] w_dense_q;
    logic signed [31:0]  bias_q1, bias_q2;           // vies em s1 e em so

    always_ff @(posedge clk) begin
        w_conv_q  <= pm_w_conv;
        w_dense_q <= pm_w_dense;
        bias_q1   <= pm_bias;
        bias_q2   <= bias_q1;
    end

    // Vies por neuronio do grupo denso: a unica porta de vies de param_mem
    // entrega um vies por ciclo; nos 16 primeiros termos do grupo os 16 vieses
    // sao guardados aqui e ficam prontos muito antes do ultimo termo (399 na
    // fc1, 119 na fc2), quando a requantizacao os usa. A gravacao e no estagio
    // so (n+3): a requantizacao do grupo anterior amostra os vieses quatro
    // ciclos depois do seu ultimo pedido, na mesma borda em que o primeiro vies
    // do grupo seguinte e gravado. Gravar um estagio antes trocaria o vies da
    // pista 0 antes da amostragem.
    logic signed [31:0] bias_d [0:N_LANES-1];
    logic               bias_we;            // termo 0..15 de um grupo denso em so
    logic [3:0]         bias_lane;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bias_we   <= 1'b0;
            bias_lane <= 4'd0;
        end else begin
            bias_we   <= d_s1_v && (d_s1_term < 9'd16);
            bias_lane <= d_s1_term[3:0];
        end
    end

    always_ff @(posedge clk) begin
        if (bias_we)
            bias_d[bias_lane] <= bias_q2;
    end

    // ---------------- estagio so: operandos registrados (n+3) e 16 MACs ----
    // Nas convolucoes cada pista recebe uma ativacao da porta de 16 e o peso
    // compartilhado; nas densas, a mesma ativacao da porta rd1 e o peso da
    // pista na palavra de 128 bits. As duas fases nao se sobrepoem. O registro
    // entre o act_buf e a MAC corta o caminho memoria -> multiplicacao ->
    // acumulador.
    logic signed [31:0] acc [0:N_LANES-1];

    genvar gi;
    generate
        for (gi = 0; gi < N_LANES; gi = gi + 1) begin : macs
            logic signed [7:0] mac_a, mac_b;
            logic              mac_en, mac_clr;

            always_ff @(posedge clk) begin
                mac_a <= d_s1_v ? ab_rd1 : $signed(ab_rd16[8*gi +: 8]);
                mac_b <= d_s1_v ? $signed(w_dense_q[8*gi +: 8]) : w_conv_q;
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    mac_en  <= 1'b0;
                    mac_clr <= 1'b0;
                end else begin
                    mac_en  <= d_s1_v ? (d_s1_en & d_s1_mask[gi])
                                      : (s1_en & s1_mask[gi]);
                    mac_clr <= d_s1_v ? d_s1_clr : s1_clr;
                end
            end

            mac_int8 #(.ACC_W(32)) u_mac (
                .clk  (clk),
                .rst_n(rst_n),
                .en   (mac_en),
                .clr  (mac_clr),
                .a    (mac_a),
                .b    (mac_b),
                .acc  (acc[gi])
            );
        end
    endgenerate

    // ---------------- contexto do grupo em so e em s2 ----------------------
    // O ultimo termo do produto escalar depende da camada: a conv1 tem 25
    // termos por saida (5 x 5 x 1) e a conv2 tem 150 (5 x 5 x 6). A comparacao
    // com o ultimo termo e feita em s1 e viaja registrada.
    localparam int K1_TERMS = K_TERM;            // 25 termos por saida na conv1
    localparam int K2_TERMS = C1 * K_TERM;       // 150 termos por saida na conv2

    logic [7:0]         s1_last;
    logic               so_end, s2_end;
    logic [15:0]        so_mask, s2_mask;
    logic [4:0]         so_ch, so_row, s2_ch, s2_row;
    logic               so_grp, s2_grp;
    logic               so_layer, s2_layer;
    logic signed [31:0] bias_r;

    assign s1_last = s1_layer ? 8'(K2_TERMS - 1) : 8'(K1_TERMS - 1);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            so_end   <= 1'b0;
            so_mask  <= '0;
            so_ch    <= '0;
            so_row   <= '0;
            so_grp   <= 1'b0;
            so_layer <= 1'b0;
            s2_end   <= 1'b0;
            s2_mask  <= '0;
            s2_ch    <= '0;
            s2_row   <= '0;
            s2_grp   <= 1'b0;
            s2_layer <= 1'b0;
            bias_r   <= 32'sd0;
        end else begin
            so_end   <= s1_v & (s1_term == s1_last);
            so_mask  <= s1_mask;
            so_ch    <= s1_ch;
            so_row   <= s1_row;
            so_grp   <= s1_grp;
            so_layer <= s1_layer;
            s2_end   <= so_end;
            s2_mask  <= so_mask;
            s2_ch    <= so_ch;
            s2_row   <= so_row;
            s2_grp   <= so_grp;
            s2_layer <= so_layer;
            bias_r   <= bias_q2;
        end
    end

    // ---------------- contexto das densas em so e em s2 --------------------
    logic        d_so_end, d_s2_end;
    logic [15:0] d_so_mask, d_s2_mask;
    logic [3:0]  d_so_grp, d_s2_grp;
    logic [2:0]  d_so_layer, d_s2_layer;
    logic        d_s1_last;

    // Selecao da requantizacao densa, registrada junto com s2 para que o
    // decodificador da camada nao fique no caminho das 16 vias.
    logic        rq_sel_r;           // ultimo termo de um grupo de fc1 ou fc2
    logic        rq_fc2_r;           // o grupo e da fc2

    assign d_s1_last = (d_s1_layer == 3'd4) ? (d_s1_term == 9'(FC3_IN - 1)) :
                       (d_s1_layer == 3'd3) ? (d_s1_term == 9'(FC2_IN - 1)) :
                                              (d_s1_term == 9'(FC1_IN - 1));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            d_so_end   <= 1'b0;
            d_so_mask  <= '0;
            d_so_grp   <= 4'd0;
            d_so_layer <= 3'd0;
            d_s2_end   <= 1'b0;
            d_s2_mask  <= '0;
            d_s2_grp   <= 4'd0;
            d_s2_layer <= 3'd0;
            rq_sel_r   <= 1'b0;
            rq_fc2_r   <= 1'b0;
        end else begin
            d_so_end   <= d_s1_v & d_s1_last;
            d_so_mask  <= d_s1_mask;
            d_so_grp   <= d_s1_grp;
            d_so_layer <= d_s1_layer;
            d_s2_end   <= d_so_end;
            d_s2_mask  <= d_so_mask;
            d_s2_grp   <= d_so_grp;
            d_s2_layer <= d_so_layer;
            rq_sel_r   <= d_so_end && (d_so_layer != 3'd4);
            rq_fc2_r   <= (d_so_layer == 3'd3);
        end
    end

    // ---------------- fc3: logits int32 e argmax (sem requantizacao) ------
    // No ultimo termo do grupo da fc3 (term = 83), quatro ciclos depois do
    // pedido, acc[0..9] tem o produto escalar completo e bias_d[0..9] tem os
    // vieses da camada. logit[i] = acc[i] + bias_d[i] em 32 bits com sinal,
    // registrado em lg_res[0..9]. A soma termina no registrador lg_res, que
    // corta o caminho critico da compilacao de 18/12/2026 (soma do logit mais
    // argmax em serie num so ciclo).
    //
    // O argmax usa comparacao com sinal e estrito (>), de modo que em empate
    // fica o primeiro indice, como o argmax10 de sw/lenet5_int8.c. A arvore e
    // registrada em quatro estagios sobre lg_res, um comparador por estagio:
    //   10 -> 5  pares (0,1), (2,3), (4,5), (6,7), (8,9)
    //   5 -> 3   (0,1), (2,3) e passa o 4
    //   3 -> 2   (0,1) e passa o 2
    //   2 -> 1   (0,1), resultado registrado em pred_class
    // Cada no escolhe o maior e, em empate, o de menor indice (o par da
    // esquerda). A arvore roda em paralelo as 10 gravacoes dos logits e
    // termina antes do done, sem acrescentar ciclos a contagem.
    logic signed [31:0] fc3_logit [0:FC3_OUT-1];
    logic signed [31:0] lg_res [0:FC3_OUT-1];
    logic [4:0]         lg_wr_left;
    logic               fc3_end_seen;

    integer kf;
    always_comb begin : fc3_logits
        for (kf = 0; kf < FC3_OUT; kf = kf + 1) begin
`ifdef INJECT_BUG
            if (FC3_EN)
                // FALHA PROPOSITAL (fc3): extensao de zero dos 16 bits
                // baixos do vies em vez de extensao de sinal para 32 bits.
                // O vies negativo vira um positivo grande e o logit diverge.
                fc3_logit[kf] = acc[kf] + $signed({16'd0, bias_d[kf][15:0]});
            else
                fc3_logit[kf] = acc[kf] + bias_d[kf];
`else
            fc3_logit[kf] = acc[kf] + bias_d[kf];
`endif
        end
    end

    // Validade da arvore de argmax: pulso unico no fim da fc3, deslocado
    // pelos quatro estagios.
    logic arg_v1, arg_v2, arg_v3, arg_v4;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            arg_v1 <= 1'b0;
            arg_v2 <= 1'b0;
            arg_v3 <= 1'b0;
            arg_v4 <= 1'b0;
        end else begin
            arg_v1 <= d_s2_end && (d_s2_layer == 3'd4);
            arg_v2 <= arg_v1;
            arg_v3 <= arg_v2;
            arg_v4 <= arg_v3;
        end
    end

    // 10 -> 5
    localparam int ARG_P5 = FC3_OUT / 2;            // 5 pares
    logic signed [31:0] p5_val_c [0:ARG_P5-1];
    logic [3:0]         p5_idx_c [0:ARG_P5-1];
    integer k5c;
    always_comb begin : argmax_p5
        for (k5c = 0; k5c < ARG_P5; k5c = k5c + 1) begin
            if (lg_res[2*k5c+1] > lg_res[2*k5c]) begin
                p5_val_c[k5c] = lg_res[2*k5c+1];
                p5_idx_c[k5c] = 4'(2*k5c+1);
            end else begin
                p5_val_c[k5c] = lg_res[2*k5c];
                p5_idx_c[k5c] = 4'(2*k5c);
            end
        end
    end

    logic signed [31:0] p5_val [0:ARG_P5-1];
    logic [3:0]         p5_idx [0:ARG_P5-1];
    integer k5r;
    always_ff @(posedge clk) begin
        if (arg_v1) begin
            for (k5r = 0; k5r < ARG_P5; k5r = k5r + 1) begin
                p5_val[k5r] <= p5_val_c[k5r];
                p5_idx[k5r] <= p5_idx_c[k5r];
            end
        end
    end

    // 5 -> 3
    logic signed [31:0] p3_val_c [0:2];
    logic [3:0]         p3_idx_c [0:2];
    always_comb begin : argmax_p3
        if (p5_val[1] > p5_val[0]) begin
            p3_val_c[0] = p5_val[1];
            p3_idx_c[0] = p5_idx[1];
        end else begin
            p3_val_c[0] = p5_val[0];
            p3_idx_c[0] = p5_idx[0];
        end
        if (p5_val[3] > p5_val[2]) begin
            p3_val_c[1] = p5_val[3];
            p3_idx_c[1] = p5_idx[3];
        end else begin
            p3_val_c[1] = p5_val[2];
            p3_idx_c[1] = p5_idx[2];
        end
        p3_val_c[2] = p5_val[4];
        p3_idx_c[2] = p5_idx[4];
    end

    logic signed [31:0] p3_val [0:2];
    logic [3:0]         p3_idx [0:2];
    always_ff @(posedge clk) begin
        if (arg_v2) begin
            p3_val[0] <= p3_val_c[0];
            p3_idx[0] <= p3_idx_c[0];
            p3_val[1] <= p3_val_c[1];
            p3_idx[1] <= p3_idx_c[1];
            p3_val[2] <= p3_val_c[2];
            p3_idx[2] <= p3_idx_c[2];
        end
    end

    // 3 -> 2
    logic signed [31:0] p2_val_c [0:1];
    logic [3:0]         p2_idx_c [0:1];
    always_comb begin : argmax_p2
        if (p3_val[1] > p3_val[0]) begin
            p2_val_c[0] = p3_val[1];
            p2_idx_c[0] = p3_idx[1];
        end else begin
            p2_val_c[0] = p3_val[0];
            p2_idx_c[0] = p3_idx[0];
        end
        p2_val_c[1] = p3_val[2];
        p2_idx_c[1] = p3_idx[2];
    end

    logic signed [31:0] p2_val [0:1];
    logic [3:0]         p2_idx [0:1];
    always_ff @(posedge clk) begin
        if (arg_v3) begin
            p2_val[0] <= p2_val_c[0];
            p2_idx[0] <= p2_idx_c[0];
            p2_val[1] <= p2_val_c[1];
            p2_idx[1] <= p2_idx_c[1];
        end
    end

    // 2 -> 1: classe prevista
    logic [3:0] win_idx_c;
    always_comb begin : argmax_p1
        if (p2_val[1] > p2_val[0])
            win_idx_c = p2_idx[1];
        else
            win_idx_c = p2_idx[0];
    end

    assign lg_wr_we   = (lg_wr_left != 5'd0);
    assign lg_wr_data = lg_res[lg_wr_idx];

    integer kl;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (kl = 0; kl < FC3_OUT; kl = kl + 1)
                lg_res[kl] <= 32'sd0;
            lg_wr_idx  <= 4'd0;
            lg_wr_left <= 5'd0;
        end else if (start_ok) begin
            lg_wr_idx  <= 4'd0;
            lg_wr_left <= 5'd0;
        end else if (d_s2_end && (d_s2_layer == 3'd4)) begin
            for (kl = 0; kl < FC3_OUT; kl = kl + 1)
                lg_res[kl] <= fc3_logit[kl];
            lg_wr_idx  <= 4'd0;
            lg_wr_left <= 5'(FC3_OUT);
        end else if (lg_wr_left != 5'd0) begin
            if (lg_wr_idx == 4'(FC3_OUT-1)) begin
                lg_wr_left <= 5'd0;
            end else begin
                lg_wr_idx  <= lg_wr_idx + 4'd1;
                lg_wr_left <= lg_wr_left - 5'd1;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            pred_class <= 4'd0;
        else if (arg_v4)
            pred_class <= win_idx_c;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            fc3_end_seen <= 1'b0;
        else if (start_ok || (fc3_end_seen && !lg_wr_we))
            fc3_end_seen <= 1'b0;
        else if (lg_wr_we && (lg_wr_idx == 4'(FC3_OUT-1)))
            fc3_end_seen <= 1'b1;
    end

    // ---------------- requantizacao, 16 vias ----------------
    logic signed [7:0] rq_y [0:N_LANES-1];
    logic [15:0]       rq_v;
    logic signed [31:0] rq_m0;
    logic signed [31:0] rq_m0_d;
    logic signed [31:0] rq_m0_i;

`ifdef INJECT_BUG
    // FALHA PROPOSITAL no modo encadeado (CONV1_ONLY = 0 e DENSE_EN = 0): a
    // conv2 usa o M0 da conv1. O pool1 continua correto e o pool2 diverge;
    // falha so da conv2, detectada por tb_conv2. Com DENSE_EN = 1 a falha
    // injetada e nas densas (abaixo), e as convolucoes ficam corretas.
    assign rq_m0 = (DENSE_ACT) ? (s2_layer ? M0_C2 : M0_C1)
                 : ((s2_layer && !CONV1_ONLY) ? M0_C1
                    : (s2_layer ? M0_C2 : M0_C1));
    // No recorte do passo 3 (FC3_EN = 0) a fc1 usa M0_FC2 e a fc2 usa M0_FC1
    // (falha especifica do tb_fc12). Com FC3_EN = 1 os M0 das densas ficam
    // corretos e a falha injetada e a da fc3, na soma do vies do logit.
    assign rq_m0_d = (FC3_EN) ? (rq_fc2_r ? M0_F2 : M0_F1)
                              : (rq_fc2_r ? M0_F1 : M0_F2);
`else
    assign rq_m0 = s2_layer ? M0_C2 : M0_C1;
    assign rq_m0_d = rq_fc2_r ? M0_F2 : M0_F1;
`endif

    // A fc3 nao passa pela requantizacao: rq_sel_r fica em 0 no ultimo termo
    // dela e a valid_in das 16 vias so sobe nos caminhos das convolucoes e das
    // camadas requantizadas (layer 2 e 3).
    assign rq_m0_i = rq_sel_r ? rq_m0_d : rq_m0;

    generate
        for (gi = 0; gi < N_LANES; gi = gi + 1) begin : requants
            logic signed [31:0] rq_bias_l;
            assign rq_bias_l = rq_sel_r ? bias_d[gi] : bias_r;
            requant #(
                .ACC_W(32),
                .SHIFT(SHIFT)
            ) u_rq (
                .clk      (clk),
                .rst_n    (rst_n),
                .valid_in (rq_sel_r ? d_s2_mask[gi] : (s2_end & s2_mask[gi])),
                .acc      (acc[gi]),
                .bias     (rq_bias_l),
                .m0       (rq_m0_i),
                .y        (rq_y[gi]),
                .valid_out(rq_v[gi])
            );
        end
    endgenerate

    // ---------------- estagio 3: contexto do pooling ----------------
    // A requantizacao tem quatro etapas registradas (latencia 4), entao o
    // contexto que acompanha a saida y e o contexto do estagio 2 atrasado em
    // quatro ciclos: s2 -> s3a -> s3b -> s3c -> s3. s3_* dirige o pooling e o
    // escoamento no mesmo ciclo em que rq_y e valido.
    logic        s3a_end, s3b_end, s3c_end;
    logic [15:0] s3a_mask, s3b_mask, s3c_mask;
    logic [4:0]  s3a_ch, s3a_row, s3b_ch, s3b_row, s3c_ch, s3c_row;
    logic        s3a_grp, s3a_layer, s3b_grp, s3b_layer, s3c_grp, s3c_layer;
    logic        s3_end;
    logic [15:0] s3_mask;
    logic [4:0]  s3_ch, s3_row;
    logic        s3_grp;
    logic        s3_layer;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3a_end   <= 1'b0;
            s3a_mask  <= '0;
            s3a_ch    <= '0;
            s3a_row   <= '0;
            s3a_grp   <= 1'b0;
            s3a_layer <= 1'b0;
            s3b_end   <= 1'b0;
            s3b_mask  <= '0;
            s3b_ch    <= '0;
            s3b_row   <= '0;
            s3b_grp   <= 1'b0;
            s3b_layer <= 1'b0;
            s3c_end   <= 1'b0;
            s3c_mask  <= '0;
            s3c_ch    <= '0;
            s3c_row   <= '0;
            s3c_grp   <= 1'b0;
            s3c_layer <= 1'b0;
            s3_end    <= 1'b0;
            s3_mask   <= '0;
            s3_ch     <= '0;
            s3_row    <= '0;
            s3_grp    <= 1'b0;
            s3_layer  <= 1'b0;
        end else begin
            s3a_end   <= s2_end;
            s3a_mask  <= s2_mask;
            s3a_ch    <= s2_ch;
            s3a_row   <= s2_row;
            s3a_grp   <= s2_grp;
            s3a_layer <= s2_layer;
            s3b_end   <= s3a_end;
            s3b_mask  <= s3a_mask;
            s3b_ch    <= s3a_ch;
            s3b_row   <= s3a_row;
            s3b_grp   <= s3a_grp;
            s3b_layer <= s3a_layer;
            s3c_end   <= s3b_end;
            s3c_mask  <= s3b_mask;
            s3c_ch    <= s3b_ch;
            s3c_row   <= s3b_row;
            s3c_grp   <= s3b_grp;
            s3c_layer <= s3b_layer;
            s3_end    <= s3c_end;
            s3_mask   <= s3c_mask;
            s3_ch     <= s3c_ch;
            s3_row    <= s3c_row;
            s3_grp    <= s3c_grp;
            s3_layer  <= s3c_layer;
        end
    end

    // ---------------- estagio 3 das camadas densas ----------------------
    logic        d_s3a_end, d_s3b_end, d_s3c_end;
    logic [15:0] d_s3a_mask, d_s3b_mask, d_s3c_mask;
    logic [3:0]  d_s3a_grp, d_s3b_grp, d_s3c_grp;
    logic [2:0]  d_s3a_layer, d_s3b_layer, d_s3c_layer;
    logic        d_s3_end;
    logic [15:0] d_s3_mask;
    logic [3:0]  d_s3_grp;
    logic [2:0]  d_s3_layer;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            d_s3a_end   <= 1'b0;
            d_s3a_mask  <= '0;
            d_s3a_grp   <= 4'd0;
            d_s3a_layer <= 3'd0;
            d_s3b_end   <= 1'b0;
            d_s3b_mask  <= '0;
            d_s3b_grp   <= 4'd0;
            d_s3b_layer <= 3'd0;
            d_s3c_end   <= 1'b0;
            d_s3c_mask  <= '0;
            d_s3c_grp   <= 4'd0;
            d_s3c_layer <= 3'd0;
            d_s3_end    <= 1'b0;
            d_s3_mask   <= '0;
            d_s3_grp    <= 4'd0;
            d_s3_layer  <= 3'd0;
        end else begin
            d_s3a_end   <= d_s2_end;
            d_s3a_mask  <= d_s2_mask;
            d_s3a_grp   <= d_s2_grp;
            d_s3a_layer <= d_s2_layer;
            d_s3b_end   <= d_s3a_end;
            d_s3b_mask  <= d_s3a_mask;
            d_s3b_grp   <= d_s3a_grp;
            d_s3b_layer <= d_s3a_layer;
            d_s3c_end   <= d_s3b_end;
            d_s3c_mask  <= d_s3b_mask;
            d_s3c_grp   <= d_s3b_grp;
            d_s3c_layer <= d_s3b_layer;
            d_s3_end    <= d_s3c_end;
            d_s3_mask   <= d_s3c_mask;
            d_s3_grp    <= d_s3c_grp;
            d_s3_layer  <= d_s3c_layer;
        end
    end

    // ---------------- max pooling fundido ----------------
    // Na linha par guarda o maior do par de pistas; na linha impar o maior
    // entre o parcial guardado e o par. As tres comparacoes (a x b, parcial x a
    // e parcial x b) sao feitas em paralelo, sem dois comparadores em serie.
    // Os valores sao 0..127 (saida da ReLU).
    logic [7:0] par_a [0:N_PAIRS-1];       // primeira pista do par
    logic [7:0] par_b [0:N_PAIRS-1];       // segunda pista do par
    logic       par_a_maior [0:N_PAIRS-1];
    logic [7:0] par_max [0:N_PAIRS-1];     // maior de cada par de pistas
    logic [7:0] pmax    [0:P1_W-1];        // parciais da linha par
    logic [7:0] prow    [0:P1_W-1];        // linha do pool pronta

    integer jp;
    always_comb begin : pares
        for (jp = 0; jp < N_PAIRS; jp = jp + 1) begin
`ifdef INJECT_BUG
            if (CONV1_ONLY) begin
                // FALHA PROPOSITAL (conv1): janela deslocada em 1 pista.
                par_a[jp] = rq_y[2*jp+1];
                par_b[jp] = rq_y[(2*jp+2) % N_LANES];
            end else begin
                par_a[jp] = rq_y[2*jp];
                par_b[jp] = rq_y[2*jp+1];
            end
`else
            par_a[jp] = rq_y[2*jp];
            par_b[jp] = rq_y[2*jp+1];
`endif
            par_a_maior[jp] = (par_a[jp] > par_b[jp]);
            par_max[jp]     = par_a_maior[jp] ? par_a[jp] : par_b[jp];
        end
    end

    logic [7:0] parcial [0:N_PAIRS-1];     // pmax das colunas deste grupo

    integer jq;
    always_comb begin : le_parcial
        for (jq = 0; jq < N_PAIRS; jq = jq + 1)
            parcial[jq] = pmax[s3_grp*N_PAIRS + jq];
    end

    integer j;
    always_ff @(posedge clk) begin
        if (s3_end) begin
            for (j = 0; j < N_PAIRS; j = j + 1) begin
                if (s3_mask[2*j] && s3_mask[2*j+1]) begin
                    if (!s3_row[0])
                        pmax[s3_grp*N_PAIRS + j] <= par_max[j];
                    else
                        prow[s3_grp*N_PAIRS + j] <=
                            par_a_maior[j]
                            ? ((parcial[j] > par_a[j]) ? parcial[j] : par_a[j])
                            : ((parcial[j] > par_b[j]) ? parcial[j] : par_b[j]);
                end
            end
        end
    end

    // ---------------- escoamento do pool (1 byte por ciclo) -------------
    logic [3:0]  drain_left;
    logic [3:0]  drain_pc;
    logic        drain_we;

    assign drain_we = (drain_left != 4'd0);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            drain_left <= 4'd0;
            drain_pc   <= 4'd0;
        end else if (start_ok) begin
            drain_left <= 4'd0;
        end else if (s3_end && s3_row[0]) begin
            // linha impar: a linha do pool ficou completa neste grupo
            if (s3_layer) begin
                // conv2: 5 colunas do pool2 por linha impar
                drain_left <= 4'd5;
                drain_pc   <= 4'd0;
            end else begin
                // conv1: 8 colunas (grupo 0) ou 6 (grupo 1)
                drain_left <= s3_grp ? 4'd6 : 4'd8;
                drain_pc   <= {s3_grp, 3'b000};
            end
        end else if (drain_left != 4'd0) begin
            drain_pc   <= drain_pc + 4'd1;
            drain_left <= drain_left - 4'd1;
        end
    end

    // ---------------- escoamento das densas (1 byte por ciclo) -----------
    // Cada grupo denso deixa ate 16 bytes requantizados em d_res; os bytes das
    // pistas validas sao escoados ao mapa FC1 ou FC2, um por ciclo, enquanto o
    // grupo seguinte ja acumula (o proximo resultado so chega K = 120 ou 400
    // ciclos depois). As pistas sem neuronio no ultimo grupo nao entram na
    // mascara d_s3_mask e, portanto, nao sao gravadas.
    logic [7:0]  d_res [0:N_LANES-1];
    logic [4:0]  d_drain_left;
    logic [3:0]  d_drain_idx;
    logic        d_drain_we;
    logic [4:0]  d_count;
    logic        d_end_seen;

    integer kd;
    always_comb begin : conta_pistas_d
        d_count = 5'd0;
        for (kd = 0; kd < N_LANES; kd = kd + 1)
            if (d_s3_mask[kd]) d_count = d_count + 5'd1;
    end

    assign d_drain_we = (d_drain_left != 5'd0);

    // O estagio d_s3 da fc3 (layer 4) nao tem bytes de ativacao a escoar: os
    // 10 logits vao para o banco de logits pelo caminho lg_wr_*. So as camadas
    // densas requantizadas (layer 2 e 3) alimentam d_res e o escoamento.
    logic d_s3_end_act;
    assign d_s3_end_act = d_s3_end && (d_s3_layer != 3'd4);

    integer kr;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            d_drain_left <= 5'd0;
            d_drain_idx  <= 4'd0;
        end else if (start_ok) begin
            d_drain_left <= 5'd0;
        end else if (d_s3_end_act) begin
            for (kr = 0; kr < N_LANES; kr = kr + 1)
                if (d_s3_mask[kr]) d_res[kr] <= rq_y[kr];
            d_drain_left <= d_count;
            d_drain_idx  <= 4'd0;
        end else if (d_drain_we) begin
            d_drain_idx  <= d_drain_idx + 4'd1;
            d_drain_left <= d_drain_left - 5'd1;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            d_end_seen <= 1'b0;
        else if (start_ok || (d_end_seen && !d_drain_we))
            d_end_seen <= 1'b0;
        else if (!FC3_EN && d_s3_end && (d_s3_layer == 3'd3) &&
                 (d_s3_grp == 4'(G_D2-1)))
            d_end_seen <= 1'b1;
    end

    // uma unica porta de escrita: o escoamento do pool tem prioridade, depois
    // o escoamento das densas; a imagem so e aceita com o caminho ocioso e e
    // gravada no ciclo seguinte, a partir de registradores (o dado vem direto
    // de um bloco de memoria do topo).
    logic        any_drain_we;
    logic        img_wr_q;
    logic [10:0] img_addr_q;
    logic [7:0]  img_data_q;
    logic [11:0] act_waddr_r;       // proximo byte dos mapas pool1 a fc2

    assign any_drain_we = drain_we | d_drain_we;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            img_wr_q <= 1'b0;
        else
            img_wr_q <= img_we & idle;
    end

    always_ff @(posedge clk) begin
        img_addr_q <= img_addr;
        img_data_q <= img_data;
    end

    // Os mapas pool1 (784), pool2 (1.960), fc1 (2.360) e fc2 (2.480) sao
    // contiguos e gravados nesta ordem, byte a byte em ordem de endereco.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            act_waddr_r <= 12'(P1_BASE);
        else if (start_ok)
            act_waddr_r <= 12'(P1_BASE);
        else if (any_drain_we)
            act_waddr_r <= act_waddr_r + 12'd1;
    end

    assign ab_wr_en   = any_drain_we | img_wr_q;
    assign ab_wr_addr = any_drain_we ? act_waddr_r : {1'b0, img_addr_q};
    assign ab_wr_data = drain_we   ? prow[drain_pc] :
                        d_drain_we ? d_res[d_drain_idx] : img_data_q;

    // ---------------- contagem de bytes gravados nos mapas ---------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            pool_writes <= 32'd0;
        else if (start_ok)
            pool_writes <= 32'd0;
        else if (any_drain_we)
            pool_writes <= pool_writes + 32'd1;
    end

    // ---------------- fim: ultimo grupo mais escoamento -------------------
    // O pulso do controlador (c_done) sai um ciclo depois do ultimo pedido,
    // quando o ultimo grupo ainda esta no caminho: as memorias, os operandos, a
    // MAC e as quatro etapas da requantizacao gastam oito ciclos desde o
    // ultimo pedido. Por isso o fim e marcado no estagio de pooling, no ultimo
    // grupo da ultima camada da sequencia, e so entao se espera o escoamento dos
    // bytes do pool.
    logic ultimo_grupo_c1, ultimo_grupo_c2, ultimo_grupo;
    logic end_seen;

    assign ultimo_grupo_c1 = s3_end && !s3_layer
                          && (s3_ch == (C1-1)) && (s3_row == (H1-1))
                          && (s3_grp == (G1-1));
    assign ultimo_grupo_c2 = s3_end && s3_layer
                          && (s3_ch == (C2-1)) && (s3_row == (H2-1))
                          && (s3_grp == (G2-1));
    assign ultimo_grupo = CONV1_ONLY ? ultimo_grupo_c1 : ultimo_grupo_c2;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            end_seen <= 1'b0;
        else if (conv_end)
            end_seen <= 1'b0;
        else if (ultimo_grupo)
            end_seen <= 1'b1;
    end

    assign conv_end = end_seen & ~drain_we;

    // fim da sequencia completa: com DENSE_EN = 1 e FC3_EN = 1, depois da
    // decima gravacao de logit da fc3; com DENSE_EN = 1 e FC3_EN = 0, depois
    // do escoamento da fc2; nos recortes dos passos anteriores, depois do pool
    // da ultima convolucao.
    logic d_final_done;
    assign d_final_done = (FC3_EN) ? (fc3_end_seen & ~lg_wr_we)
                                   : (d_end_seen & ~d_drain_we);
    assign done = DENSE_ACT ? d_final_done : conv_end;

    // camada do trabalho corrente: 0 conv1, 1 conv2, 2 fc1, 3 fc2, 4 fc3.
    // Durante a fase densa (do inicio dela ate o done) layer acompanha a
    // ultima camada densa, inclusive nos ciclos de escoamento e de gravacao
    // dos logits depois do ultimo pedido.
    logic       d_phase;
    logic [2:0] d_layer_hold;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            d_phase      <= 1'b0;
            d_layer_hold <= 3'd0;
        end else begin
            if (d_start) d_phase <= 1'b1;
            else if (done) d_phase <= 1'b0;
            if (d_busy) d_layer_hold <= d_layer;
        end
    end

    assign layer = d_busy ? d_layer
                 : (d_phase ? d_layer_hold : c_layer);

    // Ocupacao: busy sobe no ciclo do start aceito e so desce depois do done.
    // Enquanto ocupado, o start nao chega ao controlador e a porta da imagem
    // fica fechada, de modo que uma imagem nova nao sobrescreve o pool ou as
    // ativacoes que ainda estao sendo escoadas.
    assign busy = run | start;
    assign idle = ~busy;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            run <= 1'b0;
        else if (start_ok)
            run <= 1'b1;
        else if (done)
            run <= 1'b0;
    end

endmodule
