// ============================================================================
// mac_array16_top.sv - Reconstituicao do ensaio de 16 MACs (previa da M2.5).
// O arquivo original foi perdido. Os numeros podem diferir dos de 06/11/2026.
// A cada borda de subida, um par INT8 entra na cadeia. A MAC i recebe o par
// registrado i+1 bordas antes. en e clr controlam as 16 MACs na mesma borda.
// rst_n zera cadeia e acumuladores de forma assincrona. sel escolhe qual dos
// 16 acumuladores INT32 aparece na saida combinacional. Relogio de 50 MHz.
//
// Correcao de 05/12/2026: o Quartus Prime 25.1 Lite rejeitava a forma
// "for (genvar i = 0; ...)" com o erro 10170. O laco virou um generate
// explicito com o genvar declarado fora, sem mudar a cadeia, as MACs, o mux,
// os parametros nem as portas. Ver docs/sintese_mac.md.
// ============================================================================
`timescale 1ns/1ps

module mac_array16_top (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               en,
    input  logic               clr,
    input  logic signed [7:0]  a, b,
    input  logic [3:0]         sel,
    output logic signed [31:0] acc
);
    localparam int NUM_MACS = 16;
    logic signed [7:0] a_reg [0:NUM_MACS-1], b_reg [0:NUM_MACS-1];
    logic signed [31:0] somas [0:NUM_MACS-1];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < NUM_MACS; i++) begin
                a_reg[i] <= '0;
                b_reg[i] <= '0;
            end
        end else begin
            a_reg[0] <= a;
            b_reg[0] <= b;
            for (int i = 1; i < NUM_MACS; i++) begin
                a_reg[i] <= a_reg[i-1];
                b_reg[i] <= b_reg[i-1];
            end
        end
    end

    genvar gi;
    generate
        for (gi = 0; gi < NUM_MACS; gi++) begin : g_mac
            mac_int8 u_mac (
                .clk(clk), .rst_n(rst_n), .en(en), .clr(clr),
                .a(a_reg[gi]), .b(b_reg[gi]), .acc(somas[gi])
            );
        end
    endgenerate

    assign acc = somas[sel];
endmodule
