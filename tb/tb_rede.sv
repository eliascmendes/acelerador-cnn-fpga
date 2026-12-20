// ============================================================================
// tb_rede.sv - Testbench autoverificavel da rede completa da LeNet-5
//              conv1 -> conv2 -> fc1 -> fc2 -> fc3, logits e classe prevista
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 4)
//
//   Roda cada uma das 100 imagens de mem/test_images.mem pela sequencia
//   completa do conv_datapath no modo padrao (CONV1_ONLY = 0, DENSE_EN = 1,
//   FC3_EN = 1):
//     1. escreve a imagem 28 x 28 no act_buf (784 bytes, um por ciclo);
//     2. pulsa start e conta os ciclos de relogio ate o pulso done, separando
//        os ciclos com layer = 2 (fc1), 3 (fc2) e 4 (fc3);
//     3. le os 10 logits int32 do banco de logits do act_buf pela porta
//        lg_chk_* e compara cada um com mem/test_logits_int8.mem (ordem
//        [img][classe], 32 bits com sinal em complemento de dois);
//     4. compara pred_class (4 bits) com mem/test_pred_int8.mem (classe
//        prevista pelo golden model; argmax com desempate pelo primeiro
//        maximo, como argmax10 em sw/lenet5_int8.c).
//
//   Sao 100 x 10 = 1.000 logits e 100 classes (1.100 valores) conferidos um a
//   um. O banco tambem confere, por imagem, que o caminho gravou 1.780 bytes
//   nos mapas de ativacao (1.176 do pool1, 400 do pool2, 120 da fc1 e 84 da
//   fc2; os 10 logits ficam no banco a parte), que o pulso done saiu uma unica
//   vez, que o total de ciclos ficou no limite e que busy ficou em 1 sem
//   lacuna entre o start e o done. Em cada imagem sao aplicados tres pulsos de
//   start com o caminho ocupado (ciclo 100, ciclo 32.410 e durante a gravacao
//   da fc1, quando o 4o byte da fc1 ja foi gravado); os tres tem de ser
//   ignorados por inteiro.
//
//   Como controle adicional, fora das 1.500 verificacoes (1.100 valores + 4
//   por imagem), o banco acompanha a porta rd1 durante toda a leitura densa:
//   nas 4.004 leituras por imagem (400.400 no total: 3.200 da fc1, 720 da fc2
//   e 84 da fc3), confere rd1_en = 1, rd1_off sem X/Z e igual ao termo
//   esperado, e mapa e layer da camada da vez (2 POOL2 / 3 FC1 / 4 FC2).
//
//   Ordem dos vetores em mem/test_logits_int8.mem: [img][classe], um valor de
//   32 bits em hexadecimal com sinal por linha, 1.000 valores.
//   mem/test_pred_int8.mem: [img], 8 bits com sinal em hexadecimal, 100
//   valores.
//
//   Injecao de falha: compilar so rtl/conv_datapath.sv com -DINJECT_BUG, com
//   FC3_EN = 1, estende com zero os 16 bits baixos do vies da fc3 ao somar o
//   logit (extensao de zero em vez de sinal). As quatro classes de vies
//   negativo (0, 1, 4 e 6) viram valores positivos grandes, os logits
//   divergem e a classe prevista muda em parte das imagens; conv1, conv2, fc1
//   e fc2 ficam corretas e o teste reprova com codigo 1.
// ============================================================================
`timescale 1ns/1ps

module tb_rede;

    localparam int N_IMG       = 100;
    localparam int IMG_N       = 784;                 // 28 x 28
    localparam int FC3_N       = 10;
    localparam int N_LOG_TOT   = N_IMG * FC3_N;       // 1.000
    localparam int CICLOS_C1   = 8400;                // 336 grupos x 25 termos
    localparam int CICLOS_C2   = 24000;               // 160 grupos x 150 termos
    localparam int CICLOS_FC1  = 3200;                // 8 grupos x 400 termos
    localparam int CICLOS_FC2  = 720;                 // 6 grupos x 120 termos
    localparam int CICLOS_FC3  = 84;                  // 1 grupo x 84 termos
    localparam int CICLOS_CONV = CICLOS_C1 + CICLOS_C2;             // 32.400
    localparam int CICLOS_DEN  = CICLOS_FC1 + CICLOS_FC2 + CICLOS_FC3; // 4.004
    localparam int CICLOS_REF  = CICLOS_CONV + CICLOS_DEN;          // 36.404
    localparam int CICLOS_MAX  = CICLOS_REF + 64;     // limite da contagem
    localparam int LIMITE      = CICLOS_REF + 128;    // limite para o done
    localparam int TOTAL_BYTES = 1176 + 400 + 120 + 84; // 1.780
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
    logic [3:0]        pred_class;
    logic              lg_chk_en;
    logic [3:0]        lg_chk_addr;
    logic signed [31:0] lg_chk_data;

    conv_datapath #(.FC3_EN(1'b1)) dut (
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
        .pred_class (pred_class),
        .lg_chk_en  (lg_chk_en),
        .lg_chk_addr(lg_chk_addr),
        .lg_chk_data(lg_chk_data)
    );

    always #10 clk = ~clk;                           // 50 MHz

    // ---------------- vetores ----------------
    logic [7:0]  imagens    [0:N_IMG*IMG_N-1];       // 78.400
    logic [31:0] exp_logits [0:N_LOG_TOT-1];         // 1.000
    logic [7:0]  exp_pred   [0:N_IMG-1];             // 100

    // ---------------- contabilidade ----------------
    int erros            = 0;
    int verificacoes     = 0;
    int rd1_controles    = 0;   // leituras densas observadas, fora das 1.500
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

    task automatic executa_imagem(input int n, output int ciclos,
                                  output int fc1_layer, output int fc2_layer,
                                  output int fc3_layer, output int falhas_busy);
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
        fc3_layer   = 0;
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
            if (busy === 1'b1 && layer === 3'd4 && done !== 1'b1)
                fc3_layer++;
            // controle do endereco de ativacao das densas, na porta que
            // chega ao act_buf: offset conhecido e igual ao termo esperado
            if (dut.d_busy === 1'b1) begin
                n_rd1++;
                rd1_controles++;
                if (n_rd1 <= CICLOS_FC1) begin
                    exp_termo = (n_rd1 - 1) % 400;
                    exp_mapa  = 3'd2;
                    exp_layer = 3'd2;
                end else if (n_rd1 <= (CICLOS_FC1 + CICLOS_FC2)) begin
                    exp_termo = (n_rd1 - CICLOS_FC1 - 1) % 120;
                    exp_mapa  = 3'd3;
                    exp_layer = 3'd3;
                end else begin
                    exp_termo = (n_rd1 - CICLOS_FC1 - CICLOS_FC2 - 1) % 84;
                    exp_mapa  = 3'd4;
                    exp_layer = 3'd4;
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
        if (n_rd1 != (CICLOS_FC1 + CICLOS_FC2 + CICLOS_FC3))
            erro($sformatf("img %0d: %0d leituras densas, esperado %0d",
                           n, n_rd1, CICLOS_FC1 + CICLOS_FC2 + CICLOS_FC3));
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

    task automatic confere_logits(input int n);
        logic [31:0] obt;
        logic [31:0] exp;
        int         div;
        div = 0;
        for (int k = 0; k < FC3_N; k++) begin
            @(negedge clk);
            lg_chk_en   = 1'b1;
            lg_chk_addr = k[3:0];
            @(posedge clk);                          // logits: latencia 1
            #1;
            obt = lg_chk_data;
            exp = exp_logits[n*FC3_N + k];
            verificacoes++;
            if (obt !== exp) begin
                div++;
                erro($sformatf("img %0d logit[%0d]: esperado %08x, obtido %08x",
                     n, k, exp, obt));
            end
        end
        @(negedge clk);
        lg_chk_en = 1'b0;
        if (div != 0)
            $display("  imagem %0d: %0d de %0d logits divergentes", n, div, FC3_N);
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
    int soma_fc3    = 0;
    int min_fc3     = 1 << 30;
    int max_fc3     = 0;
    int pred_erros  = 0;

    initial begin
        rst_n       = 1'b0;
        start       = 1'b0;
        img_we      = 1'b0;
        img_addr    = 11'd0;
        img_data    = 8'd0;
        chk_en      = 1'b0;
        chk_map     = 3'd0;
        chk_off     = 11'd0;
        lg_chk_en   = 1'b0;
        lg_chk_addr = 4'd0;

        $readmemh("mem/test_images.mem", imagens);
        $readmemh("mem/test_logits_int8.mem", exp_logits);
        $readmemh("mem/test_pred_int8.mem", exp_pred);

        if (^exp_logits[0] === 1'bx || ^exp_logits[N_LOG_TOT-1] === 1'bx ||
            ^exp_pred[0] === 1'bx || ^exp_pred[N_IMG-1] === 1'bx) begin
            $display("FATAL: vetores de logits ou predicao nao foram lidos");
            $fatal(1);
        end

        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        $display("conv1 + conv2 + fc1 + fc2 + fc3 com 16 MACs (rede completa):");
        $display("  conv1: 336 grupos x 25 termos = 8.400 ciclos de leitura");
        $display("  conv2: 160 grupos x 150 termos = 24.000 ciclos de leitura");
        $display("  fc1:   8 grupos x 400 termos = 3.200 ciclos de leitura");
        $display("  fc2:   6 grupos x 120 termos = 720 ciclos de leitura");
        $display("  fc3:   1 grupo x 84 termos = 84 ciclos de leitura (sem requantizacao)");

        for (int n = 0; n < N_IMG; n++) begin
            int ciclos;
            int fc1_layer;
            int fc2_layer;
            int fc3_layer;
            int dp0;
            int pw;
            int falhas_busy;

            carrega_imagem(n);
            dp0 = done_pulsos;
            executa_imagem(n, ciclos, fc1_layer, fc2_layer, fc3_layer, falhas_busy);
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

            confere_logits(n);

            verificacoes++;
            if (pred_class !== exp_pred[n][3:0]) begin
                pred_erros++;
                erro($sformatf("img %0d classe prevista: esperado %0d, obtido %0d",
                     n, exp_pred[n][3:0], pred_class));
            end

            soma_ciclos += ciclos;
            if (ciclos < min_ciclos) min_ciclos = ciclos;
            if (ciclos > max_ciclos) max_ciclos = ciclos;
            soma_fc1 += fc1_layer;
            if (fc1_layer < min_fc1) min_fc1 = fc1_layer;
            if (fc1_layer > max_fc1) max_fc1 = fc1_layer;
            soma_fc2 += fc2_layer;
            if (fc2_layer < min_fc2) min_fc2 = fc2_layer;
            if (fc2_layer > max_fc2) max_fc2 = fc2_layer;
            soma_fc3 += fc3_layer;
            if (fc3_layer < min_fc3) min_fc3 = fc3_layer;
            if (fc3_layer > max_fc3) max_fc3 = fc3_layer;
        end

        $display("");
        $display("ciclos entre o start e o done, por imagem:");
        $display("  minimo: %0d | maximo: %0d | media: %0.2f | soma: %0d",
                 min_ciclos, max_ciclos, real'(soma_ciclos)/real'(N_IMG), soma_ciclos);
        $display("  leitura das cinco camadas: %0d (32.400 + 3.200 + 720 + 84)",
                 CICLOS_REF);
        $display("  diferenca total: %0d ciclos por imagem",
                 min_ciclos - CICLOS_REF);
        $display("  13 no fim da conv2 (8 de latencia, com 4 etapas de requantizacao, + 5 de escoamento do pool2)");
        $display("  1 de transicao entre o pool2 e a fc1: conv_end arma ctrl_dense");
        $display("  sem leitura; a primeira leitura da fc1 sai no ciclo seguinte");
        $display("  14 no fim da fc3: 4 de latencia (endereco, memoria, operandos e MAC)");
        $display("  mais 10 da gravacao dos 10 logits no banco de logits");
        $display("  32.400 + 8 + 5 + 1 + 3.200 + 720 + 84 + 4 + 10 = 36.432");
        $display("  ponto de contagem: aceite do start e ciclo em que done sobe");
        $display("  contadores por camada so somam com done = 0 (done excluido por convencao)");
        $display("");
        $display("ciclos das densas dentro do encadeamento (layer = 2, 3 e 4):");
        $display("  fc1: minimo %0d | maximo %0d | media %0.2f (estimativa 3.200)",
                 min_fc1, max_fc1, real'(soma_fc1)/real'(N_IMG));
        $display("  fc2: minimo %0d | maximo %0d | media %0.2f (estimativa 720)",
                 min_fc2, max_fc2, real'(soma_fc2)/real'(N_IMG));
        $display("  fc3: minimo %0d | maximo %0d | media %0.2f (estimativa 84 + 4 + 10 = 98)",
                 min_fc3, max_fc3, real'(soma_fc3)/real'(N_IMG));
        $display("");
        if (erros == 0) begin
            $display("ocupacao: busy conferido a cada ciclo entre o start e o done,");
            $display("          sem lacuna, e start espurio ignorado em cada imagem");
            $display("          (pulsos no ciclo 100, no ciclo %0d e durante a",
                     CICLOS_CONV + 10);
            $display("          gravacao da fc1, no 4o byte gravado)");
        end else begin
            $display("ocupacao: busy conferido entre o start e o done; ha divergencias acima,");
            $display("          ver as mensagens por imagem nas linhas anteriores");
        end
        $display("");
        $display("logits: %0d valores conferidos (%0d imagens x %0d classes)",
                 N_LOG_TOT, N_IMG, FC3_N);
        $display("classe prevista: %0d valores conferidos (%0d imagens) | erros: %0d",
                 N_IMG, N_IMG, pred_erros);
        if (rd1_erros == 0)
            $display("controle de rd1_off (fora das 1500): %0d leituras observadas (%0d imagens x %0d) | erros de controle: %0d | offset conhecido e igual ao termo",
                     rd1_controles, N_IMG, CICLOS_FC1 + CICLOS_FC2 + CICLOS_FC3, rd1_erros);
        else
            $display("controle de rd1_off (fora das 1500): %0d leituras observadas (%0d imagens x %0d) | erros de controle: %0d | controle nao passou",
                     rd1_controles, N_IMG, CICLOS_FC1 + CICLOS_FC2 + CICLOS_FC3, rd1_erros);
        $display("Verificacoes: %0d | Erros: %0d", verificacoes, erros);
        if (erros == 0)
            $display(" *** TEST PASSED ***");
        else begin
            $display(" *** TEST FAILED (%0d erros) ***", erros);
            $fatal(1, "testbench detectou divergencia na rede (logits ou classe)");
        end
        $finish;
    end

endmodule
