// ============================================================================
// tb_conv1.sv - Testbench autoverificavel do caminho de dados da conv1
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 1)
//
//   Para cada uma das 100 imagens de mem/test_images.mem:
//     1. escreve a imagem 28 x 28 no act_buf (784 bytes, um por ciclo);
//     2. pulsa start e conta os ciclos de relogio ate o pulso done;
//     3. le os 1.176 bytes do pool1 pela porta de conferencia (1 por ciclo);
//     4. compara cada byte com o vetor de sim/vetores/pool1_ref.mem, gerado
//        pela referencia em C (sw/lenet5_int8.c --exportar-pool1), que por
//        sua vez coincide bit a bit com o golden model em Python.
//
//   Sao 100 x 1.176 = 117.600 valores conferidos, um a um. O banco tambem
//   confere, por imagem, que o caminho de dados gravou exatamente 1.176 bytes
//   do pool1 e que o pulso done saiu uma unica vez.
//
//   Ordem do vetor: [img][canal][linha][col], 6 x 14 x 14 por imagem, 8 bits
//   com sinal (complemento de dois), dois digitos hexadecimais por linha.
//
//   Ciclos: a ordem adotada (hipotese 2) gasta 336 grupos x 25 termos =
//   8.400 ciclos de leitura por imagem. O banco informa os ciclos medidos
//   entre o start e o done: 8.400 pedidos + 8 ciclos de latencia depois do
//   ultimo pedido (o grupo atravessa o endereco, a memoria, os operandos, a
//   MAC e as quatro etapas da requantizacao) + 6 ciclos de escoamento dos
//   ultimos bytes do pool1 = 8.414. O ponto de contagem e o aceite do start e o ciclo em que done
//   sobe, como o resumo imprime.
//
//   Ocupacao: o banco confere a cada ciclo, do aceite do start ate o done,
//   que busy fica em 1 sem lacuna; em cada imagem ele tambem pulsa um start
//   (estavel por um ciclo, na borda de descida) com a conv1 ocupada, no ciclo
//   100, e exige que seja ignorado (a contagem de bytes e o pool1 bit a bit
//   reprovam um reinicio). A mensagem de resumo do teste de start espurio so
//   aparece se o teste passar; havendo erro, o resumo diz que ha divergencias.
//
//   Injecao de falha: compilar so rtl/conv_datapath.sv com -DINJECT_BUG ativa
//   a janela de pooling deslocada em 1 pista e o teste tem de reprovar. O
//   testbench instancia o caminho de dados com CONV1_ONLY = 1, que preserva o
//   recorte da conv1; o modo padrao (0) encadeia conv1 e conv2 e e verificado
//   por tb/tb_conv2.sv. As entradas lg_chk_en e lg_chk_addr ficam em 0 e a
//   fc3 nao participa deste recorte (FC3_EN = 1 no padrao, mas DENSE_ACT = 0).
// ============================================================================
`timescale 1ns/1ps

module tb_conv1;

    localparam int N_IMG      = 100;
    localparam int IMG_N      = 784;                 // 28 x 28
    localparam int P1_N       = 1176;                // 6 x 14 x 14
    localparam int N_TOTAL    = N_IMG * P1_N;        // 117.600
    localparam int CICLOS_REF = 8400;                // 336 grupos x 25 termos
    localparam int LIMITE     = 8800;                // limite para o done
    localparam int P1_BYTES   = 1176;

    // ---------------- DUT ----------------
    logic              clk = 1'b0;
    logic              rst_n;
    logic              start;
    logic              busy;
    logic              done;
    logic              conv_done;
    logic              img_we;
    logic [10:0]       img_addr;
    logic [7:0]        img_data;
    logic              chk_en;
    logic [2:0]        chk_map;
    logic [10:0]       chk_off;
    logic signed [7:0] chk_data;
    logic [31:0]       pool_writes;

    conv_datapath #(.CONV1_ONLY(1'b1)) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .start      (start),
        .busy       (busy),
        .done       (done),
        .conv_done  (conv_done),
        .layer      (),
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
    logic [7:0] esperado [0:N_TOTAL-1];              // 117.600

    // ---------------- contabilidade ----------------
    int erros            = 0;
    int verificacoes     = 0;
    int erros_reportados = 0;
    localparam int MAX_REPORT = 20;

    int relogio     = 0;
    int done_pulsos = 0;

    always_ff @(posedge clk) begin
        relogio <= relogio + 1;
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

    task automatic executa_imagem(output int ciclos, output int falhas_busy);
        bit pulso_ativo;
        pulso_ativo = 1'b0;
        @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        ciclos      = 0;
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
            // start espurio no meio da conv1: tem de ser ignorado. Se fosse
            // aceito, o controlador reiniciaria a sequencia e a contagem de
            // bytes e o pool1 reprovariam no fim da imagem.
            if (ciclos == 100) begin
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
                erro($sformatf("img: pulso de done com mais de 1 ciclo"));
        end
    endtask

    task automatic confere_pool1(input int n);
        logic [7:0] obt;
        int         div;
        div = 0;
        for (int k = 0; k < P1_N; k++) begin
            @(negedge clk);
            chk_en  = 1'b1;
            chk_map = 3'd1;                          // POOL1
            chk_off = k[10:0];
            repeat (2) @(posedge clk);               // latencia 2 do act_buf
            #1;
            obt = chk_data;
            verificacoes++;
            if (obt !== esperado[n*P1_N + k]) begin
                div++;
                erro($sformatf("img %0d pool1[%0d] (canal %0d linha %0d col %0d): esperado %02x, obtido %02x",
                     n, k, k/196, (k%196)/14, k%14,
                     esperado[n*P1_N + k], obt));
            end
        end
        @(negedge clk);
        chk_en = 1'b0;
        if (div != 0)
            $display("  imagem %0d: %0d de %0d valores do pool1 divergentes", n, div, P1_N);
    endtask

    // ---------------- fluxo principal ----------------
    int soma_ciclos = 0;
    int min_ciclos  = 1 << 30;
    int max_ciclos  = 0;
    int ciclos_todos[0:N_IMG-1];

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
        $readmemh("sim/vetores/pool1_ref.mem", esperado);

        if (^esperado[0] === 1'bx || ^esperado[N_TOTAL-1] === 1'bx) begin
            $display("FATAL: sim/vetores/pool1_ref.mem nao foi lido (rode make vetores-pool1)");
            $fatal(1);
        end

        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        $display("conv1 com 16 MACs, ordem adotada (hipotese 2): 336 grupos x 25 termos");

        for (int n = 0; n < N_IMG; n++) begin
            int ciclos;
            int dp0;
            int pw;
            int falhas_busy;

            carrega_imagem(n);
            dp0 = done_pulsos;
            executa_imagem(ciclos, falhas_busy);
            pw = pool_writes;

            verificacoes += 4;
            if (pw != P1_BYTES)
                erro($sformatf("img %0d: %0d bytes do pool1 gravados, esperado %0d",
                     n, pw, P1_BYTES));
            if ((done_pulsos - dp0) != 1)
                erro($sformatf("img %0d: %0d pulsos de done, esperado 1",
                     n, done_pulsos - dp0));
            if (ciclos > CICLOS_REF + 64)
                erro($sformatf("img %0d: %0d ciclos, muito acima dos %0d de leitura",
                     n, ciclos, CICLOS_REF));
            if (falhas_busy != 0)
                erro($sformatf("img %0d: busy caiu em %0d ciclos entre o start e o done",
                     n, falhas_busy));

            confere_pool1(n);

            ciclos_todos[n] = ciclos;
            soma_ciclos += ciclos;
            if (ciclos < min_ciclos) min_ciclos = ciclos;
            if (ciclos > max_ciclos) max_ciclos = ciclos;
        end

        $display("");
        $display("ciclos entre o start e o done, por imagem:");
        $display("  minimo: %0d | maximo: %0d | media: %0.2f | soma: %0d",
                 min_ciclos, max_ciclos, real'(soma_ciclos)/real'(N_IMG), soma_ciclos);
        $display("  leitura da conv1 na ordem adotada: %0d (336 grupos x 25 termos)", CICLOS_REF);
        $display("  6 canais x 28 linhas x 2 grupos x 25 termos = 8.400 ciclos");
        $display("  diferenca: %0d ciclos por imagem = 8 de latencia depois do ultimo",
                 (soma_ciclos/N_IMG) - CICLOS_REF);
        $display("  pedido (endereco, memoria, operandos, MAC e 4 da requantizacao) mais 6 do");
        $display("  escoamento dos ultimos bytes do pool1: 8.400 + 8 + 6 = 8.414");
        $display("  ponto de contagem: aceite do start e ciclo em que done sobe");
        $display("");
        if (erros == 0) begin
            $display("ocupacao: busy conferido a cada ciclo entre o start e o done,");
            $display("          sem lacuna, e start espurio (ciclo 100) ignorado em cada imagem");
        end else begin
            $display("ocupacao: busy conferido entre o start e o done; ha divergencias acima,");
            $display("          ver as mensagens por imagem nas linhas anteriores");
        end
        $display("");
        $display("pool1: %0d valores conferidos (%0d imagens x %0d bytes)",
                 N_TOTAL, N_IMG, P1_N);
        $display("Verificacoes: %0d | Erros: %0d", verificacoes, erros);
        if (erros == 0)
            $display(" *** TEST PASSED ***");
        else begin
            $display(" *** TEST FAILED (%0d erros) ***", erros);
            $fatal(1, "testbench detectou divergencia no pool1");
        end
        $finish;
    end

endmodule
