// ============================================================================
// mac_int8.sv - Unidade de Multiplicacao e Acumulacao (MAC) INT8
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.2)
//
//   acc <= acc + a * b        a, b : int8 com sinal (complemento de dois)
//                             acc  : ACC_W bits com sinal (padrao 32)
//
// Controle (amostrado na borda de subida de clk):
//   rst_n = 0          -> acc = 0 (reset assincrono, ativo em nivel baixo)
//   clr = 1, en = 1    -> acc <= a*b        (inicia uma nova soma)
//   clr = 1, en = 0    -> acc <= 0
//   clr = 0, en = 1    -> acc <= acc + a*b
//   clr = 0, en = 0    -> acc mantem o valor
//
// Latencia: 1 ciclo. O produto de 16 bits e estendido com sinal para ACC_W.
// Estouro: volta em complemento de dois (modulo 2^ACC_W). Na LeNet-5 o maior
// somatorio (fc1: 400 termos) fica em |acc| <= 400*127*127 ~ 6,5e6 << 2^31.
// A estrutura mult+soma registrada mapeia em um bloco DSP do Cyclone V.
//
// Injecao de falha (somente para demonstrar o testbench):
//   compile com -DINJECT_BUG -> b e estendido com ZERO em vez de sinal,
//   ou seja, tratado como sem sinal. Erro classico de sinal em RTL.
// ============================================================================
`timescale 1ns/1ps

module mac_int8 #(
    parameter int ACC_W = 32
) (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic                    en,
    input  logic                    clr,
    input  logic signed [7:0]       a,
    input  logic signed [7:0]       b,
    output logic signed [ACC_W-1:0] acc
);

    logic signed [15:0]      prod;
    logic signed [ACC_W-1:0] prod_ext;

`ifdef INJECT_BUG
    // FALHA PROPOSITAL: {1'b0, b} faz b valer 0..255 (sem sinal).
    assign prod = a * $signed({1'b0, b});
`else
    assign prod = a * b;                                  // signed x signed
`endif

    assign prod_ext = {{(ACC_W-16){prod[15]}}, prod};    // extensao de sinal

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            acc <= '0;
        else if (clr)
            acc <= en ? prod_ext : '0;
        else if (en)
            acc <= acc + prod_ext;
    end

endmodule
