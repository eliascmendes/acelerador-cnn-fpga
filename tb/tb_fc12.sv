// ============================================================================
// tb_fc12.sv - Testbench autoverificavel do caminho de dados completo
//              conv1 -> conv2 -> fc1 -> fc2 (M2.4, passo 3)
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 3)
//
//   Roda cada uma das 100 imagens de mem/test_images.mem pela sequencia
//   completa do conv_datapath no recorte do passo 3 (CONV1_ONLY = 0,
//   DENSE_EN = 1, FC3_EN = 0; o recorte sem a fc3 gasta 36.346 ciclos
//   e mantem as 20.800 verificacoes deste banco):
//     1. escreve a imagem 28 x 28 no act_buf (784 bytes, um por ciclo);
//     2. pulsa start e conta os ciclos de relogio ate o pulso done, separando
//        os ciclos com layer = 2 (fc1) e layer = 3 (fc2);
//     3. le os 120 bytes da fc1 (mapa 3) e os 84 da fc2 (mapa 4) pela porta de
//        conferencia e compara cada byte com sim/vetores/fc1_ref.mem e
//        sim/vetores/fc2_ref.mem, gerados pela referencia em C
//        (sw/lenet5_int8.c --exportar-fc1 e --exportar-fc2), que por sua vez
//        coincide bit a bit com o golden model em Python.
//
//   Sao 100 x 120 = 12.000 valores da fc1 e 100 x 84 = 8.400 da fc2, 20.400
//   no total, conferidos um a um. O banco tambem confere, por imagem, que o
//   caminho gravou 1.780 bytes no total (1.176 do pool1, 400 do pool2, 120 da
//   fc1 e 84 da fc2), que o pulso done saiu uma unica vez, que o total de
//   ciclos ficou no limite e que busy ficou em 1 sem lacuna entre o start e o
//   done. Em cada imagem sao aplicados tres pulsos de start com o caminho
//   ocupado: no ciclo 100 (conv1), no ciclo 32.410 (escoamento do pool2) e
//   durante a gravacao da fc1 (o quarto byte da fc1 gravado, pool_writes =
//   1.580); os tres tem de ser ignorados por inteiro, sem apagar a contagem
//   de bytes nem antecipar o done.
//
//   Como diagnostico da falha injetada, o banco tambem le o mapa do pool2
//   (mapa 2, 400 bytes por imagem) e confere com sim/vetores/pool2_ref.mem,
//   mostrando que a falha das densas nao toca as convolucoes. Esses 40.000
//   valores ficam fora da contagem principal de verificacoes (que e a das
//   densas, 20.400 + 4 por imagem = 20.800).
//
//   Como controle adicional, fora da contagem das 20.400 densas e das 4
//   conferencias por imagem, o banco acompanha a porta rd1 durante a leitura
//   densa: em cada uma das 3.920 leituras por imagem (392.000 no total),
//   confere que rd1_en = 1, que o deslocamento rd1_off nao tem X/Z e vale o
//   termo esperado (0..399 na fc1 e 0..119 na fc2, na ordem dos grupos) e que
//   mapa e layer correspondem a camada. A comparacao usa o proprio valor
//   entregue ao act_buf, antes da conversao para int que os X virariam zero.
//
//   Ordem dos vetores: [img][neuronio], 8 bits com sinal (complemento de
//   dois), dois digitos hexadecimais por linha.
//
//   Ciclos: a conv1 gasta 336 grupos x 25 = 8.400 ciclos de leitura e a conv2
//   160 x 150 = 24.000; a fc1 gasta 8 grupos x 400 = 3.200 e a fc2 6 x 120 =
//   720. O total de leitura e 32.400 + 3.920 = 36.320 ciclos. Tomando o aceite
//   do start como borda 0: depois do ultimo pedido da conv2 (32.400), 8
//   ciclos de latencia e 5 de escoamento do pool2, com a ultima escrita do
//   pool2 em 32.413. No ciclo 32.414, conv_end arma o controlador denso
//   (d_start, com d_busy = 0) sem leitura: e o ciclo de transicao entre o
//   pool2 e a fc1. A primeira leitura da fc1 sai em 32.415 e a fc2 comeca no
//   ciclo seguinte ao ultimo pedido da fc1, sem ciclo morto entre as duas
//   densas; a ultima leitura da fc2 ocorre em 36.334. Depois dela, 8 ciclos de
//   latencia e 4 de escoamento dos 4 bytes validos do ultimo grupo (o ultimo
//   grupo da fc2 tem 4 neuronios, 12 pistas sem neuronio), com a ultima
//   escrita em 36.346. O pulso done sobe logo apos essa borda e nao tem ciclo
//   proprio: os contadores por camada so somam com done = 0, por convencao de
//   contagem. Total medido: 32.400 + 8 + 5 + 1 + 3.200 + 720 + 8 + 4 = 36.346
//   ciclos; a fc1 soma 3.200 e a fc2 732 = 720 + 8 + 4.
//
//   Injecao de falha: compilar so rtl/conv_datapath.sv com -DINJECT_BUG, no
//   recorte FC3_EN = 0, troca o M0 das densas (fc1 usa M0_FC2 e fc2 usa
//   M0_FC1). As convolucoes e o pool2 ficam corretos e fc1 e fc2 divergem; o
//   teste reprova com codigo 1. No modo padrao (FC3_EN = 1) a falha e o vies
//   da fc3, verificada por tb/tb_rede.sv.
// ============================================================================
`timescale 1ns/1ps

module tb_fc12;

    localparam int N_IMG       = 100;
    localparam int IMG_N       = 784;                 // 28 x 28
    localparam int P2_N        = 400;                 // 16 x 5 x 5
    localparam int FC1_N       = 120;
    localparam int FC2_N       = 84;
    localparam int N_FC1_TOT   = N_IMG * FC1_N;       // 12.000
    localparam int N_FC2_TOT   = N_IMG * FC2_N;       // 8.400
    localparam int CICLOS_C1   = 8400;                // 336 grupos x 25 termos
    localparam int CICLOS_C2   = 24000;               // 160 grupos x 150 termos
    localparam int CICLOS_FC1  = 3200;                // 8 grupos x 400 termos
    localparam int CICLOS_FC2  = 720;                 // 6 grupos x 120 termos
    localparam int CICLOS_CONV = CICLOS_C1 + CICLOS_C2;  // 32.400
    localparam int CICLOS_REF  = CICLOS_CONV + CICLOS_FC1 + CICLOS_FC2; // 36.320
    localparam int CICLOS_MAX  = CICLOS_REF + 64;     // limite da contagem
    localparam int LIMITE      = CICLOS_REF + 128;    // limite para o done
    localparam int TOTAL_BYTES = 1176 + 400 + FC1_N + FC2_N; // 1.780
    localparam int POOL_BYTES  = 1176 + 400;          // 1.576

    // ---------------- DUT ----------------
    logic              clk = 1'b0;
    logic              rst_n;
    logic              start;
    logic              busy;
    logic              done;
    logic              conv_done;
    logic [2:0]        layer;
    logic              img_we;
    logic [10:0]       img_addr;
    logic [7:0]        img_data;
    logic              chk_en;
    logic [2:0]        chk_map;
    logic [10:0]       chk_off;
    logic signed [7:0] chk_data;
    logic [31:0]       pool_writes;

    conv_datapath #(.FC3_EN(1'b0)) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .start      (start),
        .busy       (busy),
        .done       (done),
        .conv_done  (conv_done),
        .layer      (layer),
        .img_we     (img_we),
        .img_addr   (img_addr),
        .img_data   (img_data),
        .chk_en     (chk_en),
        .chk_map    (chk_map),
        .chk_off    (chk_off),
        .chk_data   (chk_data),
        .pool_writes(pool_writes),
        .pred_class (),
        .lg_chk_en  (1'b0),
        .lg_chk_addr(4'd0),
        .lg_chk_data()
    );

    always #10 clk = ~clk;                           // 50 MHz

    // ---------------- vetores ----------------
    logic [7:0] imagens  [0:N_IMG*IMG_N-1];          // 78.400
    logic [7:0] exp_fc1  [0:N_FC1_TOT-1];            // 12.000
    logic [7:0] exp_fc2  [0:N_FC2_TOT-1];            // 8.400
    logic [7:0] exp_pool2[0:N_IMG*P2_N-1];           // 40.000 (diagnostico)

    // ---------------- contabilidade ----------------
    int erros            = 0;
    int verificacoes     = 0;
    int verif_pool2      = 0;
    int rd1_controles    = 0;   // leituras densas observadas, fora das 20.800
    int rd1_erros        = 0;   // erros proprios do controle de rd1_off
    int erros_reportados = 0;
    localparam int MAX_REPORT = 20;

    int done_pulsos = 0;

    always_ff @(posedge clk) begin
        if (done) done_pulsos <= done_pulsos + 1;
    end

    task automatic erro(input string msg);
        erros++;
        if (erros_reportados < MAX_REPORT) begin
            $display("DIVERGENCIA: %s", msg);
            erros_reportados++;
        end
    endtask

    // ---------------- estimulos ----------------
    task automatic carrega_imagem(input int n);
        for (int k = 0; k < IMG_N; k++) begin
            @(negedge clk);
            img_we   = 1'b1;
            img_addr = k[10:0];
            img_data = imagens[n*IMG_N + k];
        end
        @(negedge clk);
        img_we = 1'b0;
    endtask

    task automatic executa_imagem(input int n, output int ciclos, output int fc1_layer,
                                  output int fc2_layer, output int falhas_busy);
        bit pulso_ativo;
        bit pulso_denso;
        int n_rd1;
        int exp_termo;
        logic [2:0] exp_mapa, exp_layer;
        pulso_ativo = 1'b0;
        pulso_denso = 1'b0;
        n_rd1 = 0;
        @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        ciclos      = 0;
        fc1_layer   = 0;
        fc2_layer   = 0;
        falhas_busy = 0;
        while (done !== 1'b1 && ciclos <= LIMITE) begin
            @(negedge clk);
            if (pulso_ativo) begin
                start       = 1'b0;
                pulso_ativo = 1'b0;
            end
            ciclos++;
            if (busy !== 1'b1)
                falhas_busy++;
            if (busy === 1'b1 && layer === 3'd2 && done !== 1'b1)
                fc1_layer++;
            if (busy === 1'b1 && layer === 3'd3 && done !== 1'b1)
                fc2_layer++;
            // controle do endereco de ativacao das densas, na porta que
            // chega ao act_buf: offset conhecido e igual ao termo esperado
            if (dut.d_busy === 1'b1) begin
                n_rd1++;
                rd1_controles++;
                if (n_rd1 <= CICLOS_FC1) begin
                    exp_termo = (n_rd1 - 1) % 400;
                    exp_mapa  = 3'd2;
                    exp_layer = 3'd2;
                end else begin
                    exp_termo = (n_rd1 - CICLOS_FC1 - 1) % 120;
                    exp_mapa  = 3'd3;
                    exp_layer = 3'd3;
                end
                if (dut.rd1_en_i !== 1'b1) begin
                    erro($sformatf("img %0d leitura densa %0d: rd1_en = %b",
                                   n, n_rd1, dut.rd1_en_i));
                    rd1_erros++;
                end
                if ((^dut.rd1_off_i) === 1'bx) begin
                    erro($sformatf("img %0d leitura densa %0d: rd1_off com X/Z = %b",
                                   n, n_rd1, dut.rd1_off_i));
                    rd1_erros++;
                end else if (dut.rd1_off_i !== exp_termo[10:0]) begin
                    erro($sformatf("img %0d leitura densa %0d: rd1_off = %0d, esperado %0d",
                                   n, n_rd1, dut.rd1_off_i, exp_termo));
                    rd1_erros++;
                end
                if (dut.rd1_map_i !== exp_mapa || dut.u_dense.layer !== exp_layer) begin
                    erro($sformatf("img %0d leitura densa %0d: mapa = %0d, layer = %0d",
                                   n, n_rd1, dut.rd1_map_i, dut.u_dense.layer));
                    rd1_erros++;
                end
            end
            // start espurio: conv1 (ciclo 100), escoamento do pool2
            // (CICLOS_CONV + 10) e gravacao da fc1 (quando o 4o byte da fc1 ja
            // foi gravado, pool_writes = 1.580). Os tres tem de ser ignorados.
            if (ciclos == 100 || ciclos == (CICLOS_CONV + 10) ||
                (!pulso_denso && layer === 3'd2 && pool_writes == (POOL_BYTES + 4))) begin
                start       = 1'b1;
                pulso_ativo = 1'b1;
                if (!pulso_denso && layer === 3'd2 &&
                    pool_writes == (POOL_BYTES + 4))
                    pulso_denso = 1'b1;
            end
        end
        if (n_rd1 != (CICLOS_FC1 + CICLOS_FC2))
            erro($sformatf("img %0d: %0d leituras densas, esperado %0d",
                           n, n_rd1, CICLOS_FC1 + CICLOS_FC2));
        if (done !== 1'b1) begin
            erro($sformatf("done nao chegou em %0d ciclos", LIMITE));
        end else begin
            if (busy !== 1'b1)
                falhas_busy++;
            @(posedge clk);
            #1;
            if (done !== 1'b0)
                erro("pulso de done com mais de 1 ciclo");
        end
    endtask

    task automatic confere_mapa(input int n, input logic [2:0] mapa,
                                input int nbytes, input int base_vetor,
                                input bit eh_fc1);
        logic [7:0] obt;
        logic [7:0] exp;
        int         div;
        div = 0;
        for (int k = 0; k < nbytes; k++) begin
            @(negedge clk);
            chk_en  = 1'b1;
            chk_map = mapa;
            chk_off = k[10:0];
            repeat (2) @(posedge clk);               // latencia 2 do act_buf
            #1;
            obt = chk_data;
            exp = eh_fc1 ? exp_fc1[base_vetor + k] : exp_fc2[base_vetor + k];
            verificacoes++;
            if (obt !== exp) begin
                div++;
                erro($sformatf("img %0d %s[%0d]: esperado %02x, obtido %02x",
                     n, eh_fc1 ? "fc1" : "fc2", k, exp, obt));
            end
        end
        @(negedge clk);
        chk_en = 1'b0;
        if (div != 0)
            $display("  imagem %0d: %0d de %0d valores da %s divergentes",
                     n, div, nbytes, eh_fc1 ? "fc1" : "fc2");
    endtask

    task automatic confere_pool2_diag(input int n);
        logic [7:0] obt;
        int         div;
        div = 0;
        for (int k = 0; k < P2_N; k++) begin
            @(negedge clk);
            chk_en  = 1'b1;
            chk_map = 3'd2;
            chk_off = k[10:0];
            repeat (2) @(posedge clk);               // latencia 2 do act_buf
            #1;
            obt = chk_data;
            verif_pool2++;
            if (obt !== exp_pool2[n*P2_N + k]) begin
                div++;
                erro($sformatf("img %0d pool2[%0d]: esperado %02x, obtido %02x",
                     n, k, exp_pool2[n*P2_N + k], obt));
            end
        end
        @(negedge clk);
        chk_en = 1'b0;
        if (div != 0)
            $display("  imagem %0d: %0d de %0d valores do pool2 divergentes",
                     n, div, P2_N);
    endtask

    // ---------------- fluxo principal ----------------
    int soma_ciclos = 0;
    int min_ciclos  = 1 << 30;
    int max_ciclos  = 0;
    int soma_fc1    = 0;
    int min_fc1     = 1 << 30;
    int max_fc1     = 0;
    int soma_fc2    = 0;
    int min_fc2     = 1 << 30;
    int max_fc2     = 0;

    initial begin
        rst_n    = 1'b0;
        start    = 1'b0;
        img_we   = 1'b0;
        img_addr = 11'd0;
        img_data = 8'd0;
        chk_en   = 1'b0;
        chk_map  = 3'd0;
        chk_off  = 11'd0;

        $readmemh("mem/test_images.mem", imagens);
        $readmemh("sim/vetores/fc1_ref.mem", exp_fc1);
        $readmemh("sim/vetores/fc2_ref.mem", exp_fc2);
        $readmemh("sim/vetores/pool2_ref.mem", exp_pool2);

        if (^exp_fc1[0] === 1'bx || ^exp_fc1[N_FC1_TOT-1] === 1'bx ||
            ^exp_fc2[0] === 1'bx || ^exp_fc2[N_FC2_TOT-1] === 1'bx) begin
            $display("FATAL: vetores de fc1/fc2 nao foram lidos (rode make vetores-fc1 e make vetores-fc2)");
            $fatal(1);
        end

        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        $display("conv1 + conv2 + fc1 + fc2 com 16 MACs:");
        $display("  conv1: 336 grupos x 25 termos = 8.400 ciclos de leitura");
        $display("  conv2: 160 grupos x 150 termos = 24.000 ciclos de leitura");
        $display("  fc1:   8 grupos x 400 termos = 3.200 ciclos de leitura");
        $display("  fc2:   6 grupos x 120 termos = 720 ciclos de leitura");

        for (int n = 0; n < N_IMG; n++) begin
            int ciclos;
            int fc1_layer;
            int fc2_layer;
            int dp0;
            int pw;
            int falhas_busy;

            carrega_imagem(n);
            dp0 = done_pulsos;
            executa_imagem(n, ciclos, fc1_layer, fc2_layer, falhas_busy);
            pw = pool_writes;

            verificacoes += 4;
            if (pw != TOTAL_BYTES)
                erro($sformatf("img %0d: %0d bytes gravados no total, esperado %0d",
                     n, pw, TOTAL_BYTES));
            if ((done_pulsos - dp0) != 1)
                erro($sformatf("img %0d: %0d pulsos de done, esperado 1",
                     n, done_pulsos - dp0));
            if (ciclos > CICLOS_MAX)
                erro($sformatf("img %0d: %0d ciclos, muito acima dos %0d de leitura",
                     n, ciclos, CICLOS_REF));
            if (falhas_busy != 0)
                erro($sformatf("img %0d: busy caiu em %0d ciclos entre o start e o done",
                     n, falhas_busy));

            confere_mapa(n, 3'd3, FC1_N, n*FC1_N, 1'b1);
            confere_mapa(n, 3'd4, FC2_N, n*FC2_N, 1'b0);
            confere_pool2_diag(n);

            soma_ciclos += ciclos;
            if (ciclos < min_ciclos) min_ciclos = ciclos;
            if (ciclos > max_ciclos) max_ciclos = ciclos;
            soma_fc1 += fc1_layer;
            if (fc1_layer < min_fc1) min_fc1 = fc1_layer;
            if (fc1_layer > max_fc1) max_fc1 = fc1_layer;
            soma_fc2 += fc2_layer;
            if (fc2_layer < min_fc2) min_fc2 = fc2_layer;
            if (fc2_layer > max_fc2) max_fc2 = fc2_layer;
        end

        $display("");
        $display("ciclos entre o start e o done, por imagem:");
        $display("  minimo: %0d | maximo: %0d | media: %0.2f | soma: %0d",
                 min_ciclos, max_ciclos, real'(soma_ciclos)/real'(N_IMG), soma_ciclos);
        $display("  leitura das quatro camadas: %0d (32.400 + 3.200 + 720)", CICLOS_REF);
        $display("  diferenca total: %0d ciclos por imagem", (soma_ciclos/N_IMG) - CICLOS_REF);
        $display("  13 no fim da conv2 (8 de latencia, com 4 etapas de requantizacao, + 5 de escoamento do pool2)");
        $display("  1 de transicao entre o pool2 e a fc1: conv_end arma ctrl_dense");
        $display("  sem leitura; a primeira leitura da fc1 sai no ciclo seguinte");
        $display("  12 no fim da fc2 (8 de latencia + 4 bytes validos do ultimo grupo:");
        $display("  a fc2 tem 84 neuronios, 4 no ultimo grupo e 12 pistas sem neuronio)");
        $display("  sem ciclo proprio do done: ele sobe apos a ultima escrita em 36.346");
        $display("  32.400 + 8 + 5 + 1 + 3.200 + 720 + 8 + 4 = 36.346");
        $display("  ponto de contagem: aceite do start e ciclo em que done sobe");
        $display("  contadores por camada so somam com done = 0 (done excluido por convencao)");
        $display("");
        $display("ciclos das densas dentro do encadeamento (layer = 2 e 3):");
        $display("  fc1: minimo %0d | maximo %0d | media %0.2f (estimativa 3.200)",
                 min_fc1, max_fc1, real'(soma_fc1)/real'(N_IMG));
        $display("  fc2: minimo %0d | maximo %0d | media %0.2f (estimativa 720)",
                 min_fc2, max_fc2, real'(soma_fc2)/real'(N_IMG));
        $display("  fc1 + fc2: minimo %0d | maximo %0d | media %0.2f (estimativa 3.920)",
                 min_fc1 + min_fc2, max_fc1 + max_fc2,
                 real'(soma_fc1 + soma_fc2)/real'(N_IMG));
        $display("");
        if (erros == 0) begin
            $display("ocupacao: busy conferido a cada ciclo entre o start e o done,");
            $display("          sem lacuna, e start espurio ignorado em cada imagem");
            $display("          (pulsos no ciclo 100, no ciclo %0d e durante a", CICLOS_CONV + 10);
            $display("          gravacao da fc1, no 4o byte gravado)");
        end else begin
            $display("ocupacao: busy conferido entre o start e o done; ha divergencias acima,");
            $display("          ver as mensagens por imagem nas linhas anteriores");
        end
        $display("");
        $display("fc1: %0d valores conferidos (%0d imagens x %0d neuronios)",
                 N_FC1_TOT, N_IMG, FC1_N);
        $display("fc2: %0d valores conferidos (%0d imagens x %0d neuronios)",
                 N_FC2_TOT, N_IMG, FC2_N);
        if (rd1_erros == 0)
            $display("controle de rd1_off (fora das 20800): %0d leituras observadas (%0d imagens x %0d) | erros de controle: %0d | offset conhecido e igual ao termo",
                     rd1_controles, N_IMG, CICLOS_FC1 + CICLOS_FC2, rd1_erros);
        else
            $display("controle de rd1_off (fora das 20800): %0d leituras observadas (%0d imagens x %0d) | erros de controle: %0d | controle nao passou",
                     rd1_controles, N_IMG, CICLOS_FC1 + CICLOS_FC2, rd1_erros);
        $display("pool2 (diagnostico da falha injetada): %0d valores conferidos (%0d imagens x %0d bytes)",
                 N_IMG * P2_N, N_IMG, P2_N);
        $display("Verificacoes: %0d | Erros: %0d", verificacoes, erros);
        if (erros == 0)
            $display(" *** TEST PASSED ***");
        else begin
            $display(" *** TEST FAILED (%0d erros) ***", erros);
            $fatal(1, "testbench detectou divergencia nas camadas densas");
        end
        $finish;
    end

endmodule
