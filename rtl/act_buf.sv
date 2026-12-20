// ============================================================================
// act_buf.sv - Memoria de ativacoes INT8 da LeNet-5 (M2.3, passo 2)
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA
//
//   Guarda os mapas de ativacao em INT8 com sinal (complemento de dois) e os
//   logits da fc3 em INT32. O pooling 2x2 e fundido a convolucao: o mapa de
//   saida da conv1 e da conv2 nunca e gravado, e a memoria guarda somente a
//   imagem de entrada, pool1, pool2, fc1, fc2 e os logits.
//
//   Mapa de enderecos (byte a byte, 12 bits):
//
//     mapa        base    bytes   conteudo
//     IMG            0      784   28 x 28, ordem [lin][col] (a imagem crua)
//     POOL1        784    1 176   6 canais x 14 x 14
//     POOL2      1 960      400   16 canais x 5 x 5
//     FC1        2 360      120   120 neuronios
//     FC2        2 480       84   84 neuronios
//     ATIVACOES  2 564 bytes int8; os logits ficam em banco a parte
//     LOGITS    10 palavras de 32 bits = 40 bytes
//     Total: 2 564 + 40 = 2 604 bytes
//
//   Organizacao em bancos:
//     Os 2.564 bytes de ativacoes ficam em N_BANKS = 16 bancos de
//     BANK_DEPTH = 161 palavras de 8 bits: a palavra e o quociente
//     endereco / 16 e o banco e o resto endereco % 16. Cada banco e uma
//     instancia de act_bank (no fim deste arquivo), memoria de duas portas
//     (uma escrita e uma leitura registrada, SEM reset no registrador de
//     saida), que o Quartus mapeia em um bloco M10K. Com a memoria declarada
//     direto dentro do generate, o Quartus 25.1 Lite a mantinha em
//     registradores, sem aviso. A porta de 16 le uma posicao de cada banco: a
//     pista i le o endereco base + i, que cai no banco (base + i) mod 16.
//     Visto do banco b, o endereco e a palavra base / 16, ou a seguinte quando
//     b < base mod 16, o que dispensa um somador por pista no caminho do
//     endereco. A palavra de 128 bits e remontada na saida pela rotacao de
//     (base mod 16) posicoes e mascarada pelas pistas validas.
//     A porta de 1 byte le um banco so, escolhido pelo endereco % 16.
//     As portas rd1 e rd16 compartilham a unica porta de leitura de cada
//     banco: em rtl/conv_datapath.sv as duas nunca sao habilitadas no mesmo
//     ciclo (rd16 durante as convolucoes; rd1 nas camadas densas ou na
//     conferencia com o caminho ocioso, porque ctrl_dense so e armado em
//     conv_end, quando ctrl_conv ja esta ocioso). Se as duas forem
//     habilitadas no mesmo ciclo por engano, prevalece rd16.
//
//   Banda (especificacao numerica, secao "Banda de memoria"):
//     rd16  16 ativacoes de 8 bits por ciclo (128 bits), para as convolucoes,
//           lidas como uma faixa de 16 posicoes consecutivas de UMA linha de
//           um mapa. Posicoes fora do mapa ou no preenchimento devolvem 0.
//           A imagem e lida na visao 32 x 32 com 2 pixels de zeros em cada
//           borda: o preenchimento da conv1 e feito por ENDERECAMENTO aqui,
//           sem ocupar memoria e sem trabalho para o controlador.
//     rd1   uma ativacao de 8 bits por ciclo, para as camadas densas.
//     Os dois modos devolvem o mesmo byte para o mesmo endereco.
//
//   Leitura sincrona das ativacoes, latencia fixa de 2 ciclos (estagio de
//   endereco, para a temporizacao a 100 MHz): a primeira borda registra o
//   endereco ja calculado (base do mapa + linha x largura + coluna), as pistas
//   validas e a habilitacao; a segunda le os bancos, e a saida e atualizada
//   logo apos ela. Antes da segunda borda a saida ainda mantem o valor
//   anterior. Uma leitura pode ser pedida a cada ciclo. O banco de logits
//   continua com latencia de 1 ciclo. A saida de uma porta so e valida depois
//   da leitura habilitada dela (rd1_seen ou rd16_seen) e mantem o valor
//   enquanto nenhuma das duas portas ler os bancos. Como rd1 e rd16 compartilham a
//   porta de leitura de cada banco, uma leitura habilitada na outra porta
//   pode alterar a saida inativa: com a imagem 0 carregada, rd1 no
//   deslocamento 0 devolve 0; uma leitura seguinte so de rd16 na linha 10 e
//   coluna 18 le o byte 240 (valor 99) no banco 0 e rd1_data passa a 99 com
//   rd1_en = 0. O caminho de dados nao usa a saida inativa; para a porta
//   habilitada, o valor e sempre o da leitura dela naquela borda.
//   rst_n assincrono, ativo em nivel baixo, zera apenas os registradores de
//   contexto e os sinalizadores de saida (a memoria nao tem estado a redefinir;
//   o M10K inicia zerado na configuracao e o testbench escreve antes de ler).
//   O registrador de saida de cada banco nao tem reset, exigencia para a
//   inferencia de M10K; enquanto a porta nao leu nada depois do reset, o
//   sinalizador correspondente (rd1_seen, rd16_seen ou lg_seen) forca a saida
//   a zero, preservando o valor zero visto apos o reset. O banco de logits
//   fica em 10 palavras de 32 bits, com leitura registrada sem reset no
//   registrador de dado e a saida tambem forcada a zero por lg_seen.
//
// Premissas:
//   - mem/ e a fonte da verdade e NUNCA e alterado. A imagem de entrada vem
//     de mem/test_images.mem, aplicada na escrita pelo testbench e, no
//     sistema completo, pelo mecanismo de carga da M3.1.
//   - 16 MACs em paralelo, output-stationary e INT8 com sinal: nenhuma
//     decisao de arquitetura muda aqui.
//   - Cada linha de um mapa e lida em faixas de 16 posicoes. Nas linhas com
//     menos de 16 posicoes (pool1 tem 14, pool2 tem 5), as faixas que
//     atravessam a linha devolvem 0 nas posicoes alem da largura. A ordem das
//     saidas adotada e a hipotese 2, grupos alinhados a linha: na conv1 sao 2
//     grupos por linha (28/16 arredondado para cima) e na conv2 1 grupo por
//     linha (10/16 arredondado para cima), sem grupo que cruze linha; os
//     36 404 ciclos (728,08 us) da ordem adotada e os 28 154 do modelo base
//     da Secao 6.3 nao mudam. O detalhe esta em docs/buffers_ativacao.md.
//   - Os 16 bancos ocupam 16 blocos M10K; o banco de logits (10 x 32) pode
//     ficar em registradores. quartus/compilar.sh reprova a compilacao
//     (codigo 5) se o act_buf ficar com menos de 16 blocos. A conta esta em
//     docs/buffers_ativacao.md.
//   - Injecao de falha (somente para demonstrar o testbench): compilar com
//     -DINJECT_BUG usa preenchimento de 1 pixel em vez de 2 na leitura da
//     imagem, o classico erro de um a menos no deslocamento da borda.
// ============================================================================
`timescale 1ns/1ps

module act_buf #(
    parameter int IMG_H     = 28,
    parameter int IMG_W     = 28,
    parameter int PAD       = 2,
    parameter int P1_C      = 6,
    parameter int P1_H      = 14,
    parameter int P1_W      = 14,
    parameter int P2_C      = 16,
    parameter int P2_H      = 5,
    parameter int P2_W      = 5,
    parameter int FC1_N     = 120,
    parameter int FC2_N     = 84,
    parameter int LOGITS_N  = 10,
    parameter int N_LANES   = 16
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // escrita de ativacao: um byte por ciclo
    input  logic                    wr_en,
    input  logic [11:0]             wr_addr,
    input  logic [7:0]              wr_data,

    // leitura de 1 ativacao por ciclo (camadas densas)
    input  logic                    rd1_en,
    input  logic [2:0]              rd1_map,
    input  logic [10:0]             rd1_off,
    output logic signed [7:0]       rd1_data,

    // leitura de 16 ativacoes por ciclo (convolucoes)
    input  logic                    rd16_en,
    input  logic [2:0]              rd16_map,
    input  logic [6:0]              rd16_row,
    input  logic [6:0]              rd16_col,
    output logic signed [127:0]     rd16_data,

    // logits da fc3 em INT32
    input  logic                    lg_en,
    input  logic                    lg_we,
    input  logic [3:0]              lg_addr,
    input  logic signed [31:0]      lg_wdata,
    output logic signed [31:0]      lg_data
);

    // ---------------- geometria e mapa de enderecos ----------------
    localparam int IMG_N   = IMG_H * IMG_W;             // 784
    localparam int P1_N    = P1_C * P1_H * P1_W;        // 1176
    localparam int P2_N    = P2_C * P2_H * P2_W;        // 400
    localparam int PAD_H   = IMG_H + 2 * PAD;           // 32
    localparam int PAD_W   = IMG_W + 2 * PAD;           // 32

    localparam int IMG_BASE  = 0;
    localparam int P1_BASE   = IMG_BASE  + IMG_N;       // 784
    localparam int P2_BASE   = P1_BASE   + P1_N;        // 1960
    localparam int FC1_BASE  = P2_BASE   + P2_N;        // 2360
    localparam int FC2_BASE  = FC1_BASE  + FC1_N;       // 2480
    localparam int ACT_BYTES = FC2_BASE  + FC2_N;       // 2564

    localparam int LOGITS_BYTES = LOGITS_N * 4;         // 40

    // ---------------- bancos de ativacoes ----------------
    localparam int N_BANKS    = N_LANES;                          // 16
    localparam int BANK_DEPTH = (ACT_BYTES + N_BANKS - 1) / N_BANKS; // 161
    localparam int BANK_AW    = $clog2(BANK_DEPTH);               // 8

    // ---------------- codigos de mapa ----------------
    localparam logic [2:0] MAP_IMG   = 3'd0;
    localparam logic [2:0] MAP_POOL1 = 3'd1;
    localparam logic [2:0] MAP_POOL2 = 3'd2;
    localparam logic [2:0] MAP_FC1   = 3'd3;
    localparam logic [2:0] MAP_FC2   = 3'd4;

    // ---------------- funcoes de mapa ----------------
    function automatic int mapa_base(input int m);
        case (m)
            0:       mapa_base = IMG_BASE;
            1:       mapa_base = P1_BASE;
            2:       mapa_base = P2_BASE;
            3:       mapa_base = FC1_BASE;
            4:       mapa_base = FC2_BASE;
            default: mapa_base = 0;
        endcase
    endfunction

    function automatic int mapa_prof(input int m);
        case (m)
            0:       mapa_prof = IMG_N;
            1:       mapa_prof = P1_N;
            2:       mapa_prof = P2_N;
            3:       mapa_prof = FC1_N;
            4:       mapa_prof = FC2_N;
            default: mapa_prof = 0;
        endcase
    endfunction

    // Rotacao da palavra de 16 bytes: byte i da saida recebe o byte
    // (i + r) mod 16 da entrada, isto e, deslocamento a direita de r bytes
    // com a volta no topo.
    function automatic logic [127:0] rot_bytes(input logic [127:0] v,
                                               input logic [3:0]   r);
        logic [127:0] t;
        begin
            t = r[3] ? {v[63:0], v[127:64]} : v;
            t = r[2] ? {t[31:0], t[127:32]} : t;
            t = r[1] ? {t[15:0], t[127:16]} : t;
            t = r[0] ? {t[7:0],  t[127:8]}  : t;
            rot_bytes = t;
        end
    endfunction

    // ---------------- logits da fc3 ----------------
    logic [31:0] logits [0:LOGITS_N-1];
    logic [31:0] lg_q_raw;
    logic        lg_seen;

    // Inicializacao de simulacao do banco de logits (o M10K inicia zerado).
    initial begin : init_logits
        int k;
        for (k = 0; k < LOGITS_N; k++) logits[k] = 32'h0000_0000;
    end

    always_ff @(posedge clk) begin
        if (lg_en && lg_we)
            logits[lg_addr] <= lg_wdata;
    end

    always_ff @(posedge clk) begin
        if (lg_en && !lg_we)
            lg_q_raw <= logits[lg_addr];
    end

    assign lg_data = lg_seen ? $signed(lg_q_raw) : 32'sd0;

    // ---------------- escrita nas ativacoes ----------------
    logic [N_BANKS-1:0] bank_we;
    logic [BANK_AW-1:0] bank_waddr;

    // ---------------- leitura de 1 ativacao ----------------
    int           rd1_addr_i;
    logic         rd1_ok;

    always_comb begin
        rd1_addr_i = mapa_base(int'(rd1_map)) + int'(rd1_off);
        rd1_ok     = (int'(rd1_off) < mapa_prof(int'(rd1_map))) &&
                     (rd1_addr_i < ACT_BYTES);
    end

    // ---------------- leitura de 16 ativacoes ----------------
    logic [15:0] lane_ok;

    int          row_i_calc, col_i_calc;
    int          addr0_calc;
    int          i_lane_calc;

    always_comb begin : calc_lanes
        row_i_calc = int'(rd16_row);
        col_i_calc = int'(rd16_col);
        addr0_calc = 0;
        for (i_lane_calc = 0; i_lane_calc < N_LANES; i_lane_calc++) begin
            lane_ok[i_lane_calc]     = 1'b0;
        end
        case (rd16_map)
            MAP_IMG: begin
`ifdef INJECT_BUG
                // FALHA PROPOSITAL: preenchimento de 1 pixel (PAD-1) em
                // vez de 2. Desloca a imagem toda uma posicao para cima e
                // para a esquerda e troca zeros de borda por pixels.
                addr0_calc = IMG_BASE + (row_i_calc - (PAD-1)) * IMG_W
                           + (col_i_calc - (PAD-1));
                for (i_lane_calc = 0; i_lane_calc < N_LANES; i_lane_calc++) begin
                    if ((row_i_calc >= PAD-1) && (row_i_calc < PAD-1+IMG_H) &&
                        (col_i_calc + i_lane_calc >= PAD-1) &&
                        (col_i_calc + i_lane_calc < PAD-1+IMG_W)) begin
                        lane_ok[i_lane_calc]     = 1'b1;
                    end
                end
`else
                addr0_calc = IMG_BASE + (row_i_calc - PAD) * IMG_W
                           + (col_i_calc - PAD);
                for (i_lane_calc = 0; i_lane_calc < N_LANES; i_lane_calc++) begin
                    if ((row_i_calc >= PAD) && (row_i_calc < PAD+IMG_H) &&
                        (col_i_calc + i_lane_calc >= PAD) &&
                        (col_i_calc + i_lane_calc < PAD+IMG_W)) begin
                        lane_ok[i_lane_calc]     = 1'b1;
                    end
                end
`endif
            end
            MAP_POOL1: begin
                addr0_calc = P1_BASE + row_i_calc * P1_W + col_i_calc;
                for (i_lane_calc = 0; i_lane_calc < N_LANES; i_lane_calc++) begin
                    if ((row_i_calc < P1_C * P1_H) &&
                        (col_i_calc + i_lane_calc < P1_W)) begin
                        lane_ok[i_lane_calc]     = 1'b1;
                    end
                end
            end
            MAP_POOL2: begin
                addr0_calc = P2_BASE + row_i_calc * P2_W + col_i_calc;
                for (i_lane_calc = 0; i_lane_calc < N_LANES; i_lane_calc++) begin
                    if ((row_i_calc < P2_C * P2_H) &&
                        (col_i_calc + i_lane_calc < P2_W)) begin
                        lane_ok[i_lane_calc]     = 1'b1;
                    end
                end
            end
            MAP_FC1: begin
                addr0_calc = FC1_BASE + col_i_calc;
                for (i_lane_calc = 0; i_lane_calc < N_LANES; i_lane_calc++) begin
                    if ((row_i_calc == 0) && (col_i_calc + i_lane_calc < FC1_N)) begin
                        lane_ok[i_lane_calc]     = 1'b1;
                    end
                end
            end
            MAP_FC2: begin
                addr0_calc = FC2_BASE + col_i_calc;
                for (i_lane_calc = 0; i_lane_calc < N_LANES; i_lane_calc++) begin
                    if ((row_i_calc == 0) && (col_i_calc + i_lane_calc < FC2_N)) begin
                        lane_ok[i_lane_calc]     = 1'b1;
                    end
                end
            end
            default: ;
        endcase
    end

    // ---------------- estagio de endereco ----------------
    // O calculo do endereco (multiplicacao pela largura do mapa, somas e
    // comparacoes das 16 pistas) termina aqui; o controle dos bancos parte dos
    // registradores. A escrita nao passa por este estagio. Os registradores de
    // dado nao tem reset: so sao consumidos com re16_q ou re1_q em 1.
    logic        re16_q, re1_q;
    logic [11:0] addr0_q;            // endereco da pista 0 (ou faixa) do rd16
    logic [15:0] lane_ok_q;
    logic [11:0] rd1_addr_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            re16_q <= 1'b0;
            re1_q  <= 1'b0;
        end else begin
            re16_q <= rd16_en;
            re1_q  <= rd1_en && rd1_ok;
        end
    end

    always_ff @(posedge clk) begin
        if (rd16_en) begin
            addr0_q   <= addr0_calc[11:0];
            lane_ok_q <= lane_ok;
        end
        if (rd1_en && rd1_ok)
            rd1_addr_q <= rd1_addr_i[11:0];
    end

    logic [3:0]         rot16;       // endereco da pista 0 modulo 16
    logic [BANK_AW-1:0] word0;       // endereco da pista 0 dividido por 16

    assign rot16 = addr0_q[3:0];
    assign word0 = addr0_q[4 +: BANK_AW];

    // ---------------- controle dos bancos ----------------
    // Uma leitura por banco por ciclo: rd16 usa uma pista em cada banco ou
    // rd1 usa o banco do endereco. A escrita vai ao banco wr_addr % 16.
    logic [N_BANKS-1:0] bank_re;
    logic [BANK_AW-1:0] bank_raddr [0:N_BANKS-1];
    int                 bank_i_calc;
    int                 bank_lane_calc;

    always_comb begin : bank_ctl
        bank_waddr = wr_addr[4 +: BANK_AW];
        for (bank_i_calc = 0; bank_i_calc < N_BANKS; bank_i_calc++) begin
            // Pista calculada em todos os caminhos: sem valor padrao dentro
            // do if, o Quartus infere latch e recusa o always_comb (10166).
            bank_lane_calc = (bank_i_calc - int'(rot16)) & (N_BANKS - 1);
            bank_we[bank_i_calc] = wr_en && (int'(wr_addr) < ACT_BYTES) &&
                                   (int'(wr_addr[3:0]) == bank_i_calc);
            bank_raddr[bank_i_calc] = rd1_addr_q[4 +: BANK_AW];
            bank_re[bank_i_calc]    = 1'b0;
            if (re16_q) begin
                // A pista i le addr0 + i, no banco (addr0 + i) % 16. Para o
                // banco b, essa posicao e a palavra addr0/16, ou a seguinte
                // quando b fica antes de addr0 % 16 (a faixa deu a volta).
                bank_re[bank_i_calc]    = lane_ok_q[bank_lane_calc];
                bank_raddr[bank_i_calc] =
                    word0 + BANK_AW'(bank_i_calc < int'(rot16));
            end else if (re1_q &&
                         (int'(rd1_addr_q[3:0]) == bank_i_calc)) begin
                bank_re[bank_i_calc] = 1'b1;
            end
        end
    end

    // ---------------- bancos: 1 escrita + 1 leitura registrada, sem reset ---
    // O q de cada banco so e atualizado quando bank_re[gb] = 1. A saida de uma
    // porta so e valida depois da leitura habilitada dela; a saida inativa
    // pode mudar quando a outra porta le o mesmo banco (ver cabecalho).
    // Cada banco e uma instancia de act_bank (no fim deste arquivo): com a
    // memoria declarada direto dentro do generate, o Quartus 25.1 Lite a
    // manteve em registradores.
    logic [127:0] bank_vec;

    genvar gb;
    generate
        for (gb = 0; gb < N_BANKS; gb = gb + 1) begin : g_bank
            act_bank #(
                .DEPTH (BANK_DEPTH),
                .AW    (BANK_AW)
            ) u_bank (
                .clk   (clk),
                .we    (bank_we[gb]),
                .waddr (bank_waddr),
                .wdata (wr_data),
                .re    (bank_re[gb]),
                .raddr (bank_raddr[gb]),
                .q     (bank_vec[8*gb +: 8])
            );
        end
    endgenerate

    // ---------------- contexto das leituras e saidas ----------------
    logic [3:0]  rot_q;
    logic [15:0] ok_q;
    logic [3:0]  rd1_bank_q;
    logic        rd16_seen, rd1_seen;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rot_q      <= 4'd0;
            ok_q       <= 16'd0;
            rd1_bank_q <= 4'd0;
            rd16_seen  <= 1'b0;
            rd1_seen   <= 1'b0;
            lg_seen    <= 1'b0;
        end else begin
            if (re16_q) begin
                rot_q     <= rot16;
                ok_q      <= lane_ok_q;
                rd16_seen <= 1'b1;
            end
            if (re1_q) begin
                rd1_bank_q <= rd1_addr_q[3:0];
                rd1_seen   <= 1'b1;
            end
            if (lg_en && !lg_we)
                lg_seen <= 1'b1;
        end
    end

    // Rotacao e mascara da palavra de 16 bytes.
    logic [127:0] rd16_rot;
    int           i_mask_calc;
    always_comb begin : monta_rd16
        rd16_rot = rot_bytes(bank_vec, rot_q);
        for (i_mask_calc = 0; i_mask_calc < N_LANES; i_mask_calc++)
            if (!ok_q[i_mask_calc])
                rd16_rot[8*i_mask_calc +: 8] = 8'd0;
    end

    logic [7:0] rd1_bank_byte;
    assign rd1_bank_byte = bank_vec[8*int'(rd1_bank_q) +: 8];

    // A saida inativa nao e usada pelo caminho de dados: com rd1_en = 0,
    // rd1_data pode mudar se rd16 le o banco rd1_bank_q; com rd16_en = 0,
    // rd16_data pode mudar se rd1 le um dos bancos.
    assign rd1_data  = rd1_seen  ? $signed(rd1_bank_byte) : 8'sd0;
    assign rd16_data = rd16_seen ? $signed(rd16_rot)      : 128'sd0;

endmodule

// ----------------------------------------------------------------------------
// act_bank - um banco de ativacoes: memoria simples de duas portas (uma
// escrita e uma leitura registrada, sem reset), o modelo que o Quartus mapeia
// em um bloco M10K. q so muda quando re = 1.
// ----------------------------------------------------------------------------
module act_bank #(
    parameter int DEPTH = 161,
    parameter int AW    = 8
) (
    input  logic          clk,
    input  logic          we,
    input  logic [AW-1:0] waddr,
    input  logic [7:0]    wdata,
    input  logic          re,
    input  logic [AW-1:0] raddr,
    output logic [7:0]    q
);

    (* ramstyle = "M10K" *) logic [7:0] mem [0:DEPTH-1];

    always_ff @(posedge clk) begin
        if (we)
            mem[waddr] <= wdata;
    end

    always_ff @(posedge clk) begin
        if (re)
            q <= mem[raddr];
    end

endmodule
