// ============================================================================
// tb_requant.sv - Testbench autoverificavel da requantizacao
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 1;
//      pipeline de temporizacao, 19/12/2026, 50 MHz e depois 100 MHz)
//
//   Le sim/vetores/requant_conv1.mem (gerado por scripts/gerar_vetores_requant.py)
//   e aplica um caso por ciclo ao DUT, com os parametros da conv1
//   (M0 = 1.640.912.633, SHIFT = 40, lidos de mem/quant_params.json pelo
//   gerador). Cada linha do arquivo e uma palavra de 72 bits:
//
//     bits 71:40  acc    (int32, complemento de dois)
//     bits 39:8   bias   (int32, complemento de dois)
//     bits  7:0   y      esperado (0..127 depois da ReLU)
//
//   Confere, por caso: a saida y e o pulso valid_out, que tem de sair quatro
//   ciclos depois de valid_in (a requantizacao tem quatro etapas registradas:
//   soma em 33 bits, produto em duas metades, recombinacao com arredondamento
//   e deslocamento/ReLU/saturacao). O caso n e conferido na iteracao n+3,
//   depois da quarta borda de subida contada a partir da que amostra a entrada.
//   Depois da tabela, confere que y fica retido e que valid_out fica em 0
//   quando o pipeline esvazia.
//
//   Injecao de falha: com -DINJECT_BUG o RTL trunca em vez de arredondar, e o
//   teste tem de reprovar.
// ============================================================================
`timescale 1ns/1ps

module tb_requant;

    localparam int N_CASOS   = 1585;              // casos do gerador (semente fixa)
    localparam int M0_CONV1  = 1640912633;
    localparam int SHIFT     = 40;

    logic               clk = 1'b0;
    logic               rst_n;
    logic               valid_in;
    logic signed [31:0] acc;
    logic signed [31:0] bias;
    logic signed [31:0] m0;
    logic signed [7:0]  y;
    logic               valid_out;

    requant #(
        .ACC_W(32),
        .SHIFT(SHIFT)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .valid_in (valid_in),
        .acc      (acc),
        .bias     (bias),
        .m0       (m0),
        .y        (y),
        .valid_out(valid_out)
    );

    always #10 clk = ~clk;

    logic [71:0] casos [0:N_CASOS-1];

    int erros            = 0;
    int verificacoes     = 0;
    int erros_reportados = 0;
    localparam int MAX_REPORT = 20;

    task automatic erro(input string msg);
        erros++;
        if (erros_reportados < MAX_REPORT) begin
            $display("DIVERGENCIA: %s", msg);
            erros_reportados++;
        end
    endtask

    initial begin
        rst_n    = 1'b0;
        valid_in = 1'b0;
        acc      = 32'sd0;
        bias     = 32'sd0;
        m0       = 32'sd1640912633;

        $readmemh("sim/vetores/requant_conv1.mem", casos);
        if (^casos[0] === 1'bx || ^casos[N_CASOS-1] === 1'bx) begin
            $display("FATAL: sim/vetores/requant_conv1.mem ausente ou incompleto (rode make vetores-requant)");
            $fatal(1);
        end

        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        // N casos aplicados em ciclos seguidos e mais 3 ciclos de esvaziamento
        // do pipeline; o caso n sai na iteracao n+3 (latencia 4).
        for (int n = 0; n < N_CASOS + 3; n++) begin
            @(negedge clk);
            if (n < N_CASOS) begin
                valid_in = 1'b1;
                acc      = $signed(casos[n][71:40]);
                bias     = $signed(casos[n][39:8]);
            end else begin
                valid_in = 1'b0;
            end
            @(posedge clk);
            #1;
            if (n >= 3) begin
                verificacoes += 2;
                if (y !== $signed(casos[n-3][7:0]))
                    erro($sformatf("caso %0d (acc=%0d bias=%0d): esperado %0d, obtido %0d",
                         n-3, $signed(casos[n-3][71:40]), $signed(casos[n-3][39:8]),
                         $signed(casos[n-3][7:0]), y));
                if (valid_out !== 1'b1)
                    erro($sformatf("caso %0d: valid_out = %b, esperado 1", n-3, valid_out));
            end
        end

        // sem valid_in, o pipeline esvazia: a saida fica retida e valid_out cai
        @(negedge clk);
        valid_in = 1'b0;
        @(posedge clk);
        #1;
        verificacoes += 2;
        if (valid_out !== 1'b0)
            erro($sformatf("sem valid_in: valid_out = %b, esperado 0", valid_out));
        if (y !== $signed(casos[N_CASOS-1][7:0]))
            erro($sformatf("sem valid_in: y = %0d, esperado o valor retido %0d",
                 y, $signed(casos[N_CASOS-1][7:0])));

        $display("");
        $display("requantizacao da conv1: M0 = %0d, SHIFT = %0d", M0_CONV1, SHIFT);
        $display("casos aplicados: %0d", N_CASOS);
        $display("latencia de valid_out: 4 ciclos (quatro etapas registradas)");
        $display("Verificacoes: %0d | Erros: %0d", verificacoes, erros);
        if (erros == 0)
            $display(" *** TEST PASSED ***");
        else begin
            $display(" *** TEST FAILED (%0d erros) ***", erros);
            $fatal(1);
        end
        $finish;
    end

endmodule
