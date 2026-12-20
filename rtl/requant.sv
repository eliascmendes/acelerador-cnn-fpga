// ============================================================================
// requant.sv - Requantizacao INT8 com ReLU e saturacao, em quatro etapas
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 1;
//      pipeline de temporizacao, 19/12/2026, 50 MHz e depois 100 MHz)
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
//   Pipeline registrado em quatro etapas, com valid_out acompanhando valid_in
//   com latencia 4:
//     etapa 1  soma com o vies em 33 bits com sinal:
//              soma_r = acc + bias; o m0 da camada e registrado na mesma
//              borda em m0_r para acompanhar a soma;
//     etapa 2  produto da soma pelo M0 em duas metades registradas:
//              parc_lo_r = soma_r * m0_r[15:0] (metade baixa sem sinal) e
//              parc_hi_r = soma_r * m0_r[31:16] (metade alta com sinal);
//     etapa 3  recombinacao em 65 bits com o arredondamento:
//              prod_r = (parc_hi_r << 16) + parc_lo_r + 2^(SHIFT-1);
//     etapa 4  deslocamento aritmetico de SHIFT, ReLU e saturacao em 127;
//              y e valid_out registrados.
//   Os registradores de dado das etapas 1 a 3 (soma_r, m0_r, parc_lo_r,
//   parc_hi_r e prod_r) nao tem reset, para o Quartus usar os registradores
//   internos dos DSPs na multiplicacao; os sinalizadores de validade e o
//   registrador de saida y mantem o reset assincrono, ativo em nivel baixo.
//   O produto inteiro de 33 x 32 bits num unico ciclo tinha cerca de 12 ns no
//   Cyclone V, acima do periodo de 10 ns; por isso as duas metades.
//
// Aritmetica com sinal e extensao de sinal explicita em cada operando. A
// largura do produto inclui o vies: |acc| <= N x 127 x 127 e |bias| <= o
// maior vies da camada em mem/, portanto |acc + bias| cabe em 33 bits com
// sinal (o caso mais largo e a fc1, 400 x 127 x 127 + 481 = 6.452.081, que
// ocupa 23 bits de magnitude e 24 bits na representacao com sinal). M0 tem
// 31 bits de magnitude e 32 bits na representacao com sinal; o produto de
// 33 x 32 bits ocupa 65 bits com sinal, e o caso mais largo e o da fc1,
// 6.452.081 x 2.045.994.442 = 13.200.921.865.333.802, que ocupa 54 bits de
// magnitude e 55 bits na representacao com sinal. O deslocamento e
// aritmetico (>>>), que para valores negativos equivale ao piso da divisao
// por 2^SHIFT, igual ao floor_shift da referencia em C (sw/lenet5_int8.c).
// A soma de 2^(SHIFT-1) antes do deslocamento arredonda para o inteiro mais
// proximo. O limite inferior em 0 aplica a ReLU e o superior em 127 satura a
// faixa INT8.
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
//     -DINJECT_BUG tira a parcela 2^(SHIFT-1) na etapa 3, ou seja, TRUNCA em
//     vez de arredondar. E o erro classico de quem esquece o arredondamento
//     da requantizacao.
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

    // Soma em 33 bits e produto em 65 bits (33 x 32 com sinal).
    localparam int SOMA_W = ACC_W + 1;      // 33
    localparam int PROD_W = SOMA_W + 32;    // 65

    localparam logic signed [PROD_W-1:0] ARREDONDAMENTO =
        {{(PROD_W-1){1'b0}}, 1'b1} <<< (SHIFT - 1);
    localparam logic signed [PROD_W-1:0] QMAX = 127;

    // ---------------- etapa 1: soma com o vies em 33 bits --------------
    logic signed [SOMA_W-1:0] soma_c;
    logic signed [SOMA_W-1:0] soma_r;
    logic signed [31:0]       m0_r;
    logic                     valid_s1;

    assign soma_c = $signed({acc[ACC_W-1], acc}) + $signed({bias[31], bias});

    // Dado sem reset: registrador interno do DSP.
    always_ff @(posedge clk) begin
        soma_r <= soma_c;
        m0_r   <= m0;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            valid_s1 <= 1'b0;
        else
            valid_s1 <= valid_in;
    end

    // ---------------- etapa 2: produto pelo M0 em duas metades ----------
    // soma_r (33 bits) x 17 bits (metade baixa de m0 com zero a esquerda) e
    // soma_r x 16 bits (metade alta, com sinal).
    localparam int PARC_W = SOMA_W + 17;    // 50

    logic signed [PARC_W-1:0] parc_lo_r;
    logic signed [PARC_W-1:0] parc_hi_r;
    logic                     valid_s2;

    // Dado sem reset: registrador interno do DSP.
    always_ff @(posedge clk) begin
        parc_lo_r <= soma_r * $signed({1'b0, m0_r[15:0]});
        parc_hi_r <= soma_r * $signed(m0_r[31:16]);
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            valid_s2 <= 1'b0;
        else
            valid_s2 <= valid_s1;
    end

    // ---------------- etapa 3: recombina e arredonda --------------------
    logic signed [PROD_W-1:0] recombinado;
    logic signed [PROD_W-1:0] soma_arredondada;
    logic signed [PROD_W-1:0] prod_r;
    logic                     valid_s3;

    assign recombinado = ($signed({{(PROD_W-PARC_W){parc_hi_r[PARC_W-1]}}, parc_hi_r}) <<< 16)
                       + $signed({{(PROD_W-PARC_W){parc_lo_r[PARC_W-1]}}, parc_lo_r});

`ifdef INJECT_BUG
    // FALHA PROPOSITAL: sem a parcela 2^(SHIFT-1) a divisao trunca em vez de
    // arredondar, e as saidas ficam uma unidade menores na maioria dos casos.
    assign soma_arredondada = recombinado;
`else
    assign soma_arredondada = recombinado + ARREDONDAMENTO;
`endif

    always_ff @(posedge clk) begin
        prod_r <= soma_arredondada;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            valid_s3 <= 1'b0;
        else
            valid_s3 <= valid_s2;
    end

    // ---------------- etapa 4: desloca, ReLU e satura --------------------
    logic signed [PROD_W-1:0] deslocado;

    assign deslocado = prod_r >>> SHIFT;

    // ---------------- registrador de saida, com ReLU e saturacao --------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            y         <= 8'sd0;
            valid_out <= 1'b0;
        end else begin
            valid_out <= valid_s3;
            if (valid_s3) begin
                if (deslocado < $signed({PROD_W{1'b0}}))
                    y <= 8'sd0;                 // ReLU: negativos viram 0
                else if (deslocado > QMAX)
                    y <= 8'sd127;               // saturacao da faixa INT8
                else
                    y <= deslocado[7:0];
            end
        end
    end

endmodule
