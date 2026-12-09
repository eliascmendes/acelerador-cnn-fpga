// ============================================================================
// tb_mac_array16_top.sv - Verifica a cadeia e o mux da estimativa da M2.5.
// Cada borda usa os produtos do historico de entradas como referencia INT32.
// Seleciona as 16 saidas apos cada borda e exige zero divergencias.
// -DINJECT_BUG ativa a falha de sinal existente em cada mac_int8.
// ============================================================================
`timescale 1ns/1ps

module tb_mac_array16_top;
    localparam int NUM_MACS = 16;
    localparam int CICLOS = 40;
    logic clk = 0, rst_n = 1, en, clr;
    logic signed [7:0] a, b;
    logic [3:0] sel;
    logic signed [31:0] acc;

    int produtos [0:CICLOS-1];
    int somas [0:NUM_MACS-1];
    int verificacoes = 0, erros = 0;

    mac_array16_top dut (.*);

    initial begin
        for (int ciclo = 0; ciclo < CICLOS; ciclo++) begin
            rst_n = ciclo != 0;
            clr = ciclo == 18 || ciclo == 27;
            en = ciclo != 27 && ciclo != 30;
            a = 3 * ciclo - 62;
            b = 5 * ciclo - 90;
            produtos[ciclo] = rst_n ? int'(a) * int'(b) : 0;
            #1 clk = 1;
            #1;
            for (int i = 0; i < NUM_MACS; i++) begin
                if (!rst_n || clr)
                    somas[i] = 0;
                if (rst_n && en && ciclo > i)
                    somas[i] += produtos[ciclo-i-1];
                sel = i;
                #1;
                verificacoes++;
                if (acc !== somas[i]) begin
                    if (erros == 0)
                        $display("Primeira divergencia: ciclo=%0d sel=%0d esperado=%0d obtido=%0d",
                                 ciclo, sel, somas[i], acc);
                    erros++;
                end
            end
            clk = 0;
            #1;
        end
        $display("Verificacoes: %0d | Erros: %0d", verificacoes, erros);
        if (erros != 0)
            $fatal(1, "Divergencia no arranjo de MACs");
        $finish;
    end
endmodule
