// ============================================================================
// ctrl_dense.sv - Controlador das camadas densas fc1, fc2 e fc3 da LeNet-5
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.4, passo 4)
//
//   Gera, ciclo a ciclo, a sequencia de leitura das camadas densas: fc1
//   (120 saidas, K = 400 entradas), fc2 (84 saidas, K = 120 entradas) e fc3
//   (10 saidas, K = 84 entradas). Em cada ciclo entrega o endereco da palavra
//   de 16 pesos, uma ativacao pela porta rd1 e o pedido de um vies por ciclo
//   nos 16 primeiros termos do grupo. Os grupos nao atravessam camada: cada
//   grupo reune ate 16 neuronios de saida, na ordem de saida (grupo 0 =
//   neuronios 0..15, etc.), com as pistas que sobram desabilitadas no ultimo
//   grupo.
//
//   Contas:
//     fc1: ceil(120/16) = 8 grupos x 400 termos = 3.200 ciclos;
//          ultimo grupo com 8 de 16 pistas (neuronios 112..119);
//     fc2: ceil(84/16) = 6 grupos x 120 termos = 720 ciclos;
//          ultimo grupo com 4 de 16 pistas (neuronios 80..83; 12 pistas sem
//          neuronio);
//     fc3: ceil(10/16) = 1 grupo x 84 termos = 84 ciclos;
//          10 de 16 pistas com neuronio (10..15 sem neuronio).
//     Total: 3.200 + 720 + 84 = 4.004 ciclos de leitura, sem ciclo morto
//     entre as camadas (cada uma comeca no ciclo seguinte ao ultimo pedido da
//     anterior). Com FC3_EN = 0 o controlador encerra depois da fc2, nos
//     3.920 ciclos do passo 3 (recorte de tb/tb_fc12.sv).
//
//   Enderecos (relativos a camada, como param_mem e act_buf exigem):
//     addr_w = grupo * K + termo   -> palavra de 16 pesos (grupo x K + k),
//              gerado por um contador sequencial (zera a cada camada);
//     addr_b = grupo * 16 + termo  -> vies do neuronio, lido em um ciclo por
//              vies nos termos 0..15 do grupo (16 vieses do grupo);
//     rd1_map = 2 (POOL2) na fc1, 3 (FC1) na fc2, 4 (FC2) na fc3;
//     rd1_off = termo              -> ativacao k da camada (leitura sequencial).
//   O endereco do vies so e pedido para neuronios validos: no ultimo grupo da
//   fc1 (8 pecas, 8 pistas sem neuronio), da fc2 (4 pecas, 12 pistas sem
//   neuronio) e da fc3 (10 pecas, 6 pistas sem neuronio), re_b fica em 0 nos
//   termos que nao tem neuronio, e a leitura nao entra no vies da camada
//   seguinte.
//
//   Alinhamento com a latencia das memorias:
//     o controlador emite, no mesmo ciclo, o pedido (addr_w/re_w, addr_b/re_b,
//     rd1_en/map/off), o comando das MACs (mac_clr/mac_en) e o contexto do
//     grupo (layer, grp, term, lane_mask). O caminho de dados atrasa esse
//     comando por dois ciclos (estagios s0 e s1) ate os dados chegarem do
//     act_buf, como faz nas convolucoes.
//
// Interface:
//   start      pulso de 1 ciclo (ignorado se busy = 1)
//   busy       1 enquanto os 4.004 ciclos de leitura sao emitidos (3.920 com
//              FC3_EN = 0)
//   done       pulso de 1 ciclo no ciclo seguinte ao ultimo pedido; nesse
//              mesmo ciclo busy ja voltou a 0
//   layer      3 bits, codigo de camada de param_mem: 2 fc1, 3 fc2, 4 fc3
//   addr_w     12 bits, endereco relativo da palavra de pesos densos
//   re_w       1 = le a palavra de 16 pesos neste ciclo
//   addr_b     8 bits, endereco relativo do vies
//   re_b       1 = le o vies neste ciclo
//   rd1_en     1 = le uma ativacao neste ciclo
//   rd1_map    3 bits, mapa de act_buf: 2 POOL2, 3 FC1, 4 FC2
//   rd1_off    11 bits, deslocamento do neuronio de entrada (termo)
//   lane_mask  16 bits, pista i ativa = o neuronio grupo*16+i existe
//   grp        4 bits, grupo de 16 neuronios (0..7 na fc1, 0..5 na fc2, 0 na fc3)
//   term       9 bits, termo do produto escalar (0..399 na fc1, 0..119 na fc2,
//              0..83 na fc3)
//   mac_clr    1 = inicia uma nova soma (primeiro termo do grupo)
//   mac_en     1 = acumula neste ciclo
//
// Premissas:
//   - 16 MACs em paralelo, output-stationary e INT8 com sinal: nenhuma decisao
//     de arquitetura muda aqui.
//   - A fc1 so comeca depois de o pool2 estar completo no act_buf; a fc2
//     comeca no ciclo seguinte ao ultimo pedido da fc1, quando os valores
//     pedidos de fc1 ja estao gravados (a fc1 grava cada grupo logo ao fim do
//     seu ultimo termo, e a fc2 so alcanca o ultimo grupo da fc1 depois de
//     mais de cem ciclos de leitura).
//   - Nao ha pooling, escrita nem requantizacao neste modulo: o caminho de
//     dados faz a requantizacao e a gravacao nas camadas requantizadas; na
//     fc3 faz a soma do vies, a gravacao dos 10 logits no banco de logits do
//     act_buf e o argmax da classe prevista.
//   - Nao ha injecao de falha neste modulo; a falha injetada da etapa e a do
//     caminho de dados (rtl/conv_datapath.sv): no recorte do passo 3, troca o
//     M0 das densas; no modo completo com FC3_EN = 1, estende o vies da fc3
//     com zero.
// ============================================================================
`timescale 1ns/1ps

module ctrl_dense #(
    parameter int N_LANES = 16,
    parameter int FC1_IN  = 400,
    parameter int FC1_OUT = 120,
    parameter int FC2_IN  = 120,
    parameter int FC2_OUT = 84,
    parameter int FC3_IN  = 84,
    parameter int FC3_OUT = 10,
    parameter bit FC3_EN  = 1'b1
) (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              start,
    output logic              busy,
    output logic              done,
    output logic [2:0]        layer,
    output logic [11:0]       addr_w,
    output logic              re_w,
    output logic [7:0]        addr_b,
    output logic              re_b,
    output logic              rd1_en,
    output logic [2:0]        rd1_map,
    output logic [10:0]       rd1_off,
    output logic [N_LANES-1:0] lane_mask,
    output logic [3:0]        grp,
    output logic [8:0]        term,
    output logic              mac_clr,
    output logic              mac_en
);

    localparam int G1 = (FC1_OUT + N_LANES - 1) / N_LANES;   // 8 grupos
    localparam int G2 = (FC2_OUT + N_LANES - 1) / N_LANES;   // 6 grupos
    localparam int G3 = (FC3_OUT + N_LANES - 1) / N_LANES;   // 1 grupo

    localparam logic [2:0] LAYER_FC1 = 3'd2;
    localparam logic [2:0] LAYER_FC2 = 3'd3;
    localparam logic [2:0] LAYER_FC3 = 3'd4;
    localparam logic [2:0] MAP_POOL2 = 3'd2;
    localparam logic [2:0] MAP_FC1   = 3'd3;
    localparam logic [2:0] MAP_FC2   = 3'd4;

    typedef enum logic [0:0] {S_IDLE, S_RUN} estado_t;

    estado_t     estado;
    logic [1:0]  layer_r;          // 0 = fc1, 1 = fc2, 2 = fc3
    logic [3:0]  grp_r;
    logic [8:0]  term_r;
    logic        done_r;
    // Endereco da palavra de pesos na camada. Os pesos densos estao na ROM na
    // ordem (grupo, k), com k mais rapido, entao o endereco grupo * K + k e um
    // contador, sem multiplicador no caminho ate a ROM.
    logic [11:0] addr_r;

    int n_g, n_k, n_out;
    logic [2:0] layer_c, map_c;
    int pista_base;

    always_comb begin
        if (layer_r == 2'd0) begin
            n_g    = G1;
            n_k    = FC1_IN;
            n_out  = FC1_OUT;
            layer_c = LAYER_FC1;
            map_c  = MAP_POOL2;
        end else if (layer_r == 2'd1) begin
            n_g    = G2;
            n_k    = FC2_IN;
            n_out  = FC2_OUT;
            layer_c = LAYER_FC2;
            map_c  = MAP_FC1;
        end else begin
            n_g    = G3;
            n_k    = FC3_IN;
            n_out  = FC3_OUT;
            layer_c = LAYER_FC3;
            map_c  = MAP_FC2;
        end
        pista_base = int'(grp_r) * N_LANES;
    end

    assign busy    = (estado == S_RUN);
    assign done    = done_r;
    assign layer   = layer_c;
    assign addr_w  = addr_r;
    assign re_w    = busy;
    assign addr_b  = 8'(pista_base + int'(term_r));
    assign re_b    = busy && (term_r < 9'd16) && ((pista_base + int'(term_r)) < n_out);
    assign rd1_en  = busy;
    assign rd1_map = map_c;
    assign rd1_off = {2'b00, term_r};
    assign grp     = grp_r;
    assign term    = term_r;
    assign mac_clr = busy && (term_r == 9'd0);
    assign mac_en  = busy;

    always_comb begin
        for (int i = 0; i < N_LANES; i++)
            lane_mask[i] = busy && ((pista_base + i) < n_out);
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            estado  <= S_IDLE;
            layer_r <= 2'd0;
            grp_r   <= 4'd0;
            term_r  <= 9'd0;
            addr_r  <= 12'd0;
            done_r  <= 1'b0;
        end else begin
            done_r <= 1'b0;
            case (estado)
                S_IDLE: begin
                    if (start) begin
                        layer_r <= 2'd0;
                        grp_r   <= 4'd0;
                        term_r  <= 9'd0;
                        addr_r  <= 12'd0;
                        estado  <= S_RUN;
                    end
                end
                S_RUN: begin
                    addr_r <= addr_r + 12'd1;
                    if (int'(term_r) == n_k - 1) begin
                        term_r <= 9'd0;
                        if (int'(grp_r) == n_g - 1) begin
                            grp_r  <= 4'd0;
                            addr_r <= 12'd0;        // nova camada
                            if (layer_r == 2'd0)
                                layer_r <= 2'd1;
                            else if ((layer_r == 2'd1) && FC3_EN)
                                layer_r <= 2'd2;
                            else begin
                                done_r <= 1'b1;
                                estado <= S_IDLE;
                            end
                        end else begin
                            grp_r <= grp_r + 4'd1;
                        end
                    end else begin
                        term_r <= term_r + 9'd1;
                    end
                end
                default: estado <= S_IDLE;
            endcase
        end
    end

endmodule
