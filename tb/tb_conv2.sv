// ============================================================================
// tb_conv2.sv - Testbench autoverificavel do caminho de dados da conv2
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 2)
//
//   Roda cada uma das 100 imagens de mem/test_images.mem pelo caminho
//   encadeado conv1 -> pool1 -> conv2 -> pool2, no recorte das convolucoes do
//   conv_datapath (CONV1_ONLY = 0 e DENSE_EN = 0; com DENSE_EN = 1 e
//   FC3_EN = 0 o caminho segue ate a fc2 e mede 36.346 ciclos; no padrao,
//   com FC3_EN = 1, segue ate a fc3 e mede 36.432 ciclos), com o
//   controlador ctrl_conv na ordem
//   adotada (hipotese 2, grupos alinhados a linha):
//     1. escreve a imagem 28 x 28 no act_buf (784 bytes, um por ciclo);
//     2. pulsa start e conta os ciclos de relogio ate o pulso done, separando
//        os ciclos com layer = 0 (conv1) e layer = 1 (conv2);
//     3. le os 400 bytes do pool2 pela porta de conferencia (mapa 2) e
//        compara cada byte com sim/vetores/pool2_ref.mem, gerado pela
//        referencia em C (sw/lenet5_int8.c --exportar-pool2), que por sua vez
//        coincide bit a bit com o golden model em Python.
//
//   Sao 100 x 400 = 40.000 valores do pool2 conferidos, um a um. O banco
//   tambem confere, por imagem, que o caminho gravou 1.576 bytes no total
//   (1.176 do pool1 + 400 do pool2), que o pulso done saiu uma unica vez, que
//   o total de ciclos ficou no limite e que busy ficou em 1 sem lacuna entre
//   o start e o done. Em cada imagem sao aplicados dois pulsos de start com o
//   caminho ocupado, um no ciclo 100 e outro no ciclo 32.410 (durante o
//   escoamento do pool2), ambos estaveis por um ciclo a partir da borda de
//   descida; os dois tem de ser ignorados, sem apagar a contagem de bytes nem
//   antecipar o done. A mensagem de resumo sobre os pulsos so aparece quando
//   o teste passa.
//
//   Ordem do vetor: [img][canal][linha][col], 16 x 5 x 5 por imagem, 8 bits
//   com sinal (complemento de dois), dois digitos hexadecimais por linha.
//
//   Ciclos: a conv1 gasta 336 grupos x 25 termos = 8.400 ciclos de leitura e
//   a conv2 gasta 160 grupos x 150 termos = 24.000, encadeadas sem ciclo
//   morto (32.400 pedidos). Depois do ultimo pedido: 8 ciclos de latencia
//   (endereco, memoria, operandos, MAC e quatro etapas da requantizacao) e 5
//   de escoamento dos ultimos bytes do pool2. Total medido entre o start e o
//   done: 8.400 + 24.000 + 8 + 5 = 32.413. A parte da conv2, do primeiro ao
//   ultimo ciclo com layer = 1, soma 24.013 = 24.000 + 8 + 5. O ponto de contagem e o
//   aceite do start e o ciclo em que done sobe, como o resumo imprime.
//
//   Injecao de falha: compilar so rtl/conv_datapath.sv com -DINJECT_BUG, em
//   CONV1_ONLY = 0 e DENSE_EN = 0, faz a conv2 requantizar com o M0 da conv1.
//   O pool1 continua correto e o pool2 tem de divergir; o teste reprova com
//   codigo 1. Com DENSE_EN = 1 e FC3_EN = 0 a macro troca o M0 das densas e a
//   falha e a do banco tb_fc12; com FC3_EN = 1 a falha e a do vies da fc3
//   (tb_rede). As entradas lg_chk_en e lg_chk_addr ficam em 0 neste recorte.
// ============================================================================
`timescale 1ns/1ps

module tb_conv2;

    localparam int N_IMG      = 100;
    localparam int IMG_N      = 784;                 // 28 x 28
    localparam int P2_N       = 400;                 // 16 x 5 x 5
    localparam int N_TOTAL    = N_IMG * P2_N;        // 40.000
    localparam int CICLOS_C1  = 8400;                // 336 grupos x 25 termos
    localparam int CICLOS_C2  = 24000;               // 160 grupos x 150 termos
    localparam int CICLOS_REF = CICLOS_C1 + CICLOS_C2;   // 32.400 pedidos
    localparam int CICLOS_MAX = CICLOS_REF + 64;     // limite para a contagem
    localparam int LIMITE     = CICLOS_REF + 100;    // limite para o done
    localparam int TOTAL_BYTES = 1176 + 400;         // pool1 + pool2 = 1.576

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

    conv_datapath #(.CONV1_ONLY(1'b0), .DENSE_EN(1'b0)) dut (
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
    logic [7:0] esperado [0:N_TOTAL-1];              // 40.000

    // ---------------- contabilidade ----------------
    int erros            = 0;
    int verificacoes     = 0;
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

    task automatic executa_imagem(output int ciclos, output int c2_layer,
                                  output int falhas_busy);
        bit pulso_ativo;
        pulso_ativo = 1'b0;
        @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        ciclos      = 0;
        c2_layer    = 0;
        falhas_busy = 0;
        while (done !== 1'b1 && ciclos <= LIMITE) begin
            @(negedge clk);
            // fim do pulso espurio: sobe numa borda de descida e fica estavel
            // por um periodo inteiro (amostrado na borda de subida, sem corrida
            // de simulacao); o clear acontece na descida seguinte
            if (pulso_ativo) begin
                start       = 1'b0;
                pulso_ativo = 1'b0;
            end
            ciclos++;
            if (busy !== 1'b1)
                falhas_busy++;
            // ciclos em que a conv2 ocupa o caminho, sem o ciclo do pulso
            // done, que e o fecho do intervalo e nao trabalho da camada
            if (busy === 1'b1 && layer === 3'd1 && done !== 1'b1)
                c2_layer++;
            // start espurio no meio das convolucoes: tem de ser ignorado. Se
            // fosse aceito, o controlador reiniciaria a sequencia, a contagem
            // de bytes cairia e o pool2 reprovaria no fim da imagem. Sao dois
            // pulsos por imagem: no ciclo 100 (durante a conv1) e no ciclo
            // CICLOS_REF + 10, dentro do escoamento dos ultimos bytes do pool2.
            if (ciclos == 100 || ciclos == (CICLOS_REF + 10)) begin
                start       = 1'b1;
                pulso_ativo = 1'b1;
            end
        end
        if (done !== 1'b1) begin
            erro($sformatf("done nao chegou em %0d ciclos", LIMITE));
        end else begin
            // no ciclo do done a ocupacao ainda tem de estar alta
            if (busy !== 1'b1)
                falhas_busy++;
            // deixa o pulso terminar: o monitor conta o done na borda e o
            // pulso tem de durar exatamente um ciclo
            @(posedge clk);
            #1;
            if (done !== 1'b0)
                erro("pulso de done com mais de 1 ciclo");
        end
    endtask

    task automatic confere_pool2(input int n);
        logic [7:0] obt;
        int         div;
        div = 0;
        for (int k = 0; k < P2_N; k++) begin
            @(negedge clk);
            chk_en  = 1'b1;
            chk_map = 3'd2;                          // POOL2
            chk_off = k[10:0];
            repeat (2) @(posedge clk);               // latencia 2 do act_buf
            #1;
            obt = chk_data;
            verificacoes++;
            if (obt !== esperado[n*P2_N + k]) begin
                div++;
                erro($sformatf("img %0d pool2[%0d] (canal %0d linha %0d col %0d): esperado %02x, obtido %02x",
                     n, k, k/25, (k%25)/5, k%5,
                     esperado[n*P2_N + k], obt));
            end
        end
        @(negedge clk);
        chk_en = 1'b0;
        if (div != 0)
            $display("  imagem %0d: %0d de %0d valores do pool2 divergentes", n, div, P2_N);
    endtask

    // ---------------- fluxo principal ----------------
    int soma_ciclos = 0;
    int min_ciclos  = 1 << 30;
    int max_ciclos  = 0;
    int min_c2      = 1 << 30;
    int max_c2      = 0;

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
        $readmemh("sim/vetores/pool2_ref.mem", esperado);

        if (^esperado[0] === 1'bx || ^esperado[N_TOTAL-1] === 1'bx) begin
            $display("FATAL: sim/vetores/pool2_ref.mem nao foi lido (rode make vetores-pool2)");
            $fatal(1);
        end

        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        $display("conv1 + conv2 com 16 MACs, ordem adotada (hipotese 2):");
        $display("  conv1: 336 grupos x 25 termos = 8.400 ciclos de leitura");
        $display("  conv2: 160 grupos x 150 termos = 24.000 ciclos de leitura");

        for (int n = 0; n < N_IMG; n++) begin
            int ciclos;
            int c2_layer;
            int dp0;
            int pw;
            int falhas_busy;

            carrega_imagem(n);
            dp0 = done_pulsos;
            executa_imagem(ciclos, c2_layer, falhas_busy);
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

            confere_pool2(n);

            soma_ciclos += ciclos;
            if (ciclos < min_ciclos) min_ciclos = ciclos;
            if (ciclos > max_ciclos) max_ciclos = ciclos;
            if (c2_layer < min_c2) min_c2 = c2_layer;
            if (c2_layer > max_c2) max_c2 = c2_layer;
        end

        $display("");
        $display("ciclos entre o start e o done, por imagem:");
        $display("  minimo: %0d | maximo: %0d | media: %0.2f | soma: %0d",
                 min_ciclos, max_ciclos, real'(soma_ciclos)/real'(N_IMG), soma_ciclos);
        $display("  leitura da conv1 + conv2 na ordem adotada: %0d (8.400 + 24.000)", CICLOS_REF);
        $display("  6 canais x 28 linhas x 2 grupos x 25 termos = 8.400");
        $display("  16 canais x 10 linhas x 1 grupo x 150 termos = 24.000");
        $display("  diferenca: %0d ciclos por imagem = 8 de latencia depois do ultimo",
                 (soma_ciclos/N_IMG) - CICLOS_REF);
        $display("  pedido (endereco, memoria, operandos, MAC e 4 da requantizacao) mais 5 do");
        $display("  escoamento dos ultimos bytes do pool2: 8.400 + 24.000 + 8 + 5 = 32.413");
        $display("  ponto de contagem: aceite do start e ciclo em que done sobe");
        $display("");
        $display("ciclos da conv2 dentro do encadeamento:");
        $display("  minimo: %0d | maximo: %0d (24.000 de leitura + 8 + 5)", min_c2, max_c2);
        $display("  a conv1 termina os pedidos em 8.400 ciclos e a conv2 comeca no");
        $display("  ciclo seguinte, sem ciclo morto: o ultimo grupo da conv1 e o");
        $display("  escoamento do pool1 correm em paralelo aos primeiros pedidos da conv2");
        $display("");
        if (erros == 0) begin
            $display("ocupacao: busy conferido a cada ciclo entre o start e o done,");
            $display("          sem lacuna, e start espurio ignorado em cada imagem");
            $display("          (pulsos no ciclo 100 e no ciclo %0d, durante o escoamento)", CICLOS_REF + 10);
        end else begin
            $display("ocupacao: busy conferido entre o start e o done; ha divergencias acima,");
            $display("          ver as mensagens por imagem nas linhas anteriores");
        end
        $display("");
        $display("pool2: %0d valores conferidos (%0d imagens x %0d bytes)",
                 N_TOTAL, N_IMG, P2_N);
        $display("Verificacoes: %0d | Erros: %0d", verificacoes, erros);
        if (erros == 0)
            $display(" *** TEST PASSED ***");
        else begin
            $display(" *** TEST FAILED (%0d erros) ***", erros);
            $fatal(1, "testbench detectou divergencia no pool2");
        end
        $finish;
    end

endmodule
