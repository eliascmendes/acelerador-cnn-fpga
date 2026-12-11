// ============================================================================
// conv_datapath.sv - Caminho de dados da conv1, com requantizacao e pooling
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 1)
//
//   Liga o controlador das convolucoes (ctrl_conv), a memoria de parametros
//   (param_mem), o buffer de ativacoes (act_buf), as 16 MACs (mac_int8), a
//   requantizacao (requant) e o max pooling 2 x 2 fundido, no recorte da
//   conv1. Para cada imagem de 28 x 28 produz o mapa do pool1 (6 x 14 x 14)
//   bit a bit igual a referencia em C (sw/lenet5_int8.c).
//
//   Fluxo de um grupo de 16 saidas (ordem da hipotese 2, grupos alinhados a
//   linha), com 1 leitura por ciclo e latencia de 1 ciclo nas duas memorias:
//
//     ciclo n    o controlador pede o peso (addr_w), as 16 ativacoes
//                (rd16) e emite o comando do termo (mac_clr, mac_en,
//                lane_mask) e o contexto do grupo (ch, row, grp, term)
//     ciclo n+1  as memorias devolvem peso e ativacoes do pedido n; o comando
//                foi registrado em n e chega aqui alinhado com os dados
//                (estagio s1); o vies do canal e registrado em bias_r
//     ciclo n+2  a MAC ja acumulou o termo n (estagio s2); no ultimo termo do
//                grupo (term = 24) sobe valid_in das 16 requantizacoes
//     ciclo n+3  a requantizacao devolve y (0..127) e o pooling junta os
//                pares de pistas em maximos de coluna (estagio s3)
//     ciclo n+4  em linha impar do mapa, os 14 bytes da linha do pool1 saem
//                para o act_buf, um por ciclo, escoados enquanto o grupo
//                seguinte ja acumula
//
//   Max pooling fundido: a linha par do mapa de saida guarda, em pmax, o
//   maior de cada par de colunas; a linha impar combina pmax com o seu par e
//   grava o pool1. O mapa de saida da conv1 (6 x 28 x 28) nunca e gravado,
//   como docs/buffers_ativacao.md preve.
//
//   Mapa das pistas: a pista i das 16 MACs calcula a coluna grp*16 + i da
//   linha row. A coluna pc do pool1 recebe as pistas 2*(pc - grp*8) e
//   2*(pc - grp*8) + 1, o que da 8 colunas com o grupo 0 (pistas 0..15) e 6
//   com o grupo 1 (pistas 0..11 validas, 12..15 desabilitadas pelo
//   lane_mask).
//
// Interface:
//   start         pulso de 1 ciclo que inicia a conv1 de uma imagem; so e
//                 aceito com busy = 0 (enquanto ocupado o pulso e ignorado)
//   busy          1 desde o aceite do start ate o fim da ultima escrita do
//                 pool1, sem lacuna: cobre tambem os tres ciclos em que o
//                 ultimo grupo ainda atravessa memoria, MAC e requantizacao,
//                 depois de o controlador ja ter emitido o ultimo pedido
//   done          pulso de 1 ciclo quando o pool1 da imagem esta completo no
//                 act_buf (inclui o escoamento dos ultimos bytes)
//   conv_done     pulso de 1 ciclo do controlador (fim dos 8.400 pedidos),
//                 sem esperar o escoamento; serve para separar as duas
//                 parcelas na contagem de ciclos
//   img_we/img_addr/img_data  escrita da imagem 28 x 28 (784 B) no act_buf,
//                 permitida apenas com busy = 0 (o testbench escreve antes
//                 do start; no sistema completo sera a carga da M3.1)
//   chk_en/chk_map/chk_off/chk_data  porta de leitura de 1 byte do act_buf,
//                 usada para conferir o pool1
//   pool_writes   numero de bytes do pool1 gravados desde o ultimo start
//
// Premissas:
//   - 16 MACs em paralelo, output-stationary, 50 MHz e INT8 com sinal: a
//     arquitetura nao muda aqui.
//   - So a conv1. A conv2 e as camadas densas ficam para os passos seguintes
//     da M2.4; o controlador e instanciado com CONV1_ONLY = 1.
//   - pmax, prow e o registrador de linha do pool sao registradores, e nao
//     blocos M10K: a linha tem 14 bytes e o escoamento sai por uma unica porta
//     de escrita de 1 byte por ciclo. A inferencia de M10K para o act_buf e
//     assunto da sintese (M2.5); aqui a simulacao prova o comportamento.
//   - A requantizacao usa M0 e SHIFT como parametros (conv1: 1.640.912.633 e
//     40), lidos de mem/quant_params.json, sem numero magico no corpo.
//   - Injecao de falha (somente para demonstrar o testbench): compilar com
//     -DINJECT_BUG troca a janela do pooling para as pistas (2j+1, 2j+2), o
//     classico erro de um a mais no indice da janela 2 x 2.
// ============================================================================
`timescale 1ns/1ps

module conv_datapath #(
    parameter int N_LANES  = 16,
    parameter int KERNEL   = 5,
    parameter int C1       = 6,
    parameter int H1       = 28,
    parameter int W1       = 28,
    parameter int P1_W     = 14,
    parameter int M0_CONV1 = 1640912633,
    parameter int SHIFT    = 40
) (
    input  logic                  clk,
    input  logic                  rst_n,
    input  logic                  start,
    output logic                  busy,
    output logic                  done,
    output logic                  conv_done,

    input  logic                  img_we,
    input  logic [10:0]           img_addr,
    input  logic [7:0]            img_data,

    input  logic                  chk_en,
    input  logic [2:0]            chk_map,
    input  logic [10:0]           chk_off,
    output logic signed [7:0]     chk_data,

    output logic [31:0]           pool_writes
);

    // ---------------- geometria ---------------- 
    localparam int K_TERM   = KERNEL * KERNEL;        // 25 termos por saida
    localparam int P1_BASE  = 784;                    // base do pool1 no act_buf
    localparam int P1_ROW   = P1_W;                   // 14 bytes por linha
    localparam int P1_CH    = P1_W * P1_W;            // 196 bytes por canal
    localparam int N_PAIRS  = N_LANES / 2;            // 8 pares por grupo

    // ---------------- controlador das convolucoes ----------------
    // run cobre o caminho de dados inteiro: e armado no aceite do start e so
    // cai no ciclo do done. O busy do controlador sozinho nao serve, porque
    // ele volta a 0 quando o ultimo pedido sai, tres ciclos antes de o ultimo
    // grupo atravessar a memoria, a MAC e a requantizacao e antes de os seis
    // ultimos bytes do pool1 serem gravados.
    logic          run;
    logic          idle;

    logic          c_busy, c_done;
    logic  [2:0]   c_layer;
    logic  [11:0]  c_addr_w;
    logic          c_re_w, c_rd16_en;
    logic  [2:0]   c_rd16_map;
    logic  [6:0]   c_rd16_row, c_rd16_col;
    logic  [15:0]  c_lane_mask;
    logic          c_mac_clr, c_mac_en;
    logic  [4:0]   c_ch, c_row;
    logic          c_grp;
    logic  [7:0]   c_term;

    ctrl_conv #(
        .N_LANES   (N_LANES),
        .KERNEL    (KERNEL),
        .C1        (C1),
        .H1        (H1),
        .W1        (W1),
        .CONV1_ONLY(1'b1)
    ) u_ctrl (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (start & ~run),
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

    assign conv_done = c_done;

    // ---------------- memoria de parametros ----------------
    logic signed [7:0]   pm_w_conv;
    logic signed [31:0]  pm_bias;

    param_mem u_param (
        .clk     (clk),
        .rst_n   (rst_n),
        .layer   (c_layer),
        .addr_w  (c_addr_w),
        .addr_b  ({3'b000, c_ch}),
        .re_w    (c_re_w),
        .re_b    (c_busy),
        .w_conv  (pm_w_conv),
        .w_dense (),
        .bias    (pm_bias)
    );

    // ---------------- buffers de ativacao ----------------
    logic signed [127:0] ab_rd16;
    logic                ab_wr_en;
    logic [11:0]         ab_wr_addr;
    logic [7:0]          ab_wr_data;

    act_buf u_act (
        .clk      (clk),
        .rst_n    (rst_n),
        .wr_en    (ab_wr_en),
        .wr_addr  (ab_wr_addr),
        .wr_data  (ab_wr_data),
        .rd1_en   (chk_en),
        .rd1_map  (chk_map),
        .rd1_off  (chk_off),
        .rd1_data (chk_data),
        .rd16_en  (c_rd16_en),
        .rd16_map (c_rd16_map),
        .rd16_row (c_rd16_row),
        .rd16_col (c_rd16_col),
        .rd16_data(ab_rd16),
        .lg_en    (1'b0),
        .lg_we    (1'b0),
        .lg_addr  (4'd0),
        .lg_wdata (32'sd0),
        .lg_data  ()
    );

    // ---------------- estagio 1: comando alinhado com as memorias ---------
    logic        s1_v, s1_clr, s1_en;
    logic [15:0] s1_mask;
    logic [4:0]  s1_ch, s1_row;
    logic        s1_grp;
    logic [7:0]  s1_term;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_v    <= 1'b0;
            s1_clr  <= 1'b0;
            s1_en   <= 1'b0;
            s1_mask <= '0;
            s1_ch   <= '0;
            s1_row  <= '0;
            s1_grp  <= 1'b0;
            s1_term <= '0;
        end else begin
            s1_v    <= c_re_w;
            s1_clr  <= c_mac_clr;
            s1_en   <= c_mac_en;
            s1_mask <= c_lane_mask;
            s1_ch   <= c_ch;
            s1_row  <= c_row;
            s1_grp  <= c_grp;
            s1_term <= c_term;
        end
    end

    // ---------------- 16 MACs ----------------
    logic signed [31:0] acc [0:N_LANES-1];

    genvar gi;
    generate
        for (gi = 0; gi < N_LANES; gi = gi + 1) begin : macs
            logic signed [7:0] mac_a;
            assign mac_a = $signed(ab_rd16[8*gi +: 8]);
            mac_int8 #(.ACC_W(32)) u_mac (
                .clk  (clk),
                .rst_n(rst_n),
                .en   (s1_en & s1_mask[gi]),
                .clr  (s1_clr),
                .a    (mac_a),
                .b    (pm_w_conv),
                .acc  (acc[gi])
            );
        end
    endgenerate

    // ---------------- estagio 2: acumulador pronto ----------------
    logic               s2_end;
    logic [15:0]        s2_mask;
    logic [4:0]         s2_ch, s2_row;
    logic               s2_grp;
    logic signed [31:0] bias_r;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_end  <= 1'b0;
            s2_mask <= '0;
            s2_ch   <= '0;
            s2_row  <= '0;
            s2_grp  <= 1'b0;
            bias_r  <= 32'sd0;
        end else begin
            s2_end  <= s1_v & (s1_term == (K_TERM - 1));
            s2_mask <= s1_mask;
            s2_ch   <= s1_ch;
            s2_row  <= s1_row;
            s2_grp  <= s1_grp;
            bias_r  <= pm_bias;
        end
    end

    // ---------------- requantizacao, 16 vias ----------------
    logic signed [7:0] rq_y [0:N_LANES-1];
    logic [15:0]       rq_v;

    generate
        for (gi = 0; gi < N_LANES; gi = gi + 1) begin : requants
            requant #(
                .ACC_W(32),
                .M0   (M0_CONV1),
                .SHIFT(SHIFT)
            ) u_rq (
                .clk      (clk),
                .rst_n    (rst_n),
                .valid_in (s2_end & s2_mask[gi]),
                .acc      (acc[gi]),
                .bias     (bias_r),
                .y        (rq_y[gi]),
                .valid_out(rq_v[gi])
            );
        end
    endgenerate

    // ---------------- estagio 3: contexto do pooling ----------------
    logic        s3_end;
    logic [15:0] s3_mask;
    logic [4:0]  s3_ch, s3_row;
    logic        s3_grp;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3_end  <= 1'b0;
            s3_mask <= '0;
            s3_ch   <= '0;
            s3_row  <= '0;
            s3_grp  <= 1'b0;
        end else begin
            s3_end  <= s2_end;
            s3_mask <= s2_mask;
            s3_ch   <= s2_ch;
            s3_row  <= s2_row;
            s3_grp  <= s2_grp;
        end
    end

    // ---------------- max pooling fundido ----------------
    logic [7:0] par_max [0:N_PAIRS-1];     // maior de cada par de pistas
    logic [7:0] pmax    [0:P1_W-1];        // parciais da linha par
    logic [7:0] prow    [0:P1_W-1];        // linha do pool1 pronta

    integer jp;
    always_comb begin : pares
        for (jp = 0; jp < N_PAIRS; jp = jp + 1) begin
`ifdef INJECT_BUG
            // FALHA PROPOSITAL: janela deslocada em 1 pista (2j+1, 2j+2).
            par_max[jp] = ($signed(rq_y[2*jp+1]) > $signed(rq_y[(2*jp+2) % N_LANES]))
                        ? rq_y[2*jp+1] : rq_y[(2*jp+2) % N_LANES];
`else
            par_max[jp] = ($signed(rq_y[2*jp]) > $signed(rq_y[2*jp+1]))
                        ? rq_y[2*jp] : rq_y[2*jp+1];
`endif
        end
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
                            (pmax[s3_grp*N_PAIRS + j] > par_max[j])
                            ? pmax[s3_grp*N_PAIRS + j] : par_max[j];
                end
            end
        end
    end

    // ---------------- escoamento do pool1 (1 byte por ciclo) -------------
    logic [3:0]  drain_left;
    logic [3:0]  drain_pc;
    logic [4:0]  drain_ch;
    logic [4:0]  drain_prow;
    logic        drain_we;
    int          pool_waddr_i;
    logic [11:0] pool_waddr;

    assign drain_we = (drain_left != 4'd0);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            drain_left <= 4'd0;
            drain_pc   <= 4'd0;
            drain_ch   <= 5'd0;
            drain_prow <= 5'd0;
        end else if (start) begin
            drain_left <= 4'd0;
        end else if (s3_end && s3_row[0]) begin
            // linha impar: a linha do pool1 ficou completa neste grupo
            drain_left <= s3_grp ? 4'd6 : 4'd8;
            drain_pc   <= {s3_grp, 3'b000};
            drain_ch   <= s3_ch;
            drain_prow <= s3_row[4:1];
        end else if (drain_left != 4'd0) begin
            drain_pc   <= drain_pc + 4'd1;
            drain_left <= drain_left - 4'd1;
        end
    end

    always_comb begin : endereco_pool
        pool_waddr_i = P1_BASE + P1_CH * int'(drain_ch)
                     + P1_ROW * int'(drain_prow) + int'(drain_pc);
    end

    assign pool_waddr = pool_waddr_i[11:0];

    // uma unica porta de escrita: o escoamento do pool1 tem prioridade; a
    // imagem so e escrita com o caminho de dados ocioso (busy = 0)
    assign ab_wr_en   = drain_we | (img_we & idle);
    assign ab_wr_addr = drain_we ? pool_waddr : {1'b0, img_addr};
    assign ab_wr_data = drain_we ? prow[drain_pc] : img_data;

    // ---------------- contagem de bytes do pool1 ----------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            pool_writes <= 32'd0;
        else if (start)
            pool_writes <= 32'd0;
        else if (drain_we)
            pool_writes <= pool_writes + 32'd1;
    end

    // ---------------- fim: ultimo grupo mais escoamento ----------------
    // O pulso do controlador (c_done) sai um ciclo depois do ultimo pedido,
    // quando o ultimo grupo ainda esta no caminho: a memoria, a MAC e a
    // requantizacao gastam mais tres ciclos. Por isso o fim e marcado no
    // estagio de pooling, no ultimo grupo da conv1 (canal C1-1, linha H1-1,
    // grupo 1), e so entao se espera o escoamento dos bytes do pool1.
    logic ultimo_grupo;
    logic end_seen;

    assign ultimo_grupo = s3_end && (s3_ch == (C1-1))
                                  && (s3_row == (H1-1)) && s3_grp;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            end_seen <= 1'b0;
        else if (done)
            end_seen <= 1'b0;
        else if (ultimo_grupo)
            end_seen <= 1'b1;
    end

    assign done = end_seen & ~drain_we;

    // Ocupacao: busy sobe no ciclo do start aceito e so desce depois do done.
    // Enquanto ocupado, o start nao chega ao controlador e a porta da imagem
    // fica fechada, de modo que uma imagem nova nao sobrescreve o pool1 que
    // ainda esta sendo escoado.
    assign busy = run | start;
    assign idle = ~busy;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            run <= 1'b0;
        else if (start & ~run)
            run <= 1'b1;
        else if (done)
            run <= 1'b0;
    end

endmodule
