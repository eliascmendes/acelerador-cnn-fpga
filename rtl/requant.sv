// ============================================================================
// requant.sv - Requantizacao INT8 com ReLU e saturacao
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 1)
//
//   y = limitar( ((acc + bias) * M0 + 2^(SHIFT-1)) >>> SHIFT , 0 , 127 )
//
//   acc    acumulador do MAC (int32 com sinal), SEM o vies
//   bias   vies int32 com sinal do canal (convolucao) ou do neuronio (densa)
//   m0     multiplicador em ponto fixo, 31 bits de magnitude em porta de
//          32 bits com sinal (M0 < 2^31, sempre nao negativo)
//   SHIFT  deslocamento a direita; nas quatro camadas requantizadas da
//          LeNet-5 R = 40, porque o multiplicador real M = M0 / 2^R fica em
//          [2^-10, 2^-9) (mem/quant_params.json e docs/especificacao_numeros.md)
//
// Aritmetica em 64 bits com sinal e extensao de sinal explicita em cada
// operando. A largura do produto inclui o vies: |acc| <= N x 127 x 127 e
// |bias| <= o maior vies da camada em mem/. O caso mais largo e a fc1,
// (400 x 127 x 127 + 481) x 2.045.994.442 = 13.200.921.865.333.802, que ocupa
// 54 bits de magnitude e 55 bits na representacao com sinal; na conv1,
// (403.225 + 6.426) x 1.640.912.633 = 672.201.501.021.083, 50 bits de
// magnitude. M0 < 2^31, isto e, 31 bits de magnitude e 32 bits na
// representacao com sinal. Os 64 bits implementados comportam as quatro
// camadas requantizadas com folga. O deslocamento e aritmetico (>>>), que
// para valores negativos equivale ao piso da divisao por 2^SHIFT, igual ao
// floor_shift da referencia em C (sw/lenet5_int8.c). A soma de 2^(SHIFT-1)
// antes do deslocamento arredonda para o inteiro mais proximo. O limite
// inferior em 0 aplica a ReLU e o superior em 127 satura a faixa INT8.
//
// Saida registrada: valid_out acompanha valid_in um ciclo depois, o que deixa
// a requantizacao em um estagio proprio do caminho de dados.
//
// Premissas:
//   - m0 e uma ENTRADA de 32 bits com sinal, para que o mesmo multiplicador
//     seja reutilizado pela conv1 e pela conv2, que tem M0 diferente
//     (1.640.912.633 e 1.323.818.692, lidos de mem/quant_params.json). A
//     interface mudou na M2.4, passo 2: antes M0 era parametro do modulo e so
//     a conv1 era instanciada. O caminho de dados escolhe o M0 pelo layer do
//     grupo; o testbench continua injetando o M0 da conv1 na entrada.
//   - SHIFT e parametro (R = 40 nas quatro camadas requantizadas).
//   - O vies entra aqui, e nao no acumulador, para que o acumulador do MAC
//     comecasse em zero e o produto escalar fique inteiro dentro da MAC.
//   - Injecao de falha (somente para demonstrar o testbench): compilar com
//     -DINJECT_BUG tira a parcela 2^(SHIFT-1), ou seja, TRUNCA em vez de
//     arredondar. E o erro classico de quem esquece o arredondamento da
//     requantizacao.
// ============================================================================
`timescale 1ns/1ps

module requant #(
    parameter int ACC_W = 32,               // largura do acumulador
    parameter int SHIFT = 40                // deslocamento a direita
) (
    input  logic                  clk,
    input  logic                  rst_n,
    input  logic                  valid_in,
    input  logic signed [ACC_W-1:0] acc,
    input  logic signed [31:0]      bias,
    input  logic signed [31:0]      m0,     // M0 da camada: 31 bits de magnitude em porta de 32 bits com sinal
    output logic signed [7:0]       y,
    output logic                    valid_out
);

    localparam logic signed [63:0] ARREDONDAMENTO = 64'sd1 <<< (SHIFT - 1);
    localparam logic signed [63:0] QMAX           = 64'sd127;

    // ---------------- alargamento com sinal explicito ----------------
    logic signed [63:0] acc64, bias64, m064;
    logic signed [63:0] soma64, prod64, soma_arredondada, deslocado;

    assign acc64  = {{(64-ACC_W){acc[ACC_W-1]}}, acc};
    assign bias64 = {{32{bias[31]}}, bias};
    assign m064   = {{32{m0[31]}}, m0};

    assign soma64 = acc64 + bias64;
    assign prod64 = soma64 * m064;

`ifdef INJECT_BUG
    // FALHA PROPOSITAL: sem a parcela 2^(SHIFT-1) a divisao trunca em vez de
    // arredondar, e as saidas ficam uma unidade menores na maioria dos casos.
    assign soma_arredondada = prod64;
`else
    assign soma_arredondada = prod64 + ARREDONDAMENTO;
`endif

    assign deslocado = soma_arredondada >>> SHIFT;

    // ---------------- registrador de saida, com ReLU e saturacao --------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            y         <= 8'sd0;
            valid_out <= 1'b0;
        end else begin
            valid_out <= valid_in;
            if (valid_in) begin
                if (deslocado < 64'sd0)
                    y <= 8'sd0;                 // ReLU: negativos viram 0
                else if (deslocado > QMAX)
                    y <= 8'sd127;               // saturacao da faixa INT8
                else
                    y <= deslocado[7:0];
            end
        end
    end

endmodule
