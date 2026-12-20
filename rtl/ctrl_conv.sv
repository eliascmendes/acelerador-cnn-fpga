// ============================================================================
// ctrl_conv.sv - Controlador das convolucoes da LeNet-5, ordem alinhada a linha
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.3, passo 3)
//
//   Gera, ciclo a ciclo, a sequencia de leitura dos pesos e das ativacoes da
//   conv1 (8.400 ciclos) e, em seguida, da conv2 (24.000 ciclos), com um pulso
//   de inicio na entrada e um pulso de fim na saida. A ordem adotada e a
//   hipotese 2 de docs/buffers_ativacao.md: grupos de 16 saidas alinhados a
//   linha, ceil(largura/16) grupos por linha de saida, com as pistas que sobram
//   desabilitadas. Nenhum grupo atravessa linha e cada termo do kernel custa
//   exatamente um ciclo de leitura.
//
//   Contas (as mesmas de scripts/cronograma_saidas.py, hipotese 2):
//     conv1: ceil(28/16) = 2 grupos/linha; 6 x 28 x 2 = 336 grupos de 25
//            termos -> 336 x 25 = 8.400 ciclos
//     conv2: ceil(10/16) = 1 grupo/linha; 16 x 10 x 1 = 160 grupos de 150
//            termos -> 160 x 150 = 24.000 ciclos
//     total = 8.400 + 24.000 = 32.400 ciclos (648,00 us a 50 MHz)
//
//   Para cada grupo, o termo t do produto escalar fixa o canal de entrada, o
//   deslocamento vertical ky e o horizontal kx do kernel 5 x 5, na ordem
//   [in][kh][kw] dos arquivos mem/. O peso e o mesmo para as 16 MACs (as 16
//   saidas do grupo sao do mesmo canal de saida):
//     addr_w = canal_de_saida * K + t, RELATIVO a camada, com K = 25 termos na
//     conv1 e 150 na conv2. O filtro do canal de saida c comeca no endereco
//     c * K, como a ordem [out][in][kh][kw] de mem/ exige. O absoluto no banco
//     conv_w de param_mem e addr_w (conv1, base 0) ou 150 + addr_w (conv2).
//   A porta de 16 do act_buf serve 16 posicoes consecutivas de uma linha: a
//   pista i le a posicao col + i, entao col = borda esquerda do grupo + kx.
//     conv1 le o mapa IMG na visao 32 x 32 (o preenchimento e do act_buf):
//     linha = r + ky, col = g*16 + kx;
//     conv2 le o mapa POOL1: linha = canal*14 + r + ky, col = g*16 + kx.
//
// Contexto do grupo (acrescimo da M2.4, passo 1): alem dos pedidos, o modulo
// expoe o canal de saida, a linha de saida, o grupo dentro da linha e o termo
// do produto escalar do ciclo corrente (ch, row, grp, term). Sao apenas
// copias dos contadores internos, sem funcao nova e sem mexer em nenhuma saida
// ja verificada; o caminho de dados precisa delas para enderecar o pooling e a
// escrita das ativacoes. O parametro CONV1_ONLY, por padrao 0, encerra a
// sequencia no fim da conv1 em vez de seguir para a conv2; o valor padrao
// mantem o comportamento dos 32.400 ciclos ja verificado.
//
// Interface:
//   start      pulso de 1 ciclo (ignorado se busy = 1) que inicia a sequencia
//   busy       1 enquanto os 32.400 ciclos de leitura sao emitidos
//   done       pulso de 1 ciclo no ciclo imediatamente seguinte ao ultimo
//              pedido; nesse mesmo ciclo busy ja voltou a 0
//   layer      3 bits, codigo de camada de param_mem: 0 conv1, 1 conv2
//   addr_w     12 bits, endereco do peso relativo a camada
//   re_w       1 = le peso neste ciclo
//   rd16_en    1 = le 16 ativacoes neste ciclo
//   rd16_map   3 bits, mapa de act_buf: 0 IMG, 1 POOL1
//   rd16_row   7 bits, linha global da porta de 16
//   rd16_col   7 bits, coluna inicial da faixa de 16
//   lane_mask  16 bits, pista i ativa = a MAC i acumula uma saida valida
//   mac_clr    1 = inicia uma nova soma (primeiro termo do grupo)
//   mac_en     1 = acumula neste ciclo
//
// Alinhamento com a latencia das memorias:
//   param_mem responde um ciclo depois do pedido e act_buf, dois. Este
//   controlador emite, no mesmo ciclo, o pedido (addr_w/re_w e rd16_*) e o
//   comando das MACs (mac_clr/mac_en/lane_mask). O que este modulo entrega, e
//   o que a simulacao verifica, sao os 32.400 pedidos e a posicao do pulso de
//   fim; o ciclo do pulso nao e um pedido e nao ha ciclo extra de enchimento
//   por grupo.
//   O alinhamento do lado dos dados e feito em rtl/conv_datapath.sv: o comando
//   passa pelos estagios s0 (n+1) e s1 (n+2), os operandos das MACs sao
//   registrados (n+3) e o termo do pedido n esta acumulado em n+4. A ultima
//   acumulacao da conv2 acontece tres ciclos depois do pulso done e fica fora
//   dos 32.400 ciclos; o fim da inferencia e marcado pelo caminho de dados.
//
// Premissas:
//   - 16 MACs em paralelo, output-stationary e INT8 com sinal: nenhuma
//     decisao de arquitetura muda aqui.
//   - Este modulo nao tem caminho de dados, requisicao de pesos densos, pooling
//     nem requantizacao. As camadas fc1, fc2 e fc3 nao entram.
//   - A interface de param_mem e act_buf e usada como esta: uma leitura por
//     ciclo, sem porta de escrita.
//   - Injecao de falha (somente para demonstrar o testbench): compilar com
//     -DINJECT_BUG desloca em 1 a coluna do segundo grupo de cada linha da
//     conv1, o classico erro de um a mais no endereco da borda do grupo.
// ============================================================================
`timescale 1ns/1ps

module ctrl_conv #(
    parameter int N_LANES = 16,      // MACs em paralelo e posicoes da porta de 16
    parameter int KERNEL  = 5,       // lado do kernel 5 x 5
    parameter int C1      = 6,       // conv1: canais de saida
    parameter int H1      = 28,      // conv1: linhas de saida
    parameter int W1      = 28,      // conv1: colunas de saida
    parameter int CIN1    = 1,       // conv1: canais de entrada
    parameter int HIN1    = 32,      // conv1: linhas por canal do mapa de entrada (com padding)
    parameter int C2      = 16,      // conv2: canais de saida
    parameter int H2      = 10,      // conv2: linhas de saida
    parameter int W2      = 10,      // conv2: colunas de saida
    parameter int CIN2    = 6,       // conv2: canais de entrada
    parameter int HIN2    = 14,      // conv2: linhas por canal do mapa de entrada (pool1)
    parameter bit CONV1_ONLY = 1'b0  // 1 = encerra no fim da conv1 (M2.4, passo 1)
) (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              start,
    output logic              busy,
    output logic              done,
    output logic [4:0]        ch,     // canal de saida do grupo corrente
    output logic [4:0]        row,    // linha de saida do grupo corrente
    output logic              grp,    // grupo de 16 saidas dentro da linha
    output logic [7:0]        term,   // termo do produto escalar (0 .. K-1)
    output logic [2:0]        layer,
    output logic [11:0]       addr_w,
    output logic              re_w,
    output logic              rd16_en,
    output logic [2:0]        rd16_map,
    output logic [6:0]        rd16_row,
    output logic [6:0]        rd16_col,
    output logic [N_LANES-1:0] lane_mask,
    output logic              mac_clr,
    output logic              mac_en
);

    // ---------------- geometria derivada dos parametros ----------------
    localparam int KPC  = KERNEL * KERNEL;                     // 25 termos por canal
    localparam int K1   = CIN1 * KPC;                          // 25 termos por saida
    localparam int K2   = CIN2 * KPC;                          // 150 termos por saida
    localparam int G1   = (W1 + N_LANES - 1) / N_LANES;        // 2 grupos por linha
    localparam int G2   = (W2 + N_LANES - 1) / N_LANES;        // 1 grupo por linha
    localparam int TOTAL1 = C1 * H1 * G1 * K1;                 // 8.400 ciclos
    localparam int TOTAL2 = C2 * H2 * G2 * K2;                 // 24.000 ciclos

    localparam logic [2:0] MAP_IMG   = 3'd0;
    localparam logic [2:0] MAP_POOL1 = 3'd1;

    localparam int CH_W  = $clog2((C1 > C2) ? C1 : C2) + 1;     // 5 bits para 16 canais
    localparam int ROW_W = $clog2((H1 > H2) ? H1 : H2);          // 5 bits para 28 linhas
    localparam int GRP_W = $clog2((G1 > G2) ? G1 : G2);         // 1 bit para 2 grupos
    localparam int TER_W = $clog2((K1 > K2) ? K1 : K2);         // 8 bits para 150 termos

    // ---------------- estado e contadores ----------------
    typedef enum logic [1:0] {S_IDLE, S_RUN} estado_t;

    estado_t          estado;
    logic             layer_r;
    logic [CH_W-1:0]  ch_r;
    logic [ROW_W-1:0] row_r;
    logic [GRP_W-1:0] grp_r;
    logic [TER_W-1:0] ter_r;
    logic             done_r;

    // Decomposicao do termo em contadores, para nao dividir ter_r no caminho
    // critico: ter_r = (canal de entrada) * 25 + ky_r * 5 + kx_r. cin_base_r
    // acumula n_hin por canal de entrada (primeira linha do canal no mapa) e
    // ch_base_r acumula n_k por canal de saida (primeiro peso do canal). Os
    // quatro andam junto com ter_r e ch_r.
    localparam int K_W = $clog2(KERNEL);                        // 3 bits
    logic [K_W-1:0]   kx_r, ky_r;
    logic [6:0]       cin_base_r;
    logic [11:0]      ch_base_r;

    // ---------------- parametros da camada corrente ----------------
    int n_c, n_h, n_g, n_k, n_w, n_hin;
    logic [2:0] map_c;

    // ---------------- decodificacao do termo ----------------
    int largura_c;
    logic [6:0] row_c, col_c;
    logic [11:0] addr_v;
    logic [6:0]  row_v, col_v;

    assign busy = (estado == S_RUN);

    always_comb begin
        if (!layer_r) begin
            n_c   = C1;   n_h = H1;   n_g = G1;   n_k = K1;
            n_w   = W1;   n_hin = HIN1;
            map_c = MAP_IMG;
        end else begin
            n_c   = C2;   n_h = H2;   n_g = G2;   n_k = K2;
            n_w   = W2;   n_hin = HIN2;
            map_c = MAP_POOL1;
        end

        row_c   = cin_base_r + 7'(row_r) + 7'(ky_r);
        col_c   = 7'(int'(grp_r) * N_LANES) + 7'(kx_r);
        largura_c = n_w - int'(grp_r) * N_LANES;

        addr_v = ch_base_r + 12'(ter_r);
        row_v  = row_c;
        col_v  = col_c;
`ifdef INJECT_BUG
        // FALHA PROPOSITAL: o segundo grupo de cada linha da conv1 le uma
        // coluna adiante, o que desalinha as 12 pistas ativas em 1 posicao.
        if (!layer_r && int'(grp_r) == 1)
            col_v = col_c + 7'd1;
`endif

        layer    = layer_r ? 3'd1 : 3'd0;
        ch       = ch_r;
        row      = row_r;
        grp      = grp_r;
        term     = ter_r;
        addr_w   = addr_v;
        re_w     = busy;
        rd16_en  = busy;
        rd16_map = map_c;
        rd16_row = row_v;
        rd16_col = col_v;

        for (int i = 0; i < N_LANES; i++)
            lane_mask[i] = busy && (i < largura_c);

        mac_clr = busy && (ter_r == '0);
        mac_en  = busy;
    end

    assign done = done_r;

    // ---------------- sequenciamento ----------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            estado  <= S_IDLE;
            layer_r <= 1'b0;
            ch_r    <= '0;
            row_r   <= '0;
            grp_r   <= '0;
            ter_r   <= '0;
            kx_r    <= '0;
            ky_r    <= '0;
            cin_base_r <= '0;
            ch_base_r  <= '0;
            done_r  <= 1'b0;
        end else begin
            done_r <= 1'b0;
            case (estado)
                S_IDLE: begin
                    if (start) begin
                        layer_r <= 1'b0;
                        ch_r    <= '0;
                        row_r   <= '0;
                        grp_r   <= '0;
                        ter_r   <= '0;
                        kx_r    <= '0;
                        ky_r    <= '0;
                        cin_base_r <= '0;
                        ch_base_r  <= '0;
                        estado  <= S_RUN;
                    end
                end
                S_RUN: begin
                    if (int'(ter_r) == n_k - 1) begin
                        ter_r <= '0;
                        kx_r  <= '0;
                        ky_r  <= '0;
                        cin_base_r <= '0;
                        if (int'(grp_r) == n_g - 1) begin
                            grp_r <= '0;
                            if (int'(row_r) == n_h - 1) begin
                                row_r <= '0;
                                if (int'(ch_r) == n_c - 1) begin
                                    ch_r <= '0;
                                    ch_base_r <= '0;
                                    if (!layer_r && CONV1_ONLY) begin
                                        // fim da conv1: mesmo pulso de fim que
                                        // a ultima camada da sequencia teria
                                        done_r  <= 1'b1;
                                        estado  <= S_IDLE;
                                    end else if (!layer_r) begin
                                        layer_r <= 1'b1;
                                    end else begin
                                        // ultimo pedido da conv2: o pulso de
                                        // fim sai no ciclo seguinte, junto com
                                        // a volta de busy a 0, sem estado extra
                                        done_r  <= 1'b1;
                                        estado  <= S_IDLE;
                                    end
                                end else begin
                                    ch_r <= ch_r + 1'b1;
                                    ch_base_r <= ch_base_r + 12'(n_k);
                                end
                            end else begin
                                row_r <= row_r + 1'b1;
                            end
                        end else begin
                            grp_r <= grp_r + 1'b1;
                        end
                    end else begin
                        ter_r <= ter_r + 1'b1;
                        if (int'(kx_r) == KERNEL - 1) begin
                            kx_r <= '0;
                            if (int'(ky_r) == KERNEL - 1) begin
                                ky_r <= '0;
                                cin_base_r <= cin_base_r + 7'(n_hin);
                            end else begin
                                ky_r <= ky_r + 1'b1;
                            end
                        end else begin
                            kx_r <= kx_r + 1'b1;
                        end
                    end
                end
                default: estado <= S_IDLE;
            endcase
        end
    end

endmodule
