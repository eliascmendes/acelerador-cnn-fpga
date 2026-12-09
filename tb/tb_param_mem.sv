// ============================================================================
// tb_param_mem.sv - Testbench autoverificavel da memoria de parametros (M2.3)
//
// Le os arquivos ORIGINAIS de mem/ com o seu proprio $readmemh (nao usa os
// derivados de rtl/init/) e percorre todos os enderecos das cinco camadas:
//
//   conv1  150 pesos + 6 vieses
//   conv2  2400 pesos + 16 vieses
//   fc1    48 000 pesos (3200 palavras de 128 bits, 8 de 16 neuronios no
//          ultimo grupo) + 120 vieses
//   fc2    10 080 pesos (720 palavras, 12 de 16) + 84 vieses
//   fc3    840 pesos (84 palavras, 10 de 16) + 10 vieses
//
// Cada valor entregue pela memoria e comparado com o esperado. As posicoes de
// preenchimento com zero (8*400 + 12*120 + 6*84 = 5144 bytes) sao conferidas
// e contadas em separado. A latencia de 1 ciclo e conferida em cada leitura de
// peso e de vies: no mesmo ciclo do endereco a saida ainda mantem o valor
// anterior, e logo apos a borda de subida que amostra o endereco surge o dado
// novo. Na retencao, os tres bancos sao lidos, as leituras sao desabilitadas e
// os enderecos passam a apontar dados diferentes; as saidas nao podem mudar.
//
// Executar a partir da raiz do projeto (caminhos relativos para mem/):
//   iverilog -g2012 -o sim/build/param_ok.vvp rtl/param_mem.sv tb/tb_param_mem.sv
//   vvp sim/build/param_ok.vvp
// Com -DINJECT_BUG o DUT desloca o endereco das convolucoes em 1 e o teste
// tem de reprovar com codigo de saida 1.
// ============================================================================
`timescale 1ns/1ps

module tb_param_mem;

    localparam int N_MAC   = 16;
    localparam int CONV1_W = 150;
    localparam int CONV2_W = 2400;
    localparam int FC1_IN  = 400;
    localparam int FC1_OUT = 120;
    localparam int FC2_IN  = 120;
    localparam int FC2_OUT = 84;
    localparam int FC3_IN  = 84;
    localparam int FC3_OUT = 10;
    localparam int CONV1_B = 6;
    localparam int CONV2_B = 16;

    localparam logic [2:0] LAYER_CONV1 = 3'd0;
    localparam logic [2:0] LAYER_CONV2 = 3'd1;
    localparam logic [2:0] LAYER_FC1   = 3'd2;
    localparam logic [2:0] LAYER_FC2   = 3'd3;
    localparam logic [2:0] LAYER_FC3   = 3'd4;

    localparam int MAX_REPORT = 10;

    // ---------------- DUT ----------------
    logic                clk = 1'b0;
    logic                rst_n;
    logic [2:0]          layer;
    logic [11:0]         addr_w;
    logic [7:0]          addr_b;
    logic                re_w, re_b;
    logic signed [7:0]   w_conv;
    logic signed [127:0] w_dense;
    logic signed [31:0]  bias;

    param_mem dut (
        .clk(clk), .rst_n(rst_n), .layer(layer),
        .addr_w(addr_w), .addr_b(addr_b), .re_w(re_w), .re_b(re_b),
        .w_conv(w_conv), .w_dense(w_dense), .bias(bias)
    );

    always #5 clk = ~clk;                   // 100 MHz (o periodo nao afeta a conta)

    // ---------------- referencia (arquivos originais de mem/) ----------------
    logic [7:0]  conv1_w [0:CONV1_W-1];
    logic [7:0]  conv2_w [0:CONV2_W-1];
    logic [7:0]  fc1_w   [0:FC1_IN*FC1_OUT-1];
    logic [7:0]  fc2_w   [0:FC2_IN*FC2_OUT-1];
    logic [7:0]  fc3_w   [0:FC3_IN*FC3_OUT-1];
    logic [31:0] conv1_b [0:CONV1_B-1];
    logic [31:0] conv2_b [0:CONV2_B-1];
    logic [31:0] fc1_b   [0:FC1_OUT-1];
    logic [31:0] fc2_b   [0:FC2_OUT-1];
    logic [31:0] fc3_b   [0:FC3_OUT-1];

    // ---------------- placar ----------------
    int checks_w [0:4];
    int errors_w [0:4];
    int checks_b [0:4];
    int errors_b [0:4];
    int checks_pad, errors_pad;
    int checks_lat, errors_lat;
    int checks_ret, errors_ret;
    int total_err;
    int checks_total_w, checks_total_b;
    int errors_total_w, errors_total_b;
    int cycles;

    logic signed [7:0]   conv_prev;
    logic signed [127:0] dense_prev;
    logic signed [31:0]  bias_prev;

    function automatic string nome_camada(input int li);
        case (li)
            0: return "conv1";
            1: return "conv2";
            2: return "fc1";
            3: return "fc2";
            default: return "fc3";
        endcase
    endfunction

    task automatic reportar(input string msg);
        total_err++;
        if (total_err <= MAX_REPORT) $display("  [ERRO] %s", msg);
    endtask

    // Aplica um endereco de peso no negedge; devolve no negedge seguinte, com
    // o dado ja registrado (1 ciclo de latencia).
    task automatic ler_peso(input logic [2:0] lay, input int a);
        @(negedge clk);
        conv_prev  = w_conv;
        dense_prev = w_dense;
        layer  = lay;
        addr_w = a[11:0];
        re_w   = 1'b1;
        re_b   = 1'b0;
        #1;                                  // mesmo ciclo: saida nao pode mudar
        checks_lat++;
`ifdef INJECT_BUG
        // bug proposital: o DUT pode ja ter mudado de valor; a checagem de
        // latencia continua valendo para o endereco (registro), nao para o dado
`endif
        if (w_conv !== conv_prev || w_dense !== dense_prev) begin
            errors_lat++;
            reportar($sformatf("latencia: saida mudou no mesmo ciclo (camada %s, end. %0d)",
                               nome_camada(lay), a));
        end
        @(posedge clk);
        @(negedge clk);
    endtask

    task automatic ler_vies(input logic [2:0] lay, input int a);
        @(negedge clk);
        bias_prev = bias;
        layer  = lay;
        addr_b = a[7:0];
        re_w   = 1'b0;
        re_b   = 1'b1;
        #1;                                  // mesmo ciclo: saida nao pode mudar
        checks_lat++;
        if (bias !== bias_prev) begin
            errors_lat++;
            reportar($sformatf("latencia: vies mudou no mesmo ciclo (camada %s, end. %0d)",
                               nome_camada(lay), a));
        end
        @(posedge clk);
        @(negedge clk);
    endtask

    task automatic conferir_conv(input int li, input int a, input logic [7:0] esperado);
        checks_w[li]++;
        checks_total_w++;
        if (w_conv !== $signed(esperado)) begin
            errors_w[li]++;
            errors_total_w++;
            reportar($sformatf("%s peso %0d: esperado %0d, obtido %0d",
                               nome_camada(li), a, $signed(esperado), w_conv));
        end
    endtask

    task automatic conferir_vies(input int li, input int a, input logic [31:0] esperado);
        checks_b[li]++;
        checks_total_b++;
        if (bias !== $signed(esperado)) begin
            errors_b[li]++;
            errors_total_b++;
            reportar($sformatf("%s vies %0d: esperado %0d, obtido %0d",
                               nome_camada(li), a, $signed(esperado), bias));
        end
    endtask

    // Palavra densa esperada de fc1: byte i = peso do neuronio 16*grupo+i na
    // entrada k, zero alem da saida da camada.
    function automatic logic [127:0] palavra_fc1(input int grupo, input int k);
        logic [127:0] p;
        int i, neuronio;
        p = '0;
        for (i = 0; i < N_MAC; i++) begin
            neuronio = grupo * N_MAC + i;
            if (neuronio < FC1_OUT)
                p[8*i +: 8] = fc1_w[neuronio * FC1_IN + k];
        end
        return p;
    endfunction

    // Percorre uma camada densa: para cada grupo de 16 neuronios e cada
    // entrada k, confere os 16 bytes da palavra.
    task automatic conferir_densa(input int li, input logic [2:0] lay,
                                  input int n_in, input int n_out);
        int grupo, k, i, neuronio, a;
        logic [7:0] esperado;
        for (grupo = 0; grupo < (n_out + N_MAC - 1) / N_MAC; grupo++) begin
            for (k = 0; k < n_in; k++) begin
                a = grupo * n_in + k;
                ler_peso(lay, a);
                for (i = 0; i < N_MAC; i++) begin
                    neuronio = grupo * N_MAC + i;
                    if (neuronio < n_out) begin
                        case (li)
                            2: esperado = fc1_w[neuronio * FC1_IN + k];
                            3: esperado = fc2_w[neuronio * FC2_IN + k];
                            default: esperado = fc3_w[neuronio * FC3_IN + k];
                        endcase
                        checks_w[li]++;
                        checks_total_w++;
                        if (w_dense[8*i +: 8] !== esperado) begin
                            errors_w[li]++;
                            errors_total_w++;
                            reportar($sformatf("%s neuronio %0d entrada %0d: esperado %0d, obtido %0d",
                                               nome_camada(li), neuronio, k,
                                               $signed(esperado), $signed(w_dense[8*i +: 8])));
                        end
                    end else begin
                        checks_pad++;
                        if (w_dense[8*i +: 8] !== 8'h00) begin
                            errors_pad++;
                            reportar($sformatf("%s preenchimento grupo %0d byte %0d: %02h",
                                               nome_camada(li), grupo, i, w_dense[8*i +: 8]));
                        end
                    end
                end
            end
        end
    endtask

    // ---------------- sequencia ----------------
    initial begin : main
        int i, grupo, k;
        logic signed [7:0]   conv_hold;
        logic signed [127:0] dense_hold;
        logic signed [31:0]  bias_hold;
        logic                falhou_estavel;

        for (i = 0; i < 5; i++) begin checks_w[i] = 0; errors_w[i] = 0; checks_b[i] = 0; errors_b[i] = 0; end
        checks_pad = 0; errors_pad = 0; checks_lat = 0; errors_lat = 0;
        checks_ret = 0; errors_ret = 0;
        checks_total_w = 0; checks_total_b = 0; total_err = 0; cycles = 0;
        errors_total_w = 0; errors_total_b = 0;

        rst_n = 1'b0; re_w = 1'b0; re_b = 1'b0; layer = LAYER_CONV1; addr_w = '0; addr_b = '0;

        $display("==============================================================");
        $display(" tb_param_mem - memoria de parametros da LeNet-5 INT8 (M2.3)");
`ifdef INJECT_BUG
        $display(" ATENCAO: DUT compilado com INJECT_BUG (falha proposital)");
`endif
        $display("==============================================================");

        // ---- carga das referencias originais ----
        $readmemh("mem/conv1_w.mem", conv1_w);
        $readmemh("mem/conv2_w.mem", conv2_w);
        $readmemh("mem/fc1_w.mem",   fc1_w);
        $readmemh("mem/fc2_w.mem",   fc2_w);
        $readmemh("mem/fc3_w.mem",   fc3_w);
        $readmemh("mem/conv1_b.mem", conv1_b);
        $readmemh("mem/conv2_b.mem", conv2_b);
        $readmemh("mem/fc1_b.mem",   fc1_b);
        $readmemh("mem/fc2_b.mem",   fc2_b);
        $readmemh("mem/fc3_b.mem",   fc3_b);
        if ((^conv1_w[CONV1_W-1] === 1'bx) || (^conv2_w[CONV2_W-1] === 1'bx) ||
            (^fc1_w[FC1_IN*FC1_OUT-1] === 1'bx) || (^fc2_w[FC2_IN*FC2_OUT-1] === 1'bx) ||
            (^fc3_w[FC3_IN*FC3_OUT-1] === 1'bx) || (^conv1_b[CONV1_B-1] === 1'bx) ||
            (^conv2_b[CONV2_B-1] === 1'bx) || (^fc1_b[FC1_OUT-1] === 1'bx) ||
            (^fc2_b[FC2_OUT-1] === 1'bx) || (^fc3_b[FC3_OUT-1] === 1'bx))
            $fatal(1, "arquivos de mem/ nao encontrados: execute a partir da raiz do repositorio");

        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        // ---- conv1: pesos e vieses ----
        for (i = 0; i < CONV1_W; i++) begin
            ler_peso(LAYER_CONV1, i);
            conferir_conv(0, i, conv1_w[i]);
        end
        for (i = 0; i < CONV1_B; i++) begin
            ler_vies(LAYER_CONV1, i);
            conferir_vies(0, i, conv1_b[i]);
        end

        // ---- conv2: pesos e vieses ----
        for (i = 0; i < CONV2_W; i++) begin
            ler_peso(LAYER_CONV2, i);
            conferir_conv(1, i, conv2_w[i]);
        end
        for (i = 0; i < CONV2_B; i++) begin
            ler_vies(LAYER_CONV2, i);
            conferir_vies(1, i, conv2_b[i]);
        end

        // ---- fc1, fc2, fc3: palavras de 128 bits e vieses ----
        conferir_densa(2, LAYER_FC1, FC1_IN, FC1_OUT);
        for (i = 0; i < FC1_OUT; i++) begin
            ler_vies(LAYER_FC1, i);
            conferir_vies(2, i, fc1_b[i]);
        end
        conferir_densa(3, LAYER_FC2, FC2_IN, FC2_OUT);
        for (i = 0; i < FC2_OUT; i++) begin
            ler_vies(LAYER_FC2, i);
            conferir_vies(3, i, fc2_b[i]);
        end
        conferir_densa(4, LAYER_FC3, FC3_IN, FC3_OUT);
        for (i = 0; i < FC3_OUT; i++) begin
            ler_vies(LAYER_FC3, i);
            conferir_vies(4, i, fc3_b[i]);
        end

        // ---- retencao: com re = 0, as saidas nao mudam mesmo quando o endereco
        //      passa a selecionar um dado de conteudo diferente ----
        // Por banco: (1) le um dado e guarda as tres saidas; (2) desabilita as
        // leituras e troca o endereco, conferindo a estabilidade no mesmo ciclo
        // e depois de 1 e 2 bordas de subida; (3) reabilita a leitura e confirma
        // que o endereco novo entrega o outro dado, o que prova que a troca de
        // endereco nao era inofensiva.
        falhou_estavel = 1'b0;

        // banco convolucional: conv1, enderecos 0 e 1
        @(negedge clk);
        layer = LAYER_CONV1; addr_w = 12'd0; addr_b = 8'd0;
        re_w = 1'b1; re_b = 1'b0;
        @(posedge clk); @(negedge clk);
        conv_hold = w_conv; dense_hold = w_dense; bias_hold = bias;
        @(negedge clk);
        re_w = 1'b0;
        addr_w = 12'd1;
        #1;
        if (w_conv !== conv_hold || w_dense !== dense_hold || bias !== bias_hold)
            falhou_estavel = 1'b1;
        repeat (2) begin
            @(posedge clk); @(negedge clk);
            if (w_conv !== conv_hold || w_dense !== dense_hold || bias !== bias_hold)
                falhou_estavel = 1'b1;
        end
        checks_ret++;
        if (falhou_estavel) begin
            errors_ret++;
            reportar("retencao (conv): saida mudou com re_w = 0 e outro peso no endereco");
        end
        @(negedge clk);
        re_w = 1'b1;
        @(posedge clk); @(negedge clk);
        checks_ret++;
        if ((w_conv !== $signed(conv1_w[1])) || (w_conv === conv_hold)) begin
            errors_ret++;
            reportar($sformatf("retencao (conv): endereco 1 deveria entregar %0d, diferente do retido %0d; obtido %0d",
                               $signed(conv1_w[1]), conv_hold, w_conv));
        end

        // banco denso: fc1, enderecos 0 e 1 (grupo 0, entradas 0 e 1)
        @(negedge clk);
        layer = LAYER_FC1; addr_w = 12'd0;
        re_w = 1'b1; re_b = 1'b0;
        @(posedge clk); @(negedge clk);
        conv_hold = w_conv; dense_hold = w_dense; bias_hold = bias;
        @(negedge clk);
        re_w = 1'b0;
        addr_w = 12'd1;
        falhou_estavel = 1'b0;
        #1;
        if (w_conv !== conv_hold || w_dense !== dense_hold || bias !== bias_hold)
            falhou_estavel = 1'b1;
        repeat (2) begin
            @(posedge clk); @(negedge clk);
            if (w_conv !== conv_hold || w_dense !== dense_hold || bias !== bias_hold)
                falhou_estavel = 1'b1;
        end
        checks_ret++;
        if (falhou_estavel) begin
            errors_ret++;
            reportar("retencao (denso): saida mudou com re_w = 0 e outra palavra no endereco");
        end
        @(negedge clk);
        re_w = 1'b1;
        @(posedge clk); @(negedge clk);
        checks_ret++;
        if ((w_dense !== $signed(palavra_fc1(0, 1))) || (w_dense === dense_hold)) begin
            errors_ret++;
            reportar("retencao (denso): endereco 1 deveria entregar outra palavra de fc1");
        end

        // banco de vieses: conv1, enderecos 0 e 1
        @(negedge clk);
        layer = LAYER_CONV1; addr_w = 12'd0; addr_b = 8'd0;
        re_w = 1'b0; re_b = 1'b1;
        @(posedge clk); @(negedge clk);
        conv_hold = w_conv; dense_hold = w_dense; bias_hold = bias;
        @(negedge clk);
        re_b = 1'b0;
        addr_b = 8'd1;
        falhou_estavel = 1'b0;
        #1;
        if (w_conv !== conv_hold || w_dense !== dense_hold || bias !== bias_hold)
            falhou_estavel = 1'b1;
        repeat (2) begin
            @(posedge clk); @(negedge clk);
            if (w_conv !== conv_hold || w_dense !== dense_hold || bias !== bias_hold)
                falhou_estavel = 1'b1;
        end
        checks_ret++;
        if (falhou_estavel) begin
            errors_ret++;
            reportar("retencao (vies): saida mudou com re_b = 0 e outro vies no endereco");
        end
        @(negedge clk);
        re_b = 1'b1;
        @(posedge clk); @(negedge clk);
        checks_ret++;
        if ((bias !== $signed(conv1_b[1])) || (bias === bias_hold)) begin
            errors_ret++;
            reportar("retencao (vies): endereco 1 deveria entregar outro vies de conv1");
        end

        cycles = $time / 10;

        // ---- resumo ----
        $display(" camada | %8s | %5s | %7s | %5s", "pesos", "erros", "vieses", "erros");
        for (i = 0; i < 5; i++)
            $display(" %-6s | %8d | %5d | %7d | %5d", nome_camada(i),
                     checks_w[i], errors_w[i], checks_b[i], errors_b[i]);
        $display("--------------------------------------------------------------");
        $display(" preenchimento (zeros): %0d verificacoes, %0d erros", checks_pad, errors_pad);
        $display(" latencia de 1 ciclo:  %0d verificacoes, %0d erros", checks_lat, errors_lat);
        $display(" retencao (re = 0):    %0d verificacoes, %0d erros", checks_ret, errors_ret);
        $display(" total pesos:  %0d verificacoes, %0d erros", checks_total_w, errors_total_w);
        $display(" total vieses: %0d verificacoes, %0d erros", checks_total_b, errors_total_b);
        $display(" ciclos simulados: %0d", cycles);
        if (total_err == 0) begin
            $display(" *** TEST PASSED (%0d verificacoes, 0 erros) ***", checks_total_w + checks_total_b);
            $display("==============================================================");
            $finish;
        end else begin
            $display(" *** TEST FAILED (%0d erros) ***", total_err);
            $display("==============================================================");
            $fatal(1, "testbench detectou divergencia entre a memoria e mem/");
        end
    end

endmodule
