// ============================================================================
// tb_mac_int8.sv - Testbench autoverificavel da MAC INT8 (meta M2.2)
//
// O DUT e comparado, A CADA CICLO, com um modelo de referencia comportamental
// (variavel `int` de 32 bits: soma com volta modulo 2^32, como o hardware).
//
// Fases:
//   1. Reset             - acc = 0 apos reset assincrono
//   2. Casos de canto    - extremos int8, clr no meio, en=0 segurando, reset
//                          assincrono no meio de uma soma
//   3. Aleatorio         - 20 000 ciclos com a, b, en, clr sorteados (seed fixa)
//   4. Estouro           - 420 000 acumulacoes cruzando +2^31 e -2^31
//   5. Dados reais       - camada fc3 da LeNet-5 INT8 treinada em PyTorch:
//                          10 neuronios x 84 MACs, comparados bit a bit com os
//                          acumuladores calculados pelo Python (mem/*.mem)
//
// Executar a partir da raiz do projeto (caminhos relativos para mem/):
//   iverilog -g2012 -o sim/mac.vvp rtl/mac_int8.sv tb/tb_mac_int8.sv
//   vvp sim/mac.vvp
// ============================================================================
`timescale 1ns/1ps

module tb_mac_int8;

    localparam int ACC_W      = 32;
    localparam int N_RANDOM   = 20000;
    localparam int N_OVF      = 140000;     // 140000 * 16384 > 2^31
    localparam int FC3_IN     = 84;
    localparam int FC3_OUT    = 10;
    localparam int MAX_REPORT = 10;         // desvios impressos em detalhe

    // ---------------- DUT ----------------
    logic                    clk = 1'b0;
    logic                    rst_n;
    logic                    en, clr;
    logic signed [7:0]       a, b;
    logic signed [ACC_W-1:0] acc;

    mac_int8 #(.ACC_W(ACC_W)) dut (
        .clk(clk), .rst_n(rst_n), .en(en), .clr(clr), .a(a), .b(b), .acc(acc)
    );

    always #5 clk = ~clk;                   // 100 MHz

    // ---------------- Modelo de referencia + placar ----------------
    int ref_acc;
    int cycle;
    int phase;
    int checks     [1:5];
    int errors     [1:5];
    int total_err;
    int seed;

    task automatic check(input string where);
        checks[phase]++;
        if (acc !== ref_acc) begin
            errors[phase]++;
            total_err++;
            if (total_err <= MAX_REPORT)
                $display("  [ERRO] fase %0d %s ciclo %0d: en=%0b clr=%0b a=%4d b=%4d | esperado=%0d obtido=%0d",
                         phase, where, cycle, en, clr, a, b, ref_acc, acc);
        end
    endtask

    // Aplica um ciclo de estimulo; o DUT amostra na borda de subida.
    task automatic step(input logic e, input logic c,
                        input logic signed [7:0] x, input logic signed [7:0] y);
        int xi, yi;
        en = e; clr = c; a = x; b = y;
        @(posedge clk);
        xi = x;                             // extensao de sinal para int
        yi = y;
        if (c)      ref_acc = e ? xi * yi : 0;
        else if (e) ref_acc = ref_acc + xi * yi;
        cycle++;
        #1;
        check("");
    endtask

    task automatic begin_phase(input int p, input string name);
        phase = p;
        $display("--- Fase %0d: %s", p, name);
    endtask

    task automatic end_phase();
        if (errors[phase] == 0)
            $display("    %0d verificacoes, %0d erros -> OK", checks[phase], errors[phase]);
        else
            $display("    %0d verificacoes, %0d erros -> FALHOU", checks[phase], errors[phase]);
    endtask

    // ---------------- Dados reais (fc3) ----------------
    logic [7:0]  fc3_w   [0:FC3_IN*FC3_OUT-1];
    logic [7:0]  fc3_x   [0:FC3_IN-1];
    logic [31:0] fc3_acc [0:FC3_OUT-1];

    // ---------------- Sequencia de teste ----------------
    initial begin : main
        int i, j, wraps;
        int prev;

        for (i = 1; i <= 5; i++) begin checks[i] = 0; errors[i] = 0; end
        total_err = 0; cycle = 0; seed = 32'h1CA_2026;
        en = 0; clr = 0; a = 0; b = 0;

        $display("==============================================================");
        $display(" tb_mac_int8 - MAC INT8 x INT8 -> acumulador %0d bits", ACC_W);
`ifdef INJECT_BUG
        $display(" ATENCAO: DUT compilado com INJECT_BUG (falha proposital)");
`endif
        $display("==============================================================");

        // ---- Fase 1: reset ----
        begin_phase(1, "reset");
        rst_n = 1'b0; ref_acc = 0;
        repeat (3) @(posedge clk);
        #1 check("reset");
        rst_n = 1'b1;
        step(0, 0, 0, 0);                   // sem en: deve continuar 0
        end_phase();

        // ---- Fase 2: casos de canto ----
        begin_phase(2, "casos de canto");
        step(1, 1, -128, -128);             //  16384 (maior produto)
        step(1, 0, -128,  127);             // -16256
        step(1, 0,  127,  127);             //  16129
        step(1, 0,  127, -128);
        step(1, 0,   -1,   -1);
        step(1, 0,    0,  -77);
        step(1, 0,  -77,    0);
        step(1, 0,    1, -128);
        step(1, 0, -128,    1);
        step(0, 0,  100,  100);             // en=0: mantem
        step(0, 0,  -50,   33);
        step(1, 1,   -3,    7);             // clr com en: reinicia com -21
        step(1, 0,   -5,   -5);
        step(0, 1,   99,   99);             // clr sem en: zera
        step(1, 0,  -128,  -1);
        step(1, 0,   64,   -2);
        // reset assincrono no meio de uma soma (entre bordas)
        step(1, 0,   90,   90);
        #2 rst_n = 1'b0;
        #1 ref_acc = 0; check("reset async");
        @(negedge clk) rst_n = 1'b1;
        step(1, 0,  -7,   11);
        end_phase();

        // ---- Fase 3: aleatorio ----
        begin_phase(3, "aleatorio (20 000 ciclos, seed fixa)");
        for (i = 0; i < N_RANDOM; i++)
            step(($random(seed) & 15) != 0,    // en  ~94%
                 ($random(seed) & 31) == 0,    // clr ~3%
                 $random(seed), $random(seed));
        end_phase();

        // ---- Fase 4: estouro do acumulador ----
        begin_phase(4, "estouro / volta em complemento de dois");
        wraps = 0;
        step(1, 1, -128, -128);
        for (i = 1; i < N_OVF; i++) begin
            prev = ref_acc;
            step(1, 0, -128, -128);         // sobe +16384 por ciclo
            if (prev > 0 && ref_acc < 0) wraps++;
        end
        for (i = 0; i < 2 * N_OVF; i++) begin
            prev = ref_acc;
            step(1, 0, -128, 127);          // desce -16256 por ciclo
            if (prev < 0 && ref_acc > 0) wraps++;
        end
        $display("    voltas observadas no modelo: %0d (esperado >= 2)", wraps);
        if (wraps < 2) begin errors[4]++; total_err++; end
        end_phase();

        // ---- Fase 5: dados reais da LeNet-5 (fc3) ----
        begin_phase(5, "dados reais: camada fc3 da LeNet-5 INT8 (Python)");
        $readmemh("mem/fc3_w.mem",      fc3_w);
        $readmemh("mem/tb_fc3_x.mem",   fc3_x);
        $readmemh("mem/tb_fc3_acc.mem", fc3_acc);
        if ((^fc3_w[FC3_IN*FC3_OUT-1] === 1'bx) || (^fc3_x[FC3_IN-1] === 1'bx) ||
            (^fc3_acc[FC3_OUT-1] === 1'bx))
            $fatal(1, "arquivos .mem nao encontrados - rode model/train_quant_lenet5.py e execute a partir da raiz");
        $display("    neuronio |   acc DUT  | acc Python | ok?");
        for (j = 0; j < FC3_OUT; j++) begin
            for (i = 0; i < FC3_IN; i++)
                step(1, (i == 0), fc3_x[i], fc3_w[j*FC3_IN + i]);
            // alem do modelo do TB, compara com o valor gerado pelo Python
            checks[5]++;
            if (acc !== $signed(fc3_acc[j])) begin
                errors[5]++; total_err++;
            end
            $display("       %2d    | %10d | %10d | %s", j, acc, $signed(fc3_acc[j]),
                     (acc === $signed(fc3_acc[j])) ? "sim" : "NAO");
        end
        end_phase();

        // ---- Resumo ----
        $display("==============================================================");
        for (i = 1; i <= 5; i++)
            $display(" fase %0d: %7d verificacoes  %6d erros", i, checks[i], errors[i]);
        $display(" total de ciclos simulados: %0d", cycle);
        if (total_err == 0) begin
            $display(" *** TEST PASSED ***");
            $display("==============================================================");
            $finish;
        end else begin
            $display(" *** TEST FAILED (%0d erros) ***", total_err);
            $display("==============================================================");
            $fatal(1, "testbench detectou divergencia entre DUT e modelo de referencia");
        end
    end

endmodule
