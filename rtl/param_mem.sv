// ============================================================================
// param_mem.sv - Memoria somente de leitura dos parametros da LeNet-5 INT8
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.3, passo 1)
//
//   Pesos INT8 e vieses INT32 das cinco camadas (conv1, conv2, fc1, fc2, fc3)
//   em tres bancos de ROM, com leitura sincrona de 1 ciclo:
//
//     banco          largura   profundidade   conteudo
//     conv_w            8       2550          conv1 (150) + conv2 (2400) pesos
//     dense_w         128       4004          fc1 (3200) + fc2 (720) + fc3 (84)
//                                            palavras de 16 neuronios
//     bias             32        236          conv1 6 + conv2 16 + fc1 120 +
//                                            fc2 84 + fc3 10
//
//   Mapeamento base (a) da especificacao numerica:
//     Convolucoes: 1 peso de 8 bits por ciclo, entregue igual as 16 MACs.
//                  As 16 MACs calculam 16 pixels do MESMO canal; o peso e
//                  compartilhado. Ordem da ROM: [out][in][kh][kw], a mesma
//                  dos arquivos mem/<camada>_w.mem.
//     Camadas densas: 1 palavra de 128 bits por ciclo = 16 pesos de 8 bits,
//                  um por neuronio de saida do grupo, todos na MESMA entrada.
//                  Byte i da palavra (bits 8*i+7:8*i) = peso do neuronio
//                  16*grupo+i na entrada k. Neuronios alem da saida da camada
//                  ficam em 0 (fc1: 8 de 16 no ultimo grupo; fc2: 12 de 16;
//                  fc3: 6 de 16). Ordem: camada, grupo, k (k mais rapido).
//     Vies: 32 bits com sinal, um por canal (conv) ou neuronio (fc), na ordem
//                  de saida. Endereco relativo a camada (0 .. N-1).
//
//   Endereco: 'layer' escolhe a camada e 'addr_w'/'addr_b' sao RELATIVOS a ela.
//   A base de cada camada no banco e somada dentro do modulo (parametros
//   abaixo). Assim o controlador nao precisa conhecer o empacotamento.
//
// Interface (leitura sincrona: com endereco e re_* estaveis antes da borda de
//   subida, o registrador de saida e atualizado logo apos essa mesma borda):
//   layer  3'd0 conv1, 3'd1 conv2, 3'd2 fc1, 3'd3 fc2, 3'd4 fc3
//   addr_w ADDR_W bits, endereco do peso (ou da palavra densa) na camada
//   addr_b BIAS_ADDR_W bits, endereco do vies na camada
//   re_w   1 = le peso neste ciclo; re_b 1 = le vies neste ciclo
//   w_conv  peso de 8 bits com sinal (camadas convolucionais)
//   w_dense palavra de 128 bits com 16 pesos de 8 bits com sinal (FC)
//   bias    vies de 32 bits com sinal
//
// Premissas:
//   - mem/ e a fonte da verdade e NUNCA e alterado. Os arquivos lidos pelo
//     $readmemh sao derivados por scripts/gerar_init_param.py em rtl/init/.
//   - $readmemh em 'initial' inicializa a ROM; o restante e sintetizavel. A
//     intencao de projeto e que o Quartus infira blocos M10K (leitura
//     registrada, sem escrita), o que a sintese ainda precisa confirmar; a
//     simulacao verifica apenas o comportamento funcional.
//   - Sem reset nao haveria valor inicial nas saidas; rst_n assincrono, ativo
//     em nivel baixo, zera apenas os registradores de saida.
//   - Injecao de falha (somente para demonstrar o testbench): compilar com
//     -DINJECT_BUG desloca o endereco do banco de convolucao em 1, o classico
//     erro de enderecamento que troca um peso pelo vizinho.
// ============================================================================
`timescale 1ns/1ps

module param_mem #(
    parameter int N_MAC      = 16,      // pesos por palavra densa
    parameter int CONV1_DEPTH = 150,    // 6 * 1 * 5 * 5
    parameter int CONV2_DEPTH = 2400,   // 16 * 6 * 5 * 5
    parameter int FC1_IN     = 400,
    parameter int FC1_OUT    = 120,
    parameter int FC2_IN     = 120,
    parameter int FC2_OUT    = 84,
    parameter int FC3_IN     = 84,
    parameter int FC3_OUT    = 10,
    parameter int CONV1_BIAS = 6,
    parameter int CONV2_BIAS = 16
) (
    input  logic                        clk,
    input  logic                        rst_n,
    input  logic [2:0]                  layer,
    input  logic [11:0]                 addr_w,   // endereco relativo a camada
    input  logic [7:0]                  addr_b,   // endereco relativo a camada
    input  logic                        re_w,
    input  logic                        re_b,
    output logic signed [7:0]           w_conv,
    output logic signed [127:0]         w_dense,
    output logic signed [31:0]          bias
);

    // ---------------- codigos de camada ----------------
    localparam logic [2:0] LAYER_CONV1 = 3'd0;
    localparam logic [2:0] LAYER_CONV2 = 3'd1;
    localparam logic [2:0] LAYER_FC1   = 3'd2;
    localparam logic [2:0] LAYER_FC2   = 3'd3;
    localparam logic [2:0] LAYER_FC3   = 3'd4;

    // ---------------- profundidades e bases ----------------
    localparam int CONV_TOTAL = CONV1_DEPTH + CONV2_DEPTH;
    localparam int FC1_WORDS  = ((FC1_OUT + N_MAC - 1) / N_MAC) * FC1_IN;
    localparam int FC2_WORDS  = ((FC2_OUT + N_MAC - 1) / N_MAC) * FC2_IN;
    localparam int FC3_WORDS  = ((FC3_OUT + N_MAC - 1) / N_MAC) * FC3_IN;
    localparam int DENSE_TOTAL = FC1_WORDS + FC2_WORDS + FC3_WORDS;
    localparam int BIAS_TOTAL = CONV1_BIAS + CONV2_BIAS + FC1_OUT + FC2_OUT + FC3_OUT;

    localparam int BIAS_BASE_CONV2 = CONV1_BIAS;
    localparam int BIAS_BASE_FC1   = BIAS_BASE_CONV2 + CONV2_BIAS;
    localparam int BIAS_BASE_FC2   = BIAS_BASE_FC1 + FC1_OUT;
    localparam int BIAS_BASE_FC3   = BIAS_BASE_FC2 + FC2_OUT;

    localparam int DENSE_BASE_FC2 = FC1_WORDS;
    localparam int DENSE_BASE_FC3 = FC1_WORDS + FC2_WORDS;

    // ---------------- bancos de ROM ----------------
    logic [7:0]     conv_rom  [0:CONV_TOTAL-1];
    logic [127:0]   dense_rom [0:DENSE_TOTAL-1];
    logic [31:0]    bias_rom  [0:BIAS_TOTAL-1];

    initial begin
        $readmemh("rtl/init/param_conv_w.mem",  conv_rom);
        $readmemh("rtl/init/param_dense_w.mem", dense_rom);
        $readmemh("rtl/init/param_bias.mem",    bias_rom);
    end

    // ---------------- decodificacao de endereco ----------------
    logic             is_conv, is_dense;
    logic [11:0]      conv_idx, dense_idx;
    logic [7:0]       bias_idx;

    always_comb begin
        is_conv   = 1'b0;
        is_dense  = 1'b0;
        conv_idx  = 12'd0;
        dense_idx = 12'd0;
        bias_idx  = 8'd0;
        case (layer)
            LAYER_CONV1: begin
                is_conv  = 1'b1;
                conv_idx = addr_w;
                bias_idx = addr_b;
            end
            LAYER_CONV2: begin
                is_conv  = 1'b1;
                conv_idx = CONV1_DEPTH + addr_w;
                bias_idx = BIAS_BASE_CONV2 + addr_b;
            end
            LAYER_FC1: begin
                is_dense  = 1'b1;
                dense_idx = addr_w;
                bias_idx  = BIAS_BASE_FC1 + addr_b;
            end
            LAYER_FC2: begin
                is_dense  = 1'b1;
                dense_idx = DENSE_BASE_FC2 + addr_w;
                bias_idx  = BIAS_BASE_FC2 + addr_b;
            end
            LAYER_FC3: begin
                is_dense  = 1'b1;
                dense_idx = DENSE_BASE_FC3 + addr_w;
                bias_idx  = BIAS_BASE_FC3 + addr_b;
            end
            default: ;
        endcase

`ifdef INJECT_BUG
        // FALHA PROPOSITAL: um peso lido adiantado em 1 no banco de convolucao.
        conv_idx = (conv_idx == CONV_TOTAL - 1) ? 12'd0 : conv_idx + 12'd1;
`endif
    end

    // ---------------- leitura sincrona (1 ciclo) ----------------
    logic [7:0]   conv_q;
    logic [127:0] dense_q;
    logic [31:0]  bias_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            conv_q  <= '0;
            dense_q <= '0;
            bias_q  <= '0;
        end else begin
            if (re_w && is_conv)
                conv_q <= conv_rom[conv_idx];
            if (re_w && is_dense)
                dense_q <= dense_rom[dense_idx];
            if (re_b)
                bias_q <= bias_rom[bias_idx];
        end
    end

    assign w_conv  = $signed(conv_q);
    assign w_dense = $signed(dense_q);
    assign bias    = $signed(bias_q);

endmodule
