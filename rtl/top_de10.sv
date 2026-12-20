// ============================================================================
// top_de10.sv - Topo da placa DE10-Standard com as 100 imagens no chip,
//               a classe prevista no display e o contador de ciclos da inferencia
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.5, passo 1)
//
//   Empacota o caminho de dados completo (conv_datapath no modo padrao:
//   CONV1_ONLY = 0, DENSE_EN = 1, FC3_EN = 1) com:
//     - memoria das 100 imagens de teste no chip (78.400 bytes = 100 x 784),
//       inicializada por $readmemh a partir de IMG_FILE (parametro sem tipo,
//       padrao "mem/test_images.mem"; aceito pelo Icarus e pelo Quartus
//       Prime 25.1 Lite: na 2a compilacao, de 18/12/2026, o erro 10686 nao
//       apareceu, top_de10 foi elaborado e a analise e sintese terminou com
//       "0 errors, 51 warnings");
//       ordem [img][lin][col], 8 bits com sinal em complemento de dois, igual
//       ao cabecalho de mem/test_images.mem. A leitura fica num always_ff
//       proprio, sem reset e com um unico endereco escolhido antes da borda
//       (repouso: SW[6:0] * IMG_N; copia: base_r + idx_r), para o Quartus
//       inferir a memoria em bloco (M10K) em vez de logica; na 4a compilacao
//       (18/12/2026) a img_mem foi inferida em 80 blocos M10K, com
//       profundidade 78.400, sem os avisos 276007 e 127005;
//     - leitura da imagem escolhida pelas chaves SW[6:0] (0 a 99) e copia dos
//       784 bytes para a porta img_we/img_addr/img_data do caminho de dados
//       antes do pulso start;
//     - inicio da inferencia por botao (KEY[1]), com borda detectada no
//       relogio depois de sincronizar o sinal: um unico start por toque,
//       mesmo que o botao fique pressionado durante toda a inferencia;
//     - reinicio por botao (KEY[0], ativo em nivel baixo, os dois botoes da
//       placa ja passam pelo circuito de debounce do manual);
//     - contador de ciclos da inferencia em 32 bits;
//     - classe prevista e contador em hexadecimal nos displays de 7 segmentos;
//     - LEDs de ocupado, pronto e indice invalido.
//
// Interface:
//   CLOCK_50         relogio de 50 MHz da placa (PIN_AF14 na atribuicao); o
//                    nucleo roda no relogio de 100 MHz da PLL (rtl/clk_core.sv)
//   KEY[3:0]         botoes ativos em nivel baixo: KEY[0] = reinicio,
//                    KEY[1] = inicio da inferencia; KEY[3:2] nao usados.
//                    KEY[0] reinicia o topo e o caminho de dados (assercao
//                    assincrona, liberacao sincrona ao relogio do nucleo) e
//                    tambem zera contador, classe e LED de indice invalido.
//                    A PLL sem trava (locked = 0) mantem o mesmo reinicio.
//   SW[9:0]          chaves: SW[6:0] escolhem a imagem (0 a 99); SW[9:7] nao
//                    sao usados. Com SW[6:0] de 100 a 127 a inferencia nao
//                    inicia: o toque no botao de inicio acende LEDR[0] e o
//                    estado fica pronto, com os displays da inferencia
//                    anterior preservados; LEDR[0] apaga no proximo inicio
//                    valido (ou no reinicio). O LED de indice invalido sobe
//                    na borda do botao, nao apenas pelo valor das chaves.
//   HEX0 a HEX5      displays de 7 segmentos de anodo comum (segmento aceso
//                    com nivel baixo). Mapa do manual (figura 3-18):
//                    HEXx[0] = a (topo), [1] = b (topo direito), [2] = c
//                    (baixo direito), [3] = d (baixo), [4] = e (baixo
//                    esquerdo), [5] = f (topo esquerdo), [6] = g (centro).
//                    HEX5 = classe prevista (0 a 9); HEX4 = apagado (separador);
//                    HEX3..HEX0 = os quatro digitos menos significativos do
//                    contador de ciclos em hexadecimal, HEX3 o mais
//                    significativo (36.432 = 0x8E50: HEX3 = 8, HEX2 = E,
//                    HEX1 = 5, HEX0 = 0). O contador interno tem 32 bits; os
//                    displays mostram ciclos[15:0]. Antes da primeira
//                    inferencia os displays mostram classe 0 e contador 0.
//   LEDR[9:0]        LEDR[0] = indice de imagem invalido (100 a 127);
//                    LEDR[1] = ocupado (copia da imagem ou inferencia em
//                    andamento); LEDR[2] = pronto (ocioso, aceita inicio);
//                    LEDR[9:3] = 0.
//
// Definicao do contador de ciclos:
//   O contador zera na borda de subida do relogio do nucleo em que o caminho
//   de dados aceita o pulso start (start = 1 com run = 0), ou seja, a borda que
//   leva run a 1. As bordas seguintes em que done ainda vale 0 somam 1; a borda que
//   produz done = 1 tambem soma 1 no registro (done sobe logo apos essa borda,
//   quando o ultimo logit e gravado), e a borda seguinte, que ja amostra
//   done = 1, encerra a contagem sem somar. Em outras palavras, e o intervalo
//   entre o aceite do start e o ciclo em que done sobe, a mesma definicao
//   usada em tb/tb_rede.sv para os 36.432 ciclos (36.404 de leitura das cinco
//   camadas + 13 do fim da conv2 + 1 da transicao para a fc1 + 14 do fim da
//   fc3), e as 100 imagens resultam em 36.432. A copia dos 784 bytes da imagem
//   para o act_buf, feita nos 784 ciclos anteriores ao pulso start, nao entra
//   na contagem.
//
// Fluxo:
//   IDLE  -> toque valido em KEY[1]: escolhe a imagem (SW[6:0]), carrega o
//            primeiro byte da memoria e vai para COPY;
//   COPY  -> grava os 784 bytes da imagem no act_buf (img_we = 1, um por
//            ciclo, img_addr de 0 a 783), com a memoria lida de forma sincrona
//            (um byte por ciclo, registrado em img_q); ao fim vai para ISSUE;
//   ISSUE -> pulsa start por 1 ciclo (dp_start = 1); na borda em que o
//            caminho de dados aceita o start zera o contador e vai para RUN;
//   RUN   -> soma 1 por borda enquanto dp_done = 0; quando amostra
//            dp_done = 1, registra a classe, mantem o contador e volta a IDLE.
//
// Premissas:
//   - 16 MACs em paralelo, output-stationary e INT8 com sinal: a arquitetura
//     nao muda aqui.
//   - A memoria das imagens e um vetor de 78.400 bytes inicializado por
//     $readmemh no tempo zero, lido de forma sincrona num always_ff proprio
//     sem reset (um byte por ciclo, registrado em img_q); a copia usa a mesma
//     porta img_we/img_addr/img_data usada no tb_rede, com o caminho ocioso.
//     Na 2a compilacao (18/12/2026, 12:56 a 13:09), a leitura antiga deixou
//     img_mem em logica (Info 276007); a analise e sintese terminou com 0
//     erros e 51 avisos e o Fitter parou no erro de capacidade 170011. A
//     leitura neste always_ff foi a correcao: na 4a compilacao (mesmo dia,
//     17:33 a 17:47) a img_mem foi inferida em 80 blocos M10K (627.200 bits,
//     profundidade 78.400), e nem o Info 276007 nem o Critical Warning 127005
//     reapareceram. A 3a compilacao (17:02 a 17:04) falhou durante a
//     elaboracao do act_buf, por um latch em bank_ctl, sem chegar ao Fitter.
//     A 4a compilacao concluiu todas as etapas com 0 erros e codigo 0, mas a
//     temporizacao nao atende 50 MHz: Fmax de 28,88 MHz e folga de setup de
//     -14,627 ns no modelo lento.
//   - Os botoes KEY[0] e KEY[1] sao ativos em nivel baixo e o circuito da
//     placa ja faz o debounce (manual da DE10-Standard, secao 3.6.1); o topo
//     sincroniza KEY[1] com dois flip-flops e detecta a borda de descida
//     (pressionar), de modo que um toque gera um unico start.
//   - Nao ha HPS no caminho do acelerador: a escolha da imagem e pelas chaves
//     e o resultado aparece nos displays e LEDs da placa.
//   - Injecao de falha (somente para demonstrar o testbench, no proprio topo):
//     com -DINJECT_BUG o decodificador de 7 segmentos apaga sempre o segmento
//     g (setimo bit vai a 1, apagado) em todos os displays. A classe, o
//     contador e os LEDs ficam corretos, mas os padroes de segmentos de HEX5
//     e HEX3..HEX0 divergem nos digitos que usam o segmento central (no
//     contador, 8, E e 5 usam o g, o 0 nao), e o banco reprova. O caminho
//     de dados continua compilado sem a macro: a falha e so a do topo.
// ============================================================================
`timescale 1ns/1ps

module top_de10 #(
    parameter int    N_IMG    = 100,
    // Parametro sem tipo: o Quartus Prime 25.1 Lite recusa o parametro
    // declarado com o tipo string no $readmemh, com o erro 10686 ("IMG_FILE
    // has an aggregate value"). A forma sem tipo foi aceita pelo Icarus e
    // pelo Quartus na 2a compilacao (18/12/2026): sem o 10686, top_de10
    // elaborado e analise e sintese com 0 erros e 51 avisos. A sobreposicao
    // .IMG_FILE("mem/test_images.mem") do testbench continua valendo.
    parameter IMG_FILE = "mem/test_images.mem"
) (
    input  logic        CLOCK_50,
    input  logic [3:0]  KEY,
    input  logic [9:0]  SW,
    output logic [6:0]  HEX0,
    output logic [6:0]  HEX1,
    output logic [6:0]  HEX2,
    output logic [6:0]  HEX3,
    output logic [6:0]  HEX4,
    output logic [6:0]  HEX5,
    output logic [9:0]  LEDR
);

    localparam int IMG_N = 784;                    // 28 x 28 bytes por imagem
    localparam int MEM_N = N_IMG * IMG_N;          // 78.400 bytes

    localparam logic [1:0] S_IDLE  = 2'd0;
    localparam logic [1:0] S_COPY  = 2'd1;
    localparam logic [1:0] S_ISSUE = 2'd2;
    localparam logic [1:0] S_RUN   = 2'd3;

    // ---------------- memoria das 100 imagens no chip --------------------
    // Inicializada por $readmemh a partir de IMG_FILE; a leitura fica num
    // always_ff proprio, sem reset, com um unico endereco escolhido antes da
    // borda (img_raddr): em repouso, SW[6:0] * IMG_N para indice valido; na
    // copia, base_r + idx_r. O registrador img_q recebe o byte enderecado na
    // borda e sai na porta de copia no ciclo seguinte. Esse formato e o que o
    // Quartus precisa para inferir a memoria em bloco (M10K): leitura
    // sincrona, sem reset na saida e sem logica assincrona no caminho.
    logic [7:0]  img_mem [0:MEM_N-1];
    logic [7:0]  img_q;
    logic [16:0] img_raddr;

    initial begin
        $readmemh(IMG_FILE, img_mem);
    end

    // ---------------- relogio e reinicio ----------------------------------
    // Todo o topo e o caminho de dados usam o relogio da PLL. O reinicio e
    // acionado sem relogio por KEY[0] ou pela PLL sem trava e liberado em
    // sincronia com o relogio novo, por dois flip-flops.
    logic               clk;
    logic               pll_locked;
    logic               rst_async_n;
    logic [1:0]         rst_sync;

    clk_core u_clk (
        .clk_in (CLOCK_50),
        .clk_out(clk),
        .locked (pll_locked)
    );

    assign rst_async_n = KEY[0] & pll_locked;

    always_ff @(posedge clk or negedge rst_async_n) begin
        if (!rst_async_n)
            rst_sync <= 2'b00;
        else
            rst_sync <= {rst_sync[0], 1'b1};
    end

    // ---------------- caminho de dados -----------------------------------
    logic               rst_n;
    logic               dp_start;
    logic               dp_busy;
    logic               dp_done;
    logic               dp_conv_done;
    logic [2:0]         dp_layer;
    logic               img_we;
    logic [10:0]        img_addr;
    logic [7:0]         img_data;
    logic               chk_en;
    logic [2:0]         chk_map;
    logic [10:0]        chk_off;
    logic signed [7:0]  chk_data;
    logic [31:0]        pool_writes;
    logic [3:0]         dp_pred_class;
    logic               lg_chk_en;
    logic [3:0]         lg_chk_addr;
    logic signed [31:0] lg_chk_data;

    assign rst_n = rst_sync[1];

    // Entradas de conferencia do caminho de dados (chk_en, chk_map, chk_off,
    // lg_chk_en, lg_chk_addr) ficam presas em 0 no topo: a observacao do
    // resultado e pela classe prevista, pelo contador e pelos displays, e
    // prender em 0 evita entradas flutuantes. As saidas de conferencia
    // chk_data e lg_chk_data sao ligadas a sinais internos e nao sao usadas
    // pelo topo; chk_data acompanha ab_rd1 nas camadas densas, inclusive com
    // chk_en = 0 (porta rd1 compartilhada em rtl/conv_datapath.sv).
    assign chk_en       = 1'b0;
    assign chk_map      = 3'd0;
    assign chk_off      = 11'd0;
    assign lg_chk_en    = 1'b0;
    assign lg_chk_addr  = 4'd0;

    conv_datapath #(
        .CONV1_ONLY(1'b0),
        .DENSE_EN  (1'b1),
        .FC3_EN    (1'b1)
    ) u_dp (
        .clk        (clk),
        .rst_n      (rst_n),
        .start      (dp_start),
        .busy       (dp_busy),
        .done       (dp_done),
        .conv_done  (dp_conv_done),
        .layer      (dp_layer),
        .img_we     (img_we),
        .img_addr   (img_addr),
        .img_data   (img_data),
        .chk_en     (chk_en),
        .chk_map    (chk_map),
        .chk_off    (chk_off),
        .chk_data   (chk_data),
        .pool_writes(pool_writes),
        .pred_class (dp_pred_class),
        .lg_chk_en  (lg_chk_en),
        .lg_chk_addr(lg_chk_addr),
        .lg_chk_data(lg_chk_data)
    );

    // ---------------- sincronizacao e borda do botao de inicio -----------
    logic [1:0] key1_sync;
    logic       key1_prev;
    logic       key1_fall;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            key1_sync <= 2'b11;                    // botao solto (nivel alto)
            key1_prev <= 1'b1;
        end else begin
            key1_sync <= {key1_sync[0], KEY[1]};
            key1_prev <= key1_sync[1];
        end
    end

    assign key1_fall = key1_prev & ~key1_sync[1];

    // ---------------- estado, contador e registro da classe ---------------
    logic [1:0]  estado;
    logic [6:0]  sel_r;
    logic [17:0] base_r;
    logic [10:0] idx_r;
    logic [31:0] ciclos;
    logic [3:0]  classe;
    logic        indice_invalido;

    // A memoria e lida de forma sincrona na borda em que idx_r aponta o
    // proximo byte; a primeira leitura (byte 0) acontece na borda do toque,
    // quando entra em COPY, e a ultima (byte 783) na borda em que idx_r = 783.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            estado          <= S_IDLE;
            sel_r           <= 7'd0;
            base_r          <= 18'd0;
            idx_r           <= 11'd0;
            ciclos          <= 32'd0;
            classe          <= 4'd0;
            indice_invalido <= 1'b0;
        end else begin
            case (estado)
                S_IDLE: begin
                    if (key1_fall) begin
                        if (SW[6:0] < 7'(N_IMG)) begin
                            sel_r           <= SW[6:0];
                            base_r          <= 18'(SW[6:0] * IMG_N);
                            idx_r           <= 11'd1;
                            indice_invalido <= 1'b0;
                            estado          <= S_COPY;
                        end else begin
                            indice_invalido <= 1'b1;
                        end
                    end
                end

                S_COPY: begin
                    if (idx_r == 11'(IMG_N)) begin
                        estado <= S_ISSUE;
                    end else begin
                        idx_r <= idx_r + 11'd1;
                    end
                end

                S_ISSUE: begin
                    // dp_start fica alto neste ciclo; a borda que aceita o
                    // start zera o contador e inicia a contagem.
                    estado <= S_RUN;
                    ciclos <= 32'd0;
                end

                S_RUN: begin
                    if (dp_done) begin
                        classe <= dp_pred_class;
                        estado <= S_IDLE;
                    end else begin
                        ciclos <= ciclos + 32'd1;
                    end
                end

                default: estado <= S_IDLE;
            endcase
        end
    end

    // ---------------- leitura sincrona da memoria das imagens -------------
    // Um unico endereco, escolhido antes da borda de subida: em S_IDLE, a
    // imagem apontada pelas chaves (so indice valido 0..99; fora disso 0);
    // em S_COPY, base_r + idx_r (com idx_r = 1 logo apos o toque, para a
    // leitura do byte 1 enquanto o byte 0 sai em img_data). No fim da copia
    // (idx_r = 784) o endereco volta a base_r; o valor nao e usado. O
    // always_ff nao tem reset para a sintese inferir o bloco de memoria;
    // img_q nao faz parte do estado de controle do topo e so e consumido
    // durante S_COPY, depois de carregado na borda do toque.
    always_comb begin : endereco_img
        if (estado == S_COPY)
            img_raddr = (idx_r < 11'(IMG_N)) ? (base_r + 17'(idx_r)) : base_r;
        else if (SW[6:0] < 7'(N_IMG))
            img_raddr = 17'(SW[6:0] * IMG_N);
        else
            img_raddr = 17'd0;
    end

    always_ff @(posedge clk) begin
        img_q <= img_mem[img_raddr];
    end

    // ---------------- copia da imagem para o caminho de dados ------------
    // Um byte por ciclo, do byte 0 ao 783, com o caminho de dados ocioso.
    // img_addr = idx_r - 1 porque idx_r ja aponta o byte que a memoria vai
    // entregar no proximo ciclo.
    assign img_we   = (estado == S_COPY);
    assign img_addr = idx_r - 11'd1;
    assign img_data = img_q;

    // ---------------- inicio da inferencia -------------------------------
    assign dp_start = (estado == S_ISSUE);

    // ---------------- decodificador de 7 segmentos (anodo comum) ---------
    // Entrada: digito hexadecimal de 0 a F. Saida: 7 bits ativos em nivel
    // baixo, bit 0 = segmento a, ..., bit 6 = segmento g (figura 3-18 do
    // manual da DE10-Standard). 0 acende o segmento, 1 apaga.
    function automatic logic [6:0] seg7(input logic [3:0] d);
        logic [6:0] s;
        begin
            case (d)
                4'h0: s = 7'b1000000;
                4'h1: s = 7'b1111001;
                4'h2: s = 7'b0100100;
                4'h3: s = 7'b0110000;
                4'h4: s = 7'b0011001;
                4'h5: s = 7'b0010010;
                4'h6: s = 7'b0000010;
                4'h7: s = 7'b1111000;
                4'h8: s = 7'b0000000;
                4'h9: s = 7'b0010000;
                4'hA: s = 7'b0001000;
                4'hB: s = 7'b0000011;
                4'hC: s = 7'b1000110;
                4'hD: s = 7'b0100001;
                4'hE: s = 7'b0000110;
                4'hF: s = 7'b0001110;
                default: s = 7'b1111111;
            endcase
`ifdef INJECT_BUG
            // FALHA PROPOSITAL (topo): segmento central g sempre apagado.
            seg7 = {1'b1, s[5:0]};
`else
            seg7 = s;
`endif
        end
    endfunction

    localparam logic [6:0] SEG_APAGADO = 7'b1111111;

    // HEX5 = classe; HEX4 = apagado; HEX3..HEX0 = contador[15:0] em hexa.
    assign HEX5 = seg7(classe);
    assign HEX4 = SEG_APAGADO;
    assign HEX3 = seg7(ciclos[15:12]);
    assign HEX2 = seg7(ciclos[11:8]);
    assign HEX1 = seg7(ciclos[7:4]);
    assign HEX0 = seg7(ciclos[3:0]);

    // ---------------- LEDs ----------------------------------------------
    assign LEDR[0]   = indice_invalido;
    assign LEDR[1]   = (estado != S_IDLE);         // ocupado
    assign LEDR[2]   = (estado == S_IDLE);         // pronto
    assign LEDR[9:3] = 7'd0;

endmodule
