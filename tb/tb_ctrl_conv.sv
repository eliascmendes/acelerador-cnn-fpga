// ============================================================================
// tb_ctrl_conv.sv - Testbench autoverificavel do controlador das convolucoes
//
// Le sim/vetores/ctrl_conv_h2.mem, gerado por
// scripts/cronograma_saidas.py --exportar-h2 (make vetores-ctrl), e compara
// CADA saida do controlador em CADA um dos 32.400 ciclos, a partir do pulso de
// inicio. O indice do ciclo e sempre o numero de ciclos desde o inicio, e nao
// avanca nem para quando busy cai: toda queda de busy e contada como erro e os
// demais campos do mesmo ciclo continuam sendo conferidos.
//
//   camada (layer)          codigo de param_mem: 0 conv1, 1 conv2
//   addr_w                  endereco do peso relativo a camada
//   addr_ind                endereco derivado so do indice do ciclo: e a
//                           referencia independente da troca de filtro, porque
//                           nao usa o campo addr_w do rastro
//   rd16_map                mapa da porta de 16: 0 IMG, 1 POOL1
//   rd16_row                linha global da porta de 16
//   rd16_col                coluna inicial da faixa de 16
//   lane_mask               pistas ativas do grupo
//   mac_clr                 inicio de grupo (primeiro termo, addr_w % K = 0)
//   mac_en                  habilitacao (1 em todos os ciclos de leitura)
//   re_w                    leitura de peso habilitada
//   rd16_en                 leitura de 16 ativacoes habilitada
//   busy                    1 em todos os ciclos de leitura, sem interrupcao
//   done                    0 em todos os ciclos de leitura (valor conhecido,
//                           conferido com !== para reprovar tambem X e Z)
//
// Sao 12 saidas observadas em 13 comparacoes por ciclo de leitura, porque o
// endereco do peso e conferido duas vezes: contra o rastro e contra a
// referencia independente. Cada comparacao tem o seu proprio contador de
// verificacoes; o resumo imprime o numero efetivamente executado, nao uma
// constante.
//
// Formato da palavra de 48 bits lida do arquivo:
//   bits 47:45 camada | 44:33 addr_w | 32:30 rd16_map | 29:23 rd16_row
//   bits 22:16 rd16_col | 15:0 lane_mask
//
// Alem das comparacoes por ciclo, o testbench confere:
//   - as saidas em repouso antes do pulso de inicio;
//   - que o pulso de fim sobe exatamente depois dos 32.400 pedidos, com busy
//     em 0 e as duas leituras (e os comandos das MACs) desabilitadas;
//   - que o pulso dura exatamente 1 ciclo e a volta a zero de tudo;
//   - a cobertura dos pesos a partir de layer, addr_w e re_w OBSERVADOS: os
//     150 enderecos da conv1 e os 2.400 da conv2 tem de ser pedidos ao menos
//     uma vez. O endereco fixo em 0 reprova a cobertura.
// Toda divergencia entra no total de erros e no codigo de saida. A espera pelo
// fim tem limite; o teste falha se done nao subir.
//
// Executar a partir da raiz do projeto (caminho relativo do vetor):
//   make sim-ctrl
// Com -DINJECT_BUG o DUT desloca a coluna do segundo grupo da conv1 em 1 e o
// teste tem de reprovar com codigo de saida 1.
// ============================================================================
`timescale 1ns/1ps

module tb_ctrl_conv;

    localparam int N_CICLOS_1 = 8_400;              // conv1
    localparam int N_CICLOS_2 = 24_000;             // conv2
    localparam int N_CICLOS   = N_CICLOS_1 + N_CICLOS_2;
    localparam int K1         = 25;                 // termos por saida, conv1
    localparam int K2         = 150;                // termos por saida, conv2
    localparam int N_ADDR_1   = 6 * K1;             // 150 pesos da conv1
    localparam int N_ADDR_2   = 16 * K2;            // 2.400 pesos da conv2
    localparam int POR_CANAL_1 = 28 * 2 * K1;       // 1.400 ciclos por canal
    localparam int POR_CANAL_2 = 10 * 1 * K2;       // 1.500 ciclos por canal
    localparam int MAX_ESPERA = N_CICLOS + 8;       // limite para o fim
    localparam int MAX_REPORT = 10;

    // ---------------- DUT ----------------
    logic        clk = 1'b0;
    logic        rst_n;
    logic        start;
    logic        busy;
    logic        done;
    logic [2:0]  layer;
    logic [11:0] addr_w;
    logic        re_w;
    logic        rd16_en;
    logic [2:0]  rd16_map;
    logic [6:0]  rd16_row;
    logic [6:0]  rd16_col;
    logic [15:0] lane_mask;
    logic        mac_clr;
    logic        mac_en;

    ctrl_conv dut (
        .clk(clk), .rst_n(rst_n), .start(start), .busy(busy), .done(done),
        .layer(layer), .addr_w(addr_w), .re_w(re_w),
        .rd16_en(rd16_en), .rd16_map(rd16_map), .rd16_row(rd16_row),
        .rd16_col(rd16_col), .lane_mask(lane_mask),
        .mac_clr(mac_clr), .mac_en(mac_en)
    );

    always #10 clk = ~clk;                  // 50 MHz: 1 ciclo = 20 ns

    // ---------------- rastro de referencia ----------------
    logic [47:0] vetor [0:N_CICLOS-1];

    initial begin
        $readmemh("sim/vetores/ctrl_conv_h2.mem", vetor);
    end

    // ---------------- contagem ----------------
    int erros = 0;
    int erros_camada = 0, erros_addr = 0, erros_addr_ind = 0, erros_mapa = 0;
    int erros_linha  = 0, erros_coluna = 0, erros_mascara = 0, erros_clr = 0;
    int erros_en     = 0, erros_re = 0, erros_rd16 = 0, erros_busy = 0;
    int erros_done   = 0, erros_ciclos = 0, erros_fim = 0;
    int erros_repouso = 0, erros_cobertura = 0;

    // verificacoes efetivamente feitas, por grupo de conferencia
    int v_camada = 0, v_addr = 0, v_addr_ind = 0, v_mapa = 0, v_linha = 0;
    int v_coluna = 0, v_mascara = 0, v_clr = 0, v_en = 0, v_re = 0;
    int v_rd16 = 0, v_busy = 0, v_done = 0;
    int v_fim = 0, v_repouso = 0, v_cobertura = 0;
    int verificacoes = 0;

    int reportados = 0;
    int idx        = 0;     // ciclos desde o inicio, inclusive os com erro

    // cobertura: bit i marca que o endereco i foi PEDIDO (layer, addr_w e
    // re_w observados), com um mapa por camada
    logic [N_ADDR_1-1:0] visto1 = '0;
    logic [N_ADDR_2-1:0] visto2 = '0;

    task automatic falha(input string campo, input int ciclo,
                         input logic [47:0] esperado, input logic [47:0] obtido);
        begin
            if (reportados < MAX_REPORT) begin
                $display("DIVERGENCIA ciclo %0d campo %0s: esperado %012h, obtido %012h",
                         ciclo, campo, esperado, obtido);
                reportados++;
            end
        end
    endtask

    // Saidas de repouso: nada habilitado e nenhum pulso.
    task automatic confere_repouso(input string quando);
        begin
            v_repouso++;
            if (busy !== 1'b0) begin
                erros_repouso++;
                $display("DIVERGENCIA %0s: busy = %0b em repouso", quando, busy);
            end
            v_repouso++;
            if (done !== 1'b0) begin
                erros_repouso++;
                $display("DIVERGENCIA %0s: done = %0b em repouso", quando, done);
            end
            v_repouso++;
            if (re_w !== 1'b0) begin
                erros_repouso++;
                $display("DIVERGENCIA %0s: re_w = %0b em repouso", quando, re_w);
            end
            v_repouso++;
            if (rd16_en !== 1'b0) begin
                erros_repouso++;
                $display("DIVERGENCIA %0s: rd16_en = %0b em repouso", quando, rd16_en);
            end
            v_repouso++;
            if (mac_en !== 1'b0) begin
                erros_repouso++;
                $display("DIVERGENCIA %0s: mac_en = %0b em repouso", quando, mac_en);
            end
            v_repouso++;
            if (mac_clr !== 1'b0) begin
                erros_repouso++;
                $display("DIVERGENCIA %0s: mac_clr = %0b em repouso", quando, mac_clr);
            end
            v_repouso++;
            if (lane_mask !== 16'd0) begin
                erros_repouso++;
                $display("DIVERGENCIA %0s: lane_mask = %04h em repouso", quando, lane_mask);
            end
        end
    endtask

    // Cobertura medida nas saidas observadas, nunca no campo do rastro.
    task automatic marca_cobertura;
        begin
            if (re_w === 1'b1) begin
                if (layer === 3'd0) begin
                    if (int'(addr_w) < N_ADDR_1)
                        visto1[int'(addr_w)] = 1'b1;
                end else if (layer === 3'd1) begin
                    if (int'(addr_w) < N_ADDR_2)
                        visto2[int'(addr_w)] = 1'b1;
                end
            end
        end
    endtask

    // Comparacao de um ciclo de leitura. Sempre roda, inclusive com busy em 0.
    task automatic compara_ciclo(input int i);
        logic [47:0] linha;
        logic [11:0] addr_ind;
        logic        clr_esp;
        int          canal, termo, k;
        begin
            linha = vetor[i];

            // referencia independente: o endereco sai so do indice do ciclo
            if (i < N_CICLOS_1) begin
                canal    = i / POR_CANAL_1;
                termo    = i % K1;
                addr_ind = canal * K1 + termo;
                k        = K1;
            end else begin
                canal    = (i - N_CICLOS_1) / POR_CANAL_2;
                termo    = (i - N_CICLOS_1) % K2;
                addr_ind = canal * K2 + termo;
                k        = K2;
            end
            clr_esp = (int'(linha[44:33]) % k == 0);

            // 1. camada
            v_camada++;
            if (layer !== linha[47:45]) begin
                erros_camada++;
                falha("camada", i, linha, {layer, addr_w, rd16_map, rd16_row, rd16_col, lane_mask});
            end

            // 2. endereco do peso, contra o rastro
            v_addr++;
            if (addr_w !== linha[44:33]) begin
                erros_addr++;
                falha("addr_w", i, linha, {layer, addr_w, rd16_map, rd16_row, rd16_col, lane_mask});
            end

            // 3. endereco do peso, contra a referencia independente
            v_addr_ind++;
            if (addr_w !== addr_ind) begin
                erros_addr_ind++;
                falha("addr_ind", i, {linha[47:45], addr_ind, linha[32:0]},
                      {layer, addr_w, rd16_map, rd16_row, rd16_col, lane_mask});
            end

            // 4. mapa
            v_mapa++;
            if (rd16_map !== linha[32:30]) begin
                erros_mapa++;
                falha("rd16_map", i, linha, {layer, addr_w, rd16_map, rd16_row, rd16_col, lane_mask});
            end

            // 5. linha
            v_linha++;
            if (rd16_row !== linha[29:23]) begin
                erros_linha++;
                falha("rd16_row", i, linha, {layer, addr_w, rd16_map, rd16_row, rd16_col, lane_mask});
            end

            // 6. coluna
            v_coluna++;
            if (rd16_col !== linha[22:16]) begin
                erros_coluna++;
                falha("rd16_col", i, linha, {layer, addr_w, rd16_map, rd16_row, rd16_col, lane_mask});
            end

            // 7. mascara
            v_mascara++;
            if (lane_mask !== linha[15:0]) begin
                erros_mascara++;
                falha("lane_mask", i, linha, {layer, addr_w, rd16_map, rd16_row, rd16_col, lane_mask});
            end

            // 8. inicio de grupo: primeiro termo, addr_w = canal * K
            v_clr++;
            if (mac_clr !== clr_esp) begin
                erros_clr++;
                falha("mac_clr", i, 48'(clr_esp), 48'(mac_clr));
            end

            // 9. habilitacao das MACs
            v_en++;
            if (mac_en !== 1'b1) begin
                erros_en++;
                falha("mac_en", i, 48'd1, 48'(mac_en));
            end

            // 10. leitura de peso
            v_re++;
            if (re_w !== 1'b1) begin
                erros_re++;
                falha("re_w", i, 48'd1, 48'(re_w));
            end

            // 11. leitura de 16 ativacoes
            v_rd16++;
            if (rd16_en !== 1'b1) begin
                erros_rd16++;
                falha("rd16_en", i, 48'd1, 48'(rd16_en));
            end

            // 12. busy durante os ciclos de leitura
            v_busy++;
            if (busy !== 1'b1) begin
                erros_busy++;
                falha("busy", i, 48'd1, 48'(busy));
            end

            // 13. done em 0 durante a leitura: !== reprova X e Z tambem
            v_done++;
            if (done !== 1'b0) begin
                erros_done++;
                if (reportados < MAX_REPORT) begin
                    $display("DIVERGENCIA ciclo %0d campo done: esperado 0, obtido %0b",
                             i, done);
                    reportados++;
                end
            end

            marca_cobertura();
        end
    endtask

    // ---------------- sequencia ----------------
    int passo;
    int fim_ok;
    int k;

    initial begin
        rst_n = 1'b0;
        start = 1'b0;

        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        repeat (2) begin
            @(negedge clk);
            confere_repouso("antes do pulso de inicio");
        end

        start = 1'b1;
        @(negedge clk);                     // esta borda antecede o primeiro ciclo
        start = 1'b0;

        fim_ok = 0;
        idx    = 0;
        for (passo = 0; passo < MAX_ESPERA && !fim_ok; passo = passo + 1) begin
            if (done === 1'b1) begin
                fim_ok = 1;

                // o pulso sobe no ciclo imediatamente seguinte aos 32.400
                // pedidos: aqui idx ja conta os pedidos conferidos
                v_fim++;
                if (idx != N_CICLOS) begin
                    erros_fim++;
                    $display("DIVERGENCIA: done subiu depois de %0d pedidos, esperado %0d",
                             idx, N_CICLOS);
                end
                v_fim++;
                if (busy !== 1'b0) begin
                    erros_fim++;
                    $display("DIVERGENCIA: done = 1 com busy = %0b", busy);
                end
                // nenhuma leitura nem comando pode estar ativo no proprio pulso
                v_fim++;
                if (re_w !== 1'b0) begin
                    erros_fim++;
                    $display("DIVERGENCIA: re_w = %0b no ciclo do pulso done", re_w);
                end
                v_fim++;
                if (rd16_en !== 1'b0) begin
                    erros_fim++;
                    $display("DIVERGENCIA: rd16_en = %0b no ciclo do pulso done", rd16_en);
                end
                v_fim++;
                if (mac_en !== 1'b0) begin
                    erros_fim++;
                    $display("DIVERGENCIA: mac_en = %0b no ciclo do pulso done", mac_en);
                end
                v_fim++;
                if (mac_clr !== 1'b0) begin
                    erros_fim++;
                    $display("DIVERGENCIA: mac_clr = %0b no ciclo do pulso done", mac_clr);
                end
                v_fim++;
                if (lane_mask !== 16'd0) begin
                    erros_fim++;
                    $display("DIVERGENCIA: lane_mask = %04h no ciclo do pulso done", lane_mask);
                end
            end else begin
                // amostragem por ciclo desde o inicio: busy em 0 nao impede
                // a conferencia dos demais campos nem trava o indice
                if (idx >= N_CICLOS) begin
                    v_fim++;
                    erros_ciclos++;
                    if (reportados < MAX_REPORT) begin
                        $display("DIVERGENCIA: ciclo %0d alem dos %0d do rastro",
                                 idx + 1, N_CICLOS);
                        reportados++;
                    end
                end else begin
                    compara_ciclo(idx);
                end
                idx++;
                @(negedge clk);
            end
        end

        v_fim++;
        if (!fim_ok) begin
            erros_fim++;
            $display("DIVERGENCIA: done nao subiu em %0d ciclos apos o inicio", MAX_ESPERA);
        end

        // o pulso de fim dura um ciclo e nao repete; busy continua em 0
        for (k = 1; k <= 2; k = k + 1) begin
            @(negedge clk);
            v_fim++;
            if (done !== 1'b0) begin
                erros_fim++;
                $display("DIVERGENCIA: done = %0b %0d ciclo(s) depois do pulso", done, k);
            end
            v_fim++;
            if (busy !== 1'b0) begin
                erros_fim++;
                $display("DIVERGENCIA: busy = %0b %0d ciclo(s) depois do fim", busy, k);
            end
        end

        // volta a zero dos sinais de leitura e de comando
        v_fim++;
        if (re_w !== 1'b0 || rd16_en !== 1'b0 || mac_en !== 1'b0
            || mac_clr !== 1'b0 || lane_mask !== 16'd0) begin
            erros_fim++;
            $display("DIVERGENCIA: sinais ativos depois do fim (re_w %0b, rd16_en %0b, mac_en %0b, mac_clr %0b, lane_mask %04h)",
                     re_w, rd16_en, mac_en, mac_clr, lane_mask);
        end

        // numero total de ciclos
        v_fim++;
        if (idx != N_CICLOS) begin
            erros_ciclos++;
            $display("DIVERGENCIA: %0d ciclos emitidos, esperado %0d (%0d + %0d)",
                     idx, N_CICLOS, N_CICLOS_1, N_CICLOS_2);
        end

        // cobertura dos pesos, marcada a partir das saidas observadas
        v_cobertura++;
        if (&visto1 !== 1'b1) begin
            erros_cobertura++;
            $display("DIVERGENCIA: conv1 sem pedir todos os %0d pesos (%0d ausentes)",
                     N_ADDR_1, N_ADDR_1 - $countones(visto1));
        end
        v_cobertura++;
        if (&visto2 !== 1'b1) begin
            erros_cobertura++;
            $display("DIVERGENCIA: conv2 sem pedir todos os %0d pesos (%0d ausentes)",
                     N_ADDR_2, N_ADDR_2 - $countones(visto2));
        end

        // ---------------- resumo ----------------
        // O total que decide o codigo de saida e a soma de TODAS as categorias,
        // inclusive ciclos, fim, repouso e cobertura. As verificacoes sao a soma
        // dos contadores efetivamente incrementados, nunca uma constante.
        erros = erros_camada + erros_addr + erros_addr_ind + erros_mapa
              + erros_linha + erros_coluna + erros_mascara + erros_clr
              + erros_en + erros_re + erros_rd16 + erros_busy + erros_done
              + erros_repouso + erros_ciclos + erros_fim + erros_cobertura;

        verificacoes = v_camada + v_addr + v_addr_ind + v_mapa + v_linha
                     + v_coluna + v_mascara + v_clr + v_en + v_re + v_rd16
                     + v_busy + v_done + v_fim + v_repouso + v_cobertura;

        $display(" campo        | verificacoes | erros");
        $display(" camada       | %12d | %5d", v_camada, erros_camada);
        $display(" addr_w       | %12d | %5d", v_addr, erros_addr);
        $display(" addr_ind     | %12d | %5d", v_addr_ind, erros_addr_ind);
        $display(" rd16_map     | %12d | %5d", v_mapa, erros_mapa);
        $display(" rd16_row     | %12d | %5d", v_linha, erros_linha);
        $display(" rd16_col     | %12d | %5d", v_coluna, erros_coluna);
        $display(" lane_mask    | %12d | %5d", v_mascara, erros_mascara);
        $display(" mac_clr      | %12d | %5d", v_clr, erros_clr);
        $display(" mac_en       | %12d | %5d", v_en, erros_en);
        $display(" re_w         | %12d | %5d", v_re, erros_re);
        $display(" rd16_en      | %12d | %5d", v_rd16, erros_rd16);
        $display(" busy         | %12d | %5d", v_busy, erros_busy);
        $display(" done         | %12d | %5d", v_done, erros_done);
        $display(" ciclos/fim   | %12d | %5d", v_fim, erros_ciclos + erros_fim);
        $display(" repouso/cob. | %12d | %5d", v_repouso + v_cobertura,
                 erros_repouso + erros_cobertura);
        $display("--------------------------------------------------------------");
        $display(" ciclos emitidos: %0d (conv1 %0d + conv2 %0d)", idx, N_CICLOS_1, N_CICLOS_2);
        $display("Verificacoes: %0d | Erros: %0d", verificacoes, erros);
        if (erros == 0) begin
            $display(" *** TEST PASSED ***");
            $finish;
        end else begin
            $display(" *** TEST FAILED (%0d erros) ***", erros);
            $fatal(1, "testbench detectou divergencia entre o controlador e o rastro");
        end
    end

endmodule
