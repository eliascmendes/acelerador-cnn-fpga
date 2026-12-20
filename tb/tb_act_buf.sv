// ============================================================================
// tb_act_buf.sv - Testbench autoverificavel do buffer de ativacoes (M2.3)
//
// Fases:
//   1. Reset: as tres saidas de leitura comecam em zero.
//   2. Imagem: carrega as 100 imagens de mem/test_images.mem, uma por vez, nos
//      784 bytes de IMG, e le de volta os 78 400 valores pela porta de 1
//      ativacao por ciclo, comparando com o arquivo original. Em seguida le a
//      visao 32 x 32 com preenchimento pela porta de 16 ativacoes por ciclo:
//      64 faixas por imagem, 1 024 posicoes, das quais 240 sao preenchimento e
//      tem de devolver zero.
//   3. Mapas de saida: grava e rele pool1 (1 176), pool2 (400), fc1 (120) e
//      fc2 (84) valores com um padrao deterministico que inclui -128, 127, -1,
//      1 e 0, pelas duas portas (1 e 16 por ciclo), conferindo as posicoes
//      alem da largura da linha (zero).
//   4. Logits da fc3: grava e rele os 10 valores INT32, inclusive INT32_MIN e
//      INT32_MAX.
//   5. Retencao e isolamento: com wr_en = 0 a memoria nao muda; escrever um
//      byte nao altera os vizinhos.
//
// A latencia e conferida em TODAS as leituras (portas de 1 e de 16): no mesmo
// ciclo do endereco e depois da primeira borda de subida a saida mantem o valor
// anterior; logo apos a segunda borda entrega o dado novo (latencia 2: estagio
// de endereco e leitura do banco). O banco de logits tem latencia 1. As
// habilitacoes sao desligadas depois da borda que amostra o endereco, de modo
// que nao ha leitura habilitada em
// escritas nem em intervalos entre fases; um monitor independente conta, a cada
// borda de subida, as leituras habilitadas de cada porta e o resumo exige
// igualdade entre essa contagem e a das leituras conferidas.
//
// Executar a partir da raiz do projeto:
//   iverilog -g2012 -o sim/build/act_ok.vvp rtl/act_buf.sv tb/tb_act_buf.sv
//   vvp sim/build/act_ok.vvp
// Com -DINJECT_BUG o DUT usa preenchimento de 1 pixel em vez de 2 e o teste
// tem de reprovar com codigo de saida 1.
// ============================================================================
`timescale 1ns/1ps

module tb_act_buf;

    localparam int IMG_H  = 28;
    localparam int IMG_W  = 28;
    localparam int PAD    = 2;
    localparam int PAD_H  = IMG_H + 2*PAD;      // 32
    localparam int PAD_W  = IMG_W + 2*PAD;      // 32
    localparam int IMG_N  = IMG_H * IMG_W;      // 784
    localparam int N_IMG  = 100;
    localparam int P1_C   = 6;
    localparam int P1_H   = 14;
    localparam int P1_W   = 14;
    localparam int P1_N   = P1_C * P1_H * P1_W; // 1176
    localparam int P2_C   = 16;
    localparam int P2_H   = 5;
    localparam int P2_W   = 5;
    localparam int P2_N   = P2_C * P2_H * P2_W; // 400
    localparam int FC1_N  = 120;
    localparam int FC2_N  = 84;
    localparam int LOGITS_N = 10;

    localparam int IMG_BASE  = 0;
    localparam int P1_BASE   = 784;
    localparam int P2_BASE   = 1960;
    localparam int FC1_BASE  = 2360;
    localparam int FC2_BASE  = 2480;

    localparam logic [2:0] MAP_IMG   = 3'd0;
    localparam logic [2:0] MAP_POOL1 = 3'd1;
    localparam logic [2:0] MAP_POOL2 = 3'd2;
    localparam logic [2:0] MAP_FC1   = 3'd3;
    localparam logic [2:0] MAP_FC2   = 3'd4;

    localparam int MAX_REPORT = 10;

    // ---------------- DUT ----------------
    logic                clk = 1'b0;
    logic                rst_n;
    logic                wr_en;
    logic [11:0]         wr_addr;
    logic [7:0]          wr_data;

    logic                rd1_en;
    logic [2:0]          rd1_map;
    logic [10:0]         rd1_off;
    logic signed [7:0]   rd1_data;

    logic                rd16_en;
    logic [2:0]          rd16_map;
    logic [6:0]          rd16_row;
    logic [6:0]          rd16_col;
    logic signed [127:0] rd16_data;

    logic                lg_en, lg_we;
    logic [3:0]          lg_addr;
    logic signed [31:0]  lg_wdata;
    logic signed [31:0]  lg_data;

    act_buf dut (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data),
        .rd1_en(rd1_en), .rd1_map(rd1_map), .rd1_off(rd1_off), .rd1_data(rd1_data),
        .rd16_en(rd16_en), .rd16_map(rd16_map), .rd16_row(rd16_row),
        .rd16_col(rd16_col), .rd16_data(rd16_data),
        .lg_en(lg_en), .lg_we(lg_we), .lg_addr(lg_addr),
        .lg_wdata(lg_wdata), .lg_data(lg_data)
    );

    always #5 clk = ~clk;                   // 100 MHz (o periodo nao muda a conta)

    // ---------------- referencia ----------------
    logic [7:0] imgs [0:N_IMG*IMG_N-1];

    // ---------------- placar ----------------
    int checks_lat, errors_lat;
    int checks_img1, errors_img1;
    int checks_img16, errors_img16;
    int checks_pad, errors_pad;
    int checks_p1, errors_p1;
    int checks_p1_16, errors_p1_16;
    int checks_p2, errors_p2;
    int checks_p2_16, errors_p2_16;
    int checks_fc1, errors_fc1;
    int checks_fc1_16, errors_fc1_16;
    int checks_fc2, errors_fc2;
    int checks_fc2_16, errors_fc2_16;
    int checks_logits, errors_logits;
    int checks_ret, errors_ret;
    int checks_total, total_err;

    // Contagem por porta: o testbench conta as leituras que emite e um monitor
    // independente conta as habilitacoes na borda de subida. As duas tem de ser
    // iguais no fim, senao existe leitura habilitada sem conferencia.
    int chk_rd1, chk_rd16, chk_lg;
    int mon_rd1, mon_rd16, mon_lg;
    int eq_err;

    logic signed [7:0]   rd1_prev;
    logic signed [127:0] rd16_prev;

    function automatic string nome_mapa(input int m);
        case (m)
            0: return "IMG";
            1: return "POOL1";
            2: return "POOL2";
            3: return "FC1";
            default: return "FC2";
        endcase
    endfunction

    // Padrao deterministico com os extremos do INT8 e os casos de sinal.
    function automatic logic [7:0] padrao(input int idx);
        logic [7:0] v;
        case (idx % 29)
            0: v = 8'h80;                   // -128
            1: v = 8'h7f;                   // +127
            2: v = 8'hff;                   // -1
            3: v = 8'h01;                   // +1
            4: v = 8'h00;                   // 0
            default: v = 8'((idx * 37 + 11) & 255);
        endcase
        return v;
    endfunction

    task automatic reportar(input string msg);
        total_err++;
        if (total_err <= MAX_REPORT) $display("  [ERRO] %s", msg);
    endtask

    // Uma leitura pela porta de 1 ativacao por ciclo. Confere a latencia de 2
    // ciclos (a saida nao muda no mesmo ciclo nem depois da primeira borda) e
    // entrega o dado registrado na segunda. Cada leitura conta uma verificacao
    // de latencia.
    task automatic ler1(input int m, input int off, output logic signed [7:0] dado);
        bit mudou;
        @(negedge clk);
        rd1_prev = rd1_data;
        rd1_en   = 1'b1;
        rd16_en  = 1'b0;
        lg_en    = 1'b0;
        rd1_map  = m[2:0];
        rd1_off  = off[10:0];
        chk_rd1++;
        #1;                                  // mesmo ciclo: saida nao pode mudar
        mudou = (rd1_data !== rd1_prev);
        @(posedge clk);                      // borda 1: registra o endereco
        #1;
        mudou = mudou || (rd1_data !== rd1_prev);
        rd1_en = 1'b0;                       // nenhuma leitura habilitada ociosa
        checks_lat++; checks_total++;
        if (mudou) begin
            errors_lat++;
            reportar($sformatf("latencia 2: saida de 1 mudou antes da segunda borda (mapa %s, off %0d)",
                               nome_mapa(m), off));
        end
        @(posedge clk);                      // borda 2: le o banco
        #1;
        dado = rd1_data;
    endtask

    // Uma leitura pela porta de 16 ativacoes por ciclo.
    task automatic ler16(input int m, input int row, input int col,
                         output logic [127:0] palavra);
        bit mudou;
        @(negedge clk);
        rd16_prev = rd16_data;
        rd16_en   = 1'b1;
        rd1_en    = 1'b0;
        lg_en     = 1'b0;
        rd16_map  = m[2:0];
        rd16_row  = row[6:0];
        rd16_col  = col[6:0];
        chk_rd16++;
        #1;                                  // mesmo ciclo: saida nao pode mudar
        mudou = (rd16_data !== rd16_prev);
        @(posedge clk);                      // borda 1: registra o endereco
        #1;
        mudou = mudou || (rd16_data !== rd16_prev);
        rd16_en = 1'b0;                      // nenhuma leitura habilitada ociosa
        checks_lat++; checks_total++;
        if (mudou) begin
            errors_lat++;
            reportar($sformatf("latencia 2: saida de 16 mudou antes da segunda borda (mapa %s, linha %0d, col %0d)",
                               nome_mapa(m), row, col));
        end
        @(posedge clk);                      // borda 2: le os bancos
        #1;
        palavra = rd16_data;
    endtask

    // Escreve n bytes a partir de base. img_idx >= 0 usa a imagem de mem/;
    // img_idx < 0 usa o padrao deterministico.
    task automatic escrever_bloco(input int base, input int n, input int img_idx);
        int k;
        for (k = 0; k < n; k++) begin
            @(negedge clk);
            wr_en   = 1'b1;
            wr_addr = (base + k);
            wr_data = (img_idx >= 0) ? imgs[img_idx + k] : padrao(k);
        end
        @(negedge clk);
        wr_en = 1'b0;
    endtask

    // Monitor independente das leituras habilitadas. Conta a cada borda de
    // subida, com rst_n = 1, uma leitura por porta habilitada. O resumo compara
    // com as leituras emitidas pelos tasks; diferenca significa leitura
    // habilitada sem conferencia de latencia e reprova o teste.
    always @(posedge clk) begin
        if (rst_n) begin
            if (rd1_en)          mon_rd1++;
            if (rd16_en)         mon_rd16++;
            if (lg_en && !lg_we) mon_lg++;
        end
    end

    // ---------------- sequencia ----------------
    initial begin : main
        int img, i, r, g, lane, cp, grupo;
        logic signed [7:0]   dado1;
        logic signed [7:0]   dado_alvo;
        logic [127:0]        palavra;
        logic [7:0]          esperado;
        logic signed [31:0]  lg_prev, lg_dado;
        logic                falhou_estavel;

        checks_lat = 0; errors_lat = 0;
        checks_img1 = 0; errors_img1 = 0;
        checks_img16 = 0; errors_img16 = 0;
        checks_pad = 0; errors_pad = 0;
        checks_p1 = 0; errors_p1 = 0; checks_p1_16 = 0; errors_p1_16 = 0;
        checks_p2 = 0; errors_p2 = 0; checks_p2_16 = 0; errors_p2_16 = 0;
        checks_fc1 = 0; errors_fc1 = 0; checks_fc1_16 = 0; errors_fc1_16 = 0;
        checks_fc2 = 0; errors_fc2 = 0; checks_fc2_16 = 0; errors_fc2_16 = 0;
        checks_logits = 0; errors_logits = 0;
        checks_ret = 0; errors_ret = 0;
        checks_total = 0; total_err = 0;
        chk_rd1 = 0; chk_rd16 = 0; chk_lg = 0;
        mon_rd1 = 0; mon_rd16 = 0; mon_lg = 0;
        eq_err = 0;

        rst_n = 1'b0; wr_en = 1'b0; wr_addr = '0; wr_data = '0;
        rd1_en = 1'b0; rd1_map = MAP_IMG; rd1_off = '0;
        rd16_en = 1'b0; rd16_map = MAP_IMG; rd16_row = '0; rd16_col = '0;
        lg_en = 1'b0; lg_we = 1'b0; lg_addr = '0; lg_wdata = '0;

        $display("==============================================================");
        $display(" tb_act_buf - buffer de ativacoes INT8 da LeNet-5 (M2.3)");
`ifdef INJECT_BUG
        $display(" ATENCAO: DUT compilado com INJECT_BUG (falha proposital)");
`endif
        $display("==============================================================");

        $readmemh("mem/test_images.mem", imgs);
        if ((^imgs[N_IMG*IMG_N-1] === 1'bx))
            $fatal(1, "mem/test_images.mem nao encontrado: execute a partir da raiz do repositorio");

        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        // ---- 1. reset ----
        $display(" fase 1: reset");
        checks_total += 3;
        if (rd1_data !== 8'sd0) reportar("reset: rd1_data nao esta em zero");
        if (rd16_data !== 128'sd0) reportar("reset: rd16_data nao esta em zero");
        if (lg_data !== 32'sd0) reportar("reset: lg_data nao esta em zero");

        // ---- 2. imagens ----
        $display(" fase 2: 100 imagens de mem/test_images.mem");
        for (img = 0; img < N_IMG; img++) begin
            escrever_bloco(IMG_BASE, IMG_N, img * IMG_N);

            // 2a. leitura de 1 ativacao por ciclo: os 78 400 valores
            for (i = 0; i < IMG_N; i++) begin
                ler1(MAP_IMG, i, dado1);
                checks_img1++; checks_total++;
                if (dado1 !== $signed(imgs[img*IMG_N + i])) begin
                    errors_img1++;
                    reportar($sformatf("imagem %0d, byte %0d: esperado %0d, obtido %0d",
                                       img, i, $signed(imgs[img*IMG_N + i]), dado1));
                end
            end

            // 2b. leitura de 16 ativacoes por ciclo na visao 32 x 32
            for (r = 0; r < PAD_H; r++) begin
                for (g = 0; g < PAD_W/16; g++) begin
                    ler16(MAP_IMG, r, g*16, palavra);
                    for (lane = 0; lane < 16; lane++) begin
                        cp = g*16 + lane;
                        if ((r >= PAD) && (r < PAD+IMG_H) &&
                            (cp >= PAD) && (cp < PAD+IMG_W))
                            esperado = imgs[img*IMG_N + (r-PAD)*IMG_W + (cp-PAD)];
                        else
                            esperado = 8'h00;
                        checks_img16++; checks_total++;
                        if (palavra[8*lane +: 8] !== esperado) begin
                            errors_img16++;
                            reportar($sformatf("imagem %0d, linha %0d, col %0d: esperado %0d, obtido %0d",
                                               img, r, cp, $signed(esperado),
                                               $signed(palavra[8*lane +: 8])));
                        end
                        if ((r < PAD) || (r >= PAD+IMG_H) ||
                            (cp < PAD) || (cp >= PAD+IMG_W)) begin
                            checks_pad++;
                            if (palavra[8*lane +: 8] !== 8'h00) errors_pad++;
                        end
                    end
                end
            end
            if ((img % 25) == 24)
                $display("   %0d imagens conferidas", img + 1);
        end

        // ---- 3. mapas de saida com padrao ----
        $display(" fase 3: pool1, pool2, fc1 e fc2 com padrao");

        // pool1
        escrever_bloco(P1_BASE, P1_N, -1);
        for (i = 0; i < P1_N; i++) begin
            ler1(MAP_POOL1, i, dado1);
            checks_p1++; checks_total++;
            if (dado1 !== $signed(padrao(i))) begin
                errors_p1++;
                reportar($sformatf("pool1 byte %0d: esperado %0d, obtido %0d",
                                   i, $signed(padrao(i)), dado1));
            end
        end
        for (r = 0; r < P1_C*P1_H; r++) begin
            ler16(MAP_POOL1, r, 0, palavra);
            for (lane = 0; lane < 16; lane++) begin
                esperado = (lane < P1_W) ? padrao(r*P1_W + lane) : 8'h00;
                checks_p1_16++; checks_total++;
                if (palavra[8*lane +: 8] !== esperado) begin
                    errors_p1_16++;
                    reportar($sformatf("pool1 linha %0d canal %0d: esperado %0d, obtido %0d",
                                       r, lane, $signed(esperado),
                                       $signed(palavra[8*lane +: 8])));
                end
            end
        end

        // pool2
        escrever_bloco(P2_BASE, P2_N, -1);
        for (i = 0; i < P2_N; i++) begin
            ler1(MAP_POOL2, i, dado1);
            checks_p2++; checks_total++;
            if (dado1 !== $signed(padrao(i))) begin
                errors_p2++;
                reportar($sformatf("pool2 byte %0d: esperado %0d, obtido %0d",
                                   i, $signed(padrao(i)), dado1));
            end
        end
        for (r = 0; r < P2_C*P2_H; r++) begin
            ler16(MAP_POOL2, r, 0, palavra);
            for (lane = 0; lane < 16; lane++) begin
                esperado = (lane < P2_W) ? padrao(r*P2_W + lane) : 8'h00;
                checks_p2_16++; checks_total++;
                if (palavra[8*lane +: 8] !== esperado) begin
                    errors_p2_16++;
                    reportar($sformatf("pool2 linha %0d canal %0d: esperado %0d, obtido %0d",
                                       r, lane, $signed(esperado),
                                       $signed(palavra[8*lane +: 8])));
                end
            end
        end

        // fc1
        escrever_bloco(FC1_BASE, FC1_N, -1);
        for (i = 0; i < FC1_N; i++) begin
            ler1(MAP_FC1, i, dado1);
            checks_fc1++; checks_total++;
            if (dado1 !== $signed(padrao(i))) begin
                errors_fc1++;
                reportar($sformatf("fc1 byte %0d: esperado %0d, obtido %0d",
                                   i, $signed(padrao(i)), dado1));
            end
        end
        for (g = 0; g < (FC1_N + 15)/16; g++) begin
            ler16(MAP_FC1, 0, g*16, palavra);
            for (lane = 0; lane < 16; lane++) begin
                grupo = g*16 + lane;
                esperado = (grupo < FC1_N) ? padrao(grupo) : 8'h00;
                checks_fc1_16++; checks_total++;
                if (palavra[8*lane +: 8] !== esperado) begin
                    errors_fc1_16++;
                    reportar($sformatf("fc1 faixa %0d pos %0d: esperado %0d, obtido %0d",
                                       g, lane, $signed(esperado),
                                       $signed(palavra[8*lane +: 8])));
                end
            end
        end

        // fc2
        escrever_bloco(FC2_BASE, FC2_N, -1);
        for (i = 0; i < FC2_N; i++) begin
            ler1(MAP_FC2, i, dado1);
            checks_fc2++; checks_total++;
            if (dado1 !== $signed(padrao(i))) begin
                errors_fc2++;
                reportar($sformatf("fc2 byte %0d: esperado %0d, obtido %0d",
                                   i, $signed(padrao(i)), dado1));
            end
        end
        for (g = 0; g < (FC2_N + 15)/16; g++) begin
            ler16(MAP_FC2, 0, g*16, palavra);
            for (lane = 0; lane < 16; lane++) begin
                grupo = g*16 + lane;
                esperado = (grupo < FC2_N) ? padrao(grupo) : 8'h00;
                checks_fc2_16++; checks_total++;
                if (palavra[8*lane +: 8] !== esperado) begin
                    errors_fc2_16++;
                    reportar($sformatf("fc2 faixa %0d pos %0d: esperado %0d, obtido %0d",
                                       g, lane, $signed(esperado),
                                       $signed(palavra[8*lane +: 8])));
                end
            end
        end

        // ---- 4. logits fc3 em INT32 ----
        $display(" fase 4: logits da fc3 em INT32");
        for (i = 0; i < LOGITS_N; i++) begin
            @(negedge clk);
            lg_en = 1'b1; lg_we = 1'b1; lg_addr = i[3:0];
            case (i)
                0: lg_wdata = 32'sh8000_0000;   // INT32_MIN
                1: lg_wdata = 32'sh7fff_ffff;   // INT32_MAX
                2: lg_wdata = -32'sd12345;
                3: lg_wdata = 32'sd0;
                4: lg_wdata = 32'sd1;
                default: lg_wdata = $signed(32'h1234_0000 + i);
            endcase
            @(posedge clk);
        end
        @(negedge clk);
        lg_en = 1'b0; lg_we = 1'b0;
        for (i = 0; i < LOGITS_N; i++) begin
            @(negedge clk);
            lg_prev = lg_data;
            lg_en = 1'b1; lg_we = 1'b0; lg_addr = i[3:0];
            chk_lg++;
            #1;
            checks_lat++; checks_total++;
            if (lg_data !== lg_prev) begin
                errors_lat++;
                reportar($sformatf("latencia logit: saida mudou no mesmo ciclo (%0d)", i));
            end
            @(posedge clk);
            #1;
            lg_dado = lg_data;
            lg_en = 1'b0;
            checks_logits++; checks_total++;
            case (i)
                0: lg_prev = 32'sh8000_0000;
                1: lg_prev = 32'sh7fff_ffff;
                2: lg_prev = -32'sd12345;
                3: lg_prev = 32'sd0;
                4: lg_prev = 32'sd1;
                default: lg_prev = $signed(32'h1234_0000 + i);
            endcase
            if (lg_dado !== lg_prev) begin
                errors_logits++;
                reportar($sformatf("logit %0d: esperado %0d, obtido %0d",
                                   i, lg_prev, lg_dado));
            end
        end

        // ---- 5. retencao e isolamento ----
        $display(" fase 5: retencao e isolamento");
        // Le a posicao-alvo FC2 + 1, tenta escrever nela com wr_en = 0 e rele a
        // MESMA posicao. Se a escrita indevida ocorresse, o valor mudaria.
        ler1(MAP_FC2, 1, dado1);
        dado_alvo = dado1;
        @(negedge clk);
        wr_en = 1'b0; wr_addr = FC2_BASE + 1; wr_data = 8'h5a;
        @(posedge clk); @(negedge clk);
        wr_en = 1'b0;
        ler1(MAP_FC2, 1, dado1);
        checks_ret++; checks_total++;
        if (dado1 !== dado_alvo) begin
            errors_ret++;
            reportar($sformatf("retencao: fc2 pos 1 mudou de %0d para %0d com wr_en = 0",
                               dado_alvo, dado1));
        end

        // Isolamento: grava um byte em fc2 posicao 5 e confere os vizinhos.
        @(negedge clk);
        wr_en = 1'b1; wr_addr = FC2_BASE + 5; wr_data = 8'hc3;
        @(posedge clk); @(negedge clk);
        wr_en = 1'b0;
        ler1(MAP_FC2, 5, dado1);
        checks_ret++; checks_total++;
        if (dado1 !== -8'sd61) begin
            errors_ret++;
            reportar($sformatf("isolamento: fc2 pos 5 deveria ser -61, obtido %0d", dado1));
        end
        ler1(MAP_FC2, 4, dado1);
        checks_ret++; checks_total++;
        if (dado1 !== $signed(padrao(4))) begin
            errors_ret++;
            reportar($sformatf("isolamento: fc2 pos 4 mudou para %0d", dado1));
        end
        ler1(MAP_FC2, 6, dado1);
        checks_ret++; checks_total++;
        if (dado1 !== $signed(padrao(6))) begin
            errors_ret++;
            reportar($sformatf("isolamento: fc2 pos 6 mudou para %0d", dado1));
        end

        // ---- resumo ----
        // Igualdade entre leituras habilitadas (monitor) e conferidas (tasks).
        checks_total += 3;
        if (mon_rd1 !== chk_rd1) begin
            eq_err++;
            reportar($sformatf("porta de 1: %0d leituras habilitadas, %0d conferidas", mon_rd1, chk_rd1));
        end
        if (mon_rd16 !== chk_rd16) begin
            eq_err++;
            reportar($sformatf("porta de 16: %0d leituras habilitadas, %0d conferidas", mon_rd16, chk_rd16));
        end
        if (mon_lg !== chk_lg) begin
            eq_err++;
            reportar($sformatf("logits: %0d leituras habilitadas, %0d conferidas", mon_lg, chk_lg));
        end

        $display("--------------------------------------------------------------");
        $display(" imagem, 1 por ciclo (100 x 784): %8d verificacoes, %d erros", checks_img1, errors_img1);
        $display(" imagem, 16 por ciclo (100 x 1024): %6d canais conferidos, %d erros", checks_img16, errors_img16);
        $display("   dos quais preenchimento:          %6d canais conferidos, %d erros", checks_pad, errors_pad);
        $display(" pool1  1 por ciclo: %4d verificacoes, %d erros", checks_p1, errors_p1);
        $display(" pool1 16 por ciclo: %4d canais conferidos, %d erros", checks_p1_16, errors_p1_16);
        $display(" pool2  1 por ciclo: %4d verificacoes, %d erros", checks_p2, errors_p2);
        $display(" pool2 16 por ciclo: %4d canais conferidos, %d erros", checks_p2_16, errors_p2_16);
        $display(" fc1    1 por ciclo: %4d verificacoes, %d erros", checks_fc1, errors_fc1);
        $display(" fc1   16 por ciclo: %4d canais conferidos, %d erros", checks_fc1_16, errors_fc1_16);
        $display(" fc2    1 por ciclo: %4d verificacoes, %d erros", checks_fc2, errors_fc2);
        $display(" fc2   16 por ciclo: %4d canais conferidos, %d erros", checks_fc2_16, errors_fc2_16);
        $display(" logits INT32:       %4d verificacoes, %d erros", checks_logits, errors_logits);
        $display(" retencao/isolamento:%4d verificacoes, %d erros", checks_ret, errors_ret);
        $display(" latencia:           %6d leituras conferidas, %d erros", checks_lat, errors_lat);
        $display(" leituras habilitadas: rd1=%0d rd16=%0d logits=%0d total=%0d",
                 mon_rd1, mon_rd16, mon_lg, mon_rd1 + mon_rd16 + mon_lg);
        $display(" ciclos simulados: %0d", $time / 10);
        if (total_err == 0) begin
            $display(" *** TEST PASSED (%0d verificacoes, 0 erros) ***", checks_total);
            $display("==============================================================");
            $finish;
        end else begin
            $display(" *** TEST FAILED (%0d erros) ***", total_err);
            $display("==============================================================");
            $fatal(1, "testbench detectou divergencia entre o buffer e o esperado");
        end
    end

endmodule
