// ============================================================================
// tb_top_de10.sv - Testbench autoverificavel do topo da DE10-Standard
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.5, passo 1)
//
//   Para cada uma das 100 imagens de mem/test_images.mem:
//     1. seleciona a imagem pelas chaves SW[6:0] e aperta o botao de inicio
//        KEY[1] (ativo em nivel baixo, com pulsos limpos);
//     2. espera LEDR[1] (ocupado) subir e depois LEDR[2] (pronto) voltar;
//     3. confere a classe prevista contra mem/test_pred_int8.mem (no registro
//        interno do topo e no display HEX5);
//     4. confere o contador de ciclos da inferencia = 36.432 nos 32 bits
//        internos e nos quatro displays HEX3..HEX0 (36.432 = 0x8E50);
//     5. confere os padroes de segmentos: HEX5 (classe), HEX4 (apagado) e
//        HEX3..HEX0 (contador), com os 7 bits ativos em nivel baixo e o mapa
//        do manual da DE10-Standard (figura 3-18: bit 0 = a, bit 6 = g);
//     6. confere LEDR[0] = 0 (indice valido), LEDR[1] = 0 (ocioso) e
//        LEDR[2] = 1 (pronto).
//   Sao 12 verificacoes por imagem: subida de ocupado, classe, contador,
//   seis displays e tres LEDs (100 x 12 = 1.200).
//
//   Provas adicionais:
//     - imagem 0 com KEY[1] segurado em nivel baixo durante toda a inferencia:
//       a borda e unica, o topo nao reinicia sozinho depois do done enquanto o
//       botao continua pressionado nem ao soltar (2 verificacoes);
//     - indice invalido (SW[6:0] = 100 e 127): o toque nao inicia, LEDR[0]
//       acende, o topo continua pronto e os displays e o contador preservam a
//       ultima inferencia (11 verificacoes por indice, 22 no total);
//     - imagem 99 valida depois dos indices invalidos: LEDR[0] apaga e a
//       inferencia sai igual a referencia (12 verificacoes);
//     - reset: logo depois de soltar KEY[0], topo pronto, classe 0, contador
//       0 e displays de classe e contador em zero (7 verificacoes);
//     - PLL sem trava no meio de uma inferencia (sinal locked forcado em 0): o
//       reinicio entra sem borda de relogio, aborta a inferencia, zera classe e
//       contador e nao aceita inicio; com locked de volta, o reinicio so sai na
//       segunda borda, e a inferencia seguinte sai igual a referencia (25
//       verificacoes).
//
//   Total de verificacoes: 1.268. O banco imprime a contagem de verificacoes
//   e de erros e termina com codigo de saida 0 do vvp somente com 0 erros.
//
//   Injecao de falha: compilar so rtl/top_de10.sv com -DINJECT_BUG (o caminho
//   de dados fica sem a macro). O decodificador de 7 segmentos apaga o
//   segmento g em todos os displays; classe, contador e LEDs continuam certos,
//   mas os padroes de segmentos que usam o segmento central divergem (no
//   contador, HEX3 a HEX1, com 8, E e 5) e o teste reprova com codigo 1.
//
// Executar a partir da raiz do projeto:
//   iverilog -g2012 -o sim/build/top_ok.vvp rtl/mac_int8.sv rtl/param_mem.sv \
//       rtl/act_buf.sv rtl/ctrl_conv.sv rtl/ctrl_dense.sv rtl/requant.sv \
//       rtl/conv_datapath.sv rtl/clk_core.sv rtl/top_de10.sv tb/tb_top_de10.sv
//   vvp sim/build/top_ok.vvp
// ============================================================================
`timescale 1ns/1ps

module tb_top_de10;

    localparam int N_IMG        = 100;
    localparam int IMG_N        = 784;
    localparam int CICLOS_IMG   = 36432;            // 0x8E50
    localparam int LIMITE_BUSY  = 200;              // bordas para ocupar
    localparam int LIMITE_FIM   = 40000;            // bordas ate o pronto
    localparam int MAX_REPORT   = 20;

    // ---------------- DUT ----------------
    logic        clk = 1'b0;
    logic [3:0]  KEY;
    logic [9:0]  SW;
    logic [6:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5;
    logic [9:0]  LEDR;

    top_de10 #(
        .IMG_FILE("mem/test_images.mem")
    ) dut (
        .CLOCK_50(clk),
        .KEY     (KEY),
        .SW      (SW),
        .HEX0    (HEX0),
        .HEX1    (HEX1),
        .HEX2    (HEX2),
        .HEX3    (HEX3),
        .HEX4    (HEX4),
        .HEX5    (HEX5),
        .LEDR    (LEDR)
    );

    // Na simulacao clk_core deixa o CLOCK_50 passar direto: os ciclos contados
    // sao os do relogio do nucleo, qualquer que seja a frequencia da PLL.
    always #10 clk = ~clk;                           // 50 MHz

    // ---------------- vetores ----------------
    logic [7:0] exp_pred [0:N_IMG-1];

    // ---------------- contabilidade ----------------
    int erros            = 0;
    int verificacoes     = 0;
    int erros_reportados = 0;

    task automatic erro(input string msg);
        erros++;
        if (erros_reportados < MAX_REPORT) begin
            $display("DIVERGENCIA: %s", msg);
            erros_reportados++;
        end
    endtask

    task automatic verifica(input bit ok, input string msg);
        verificacoes++;
        if (!ok) erro(msg);
    endtask

    // Decodificador esperado do banco, independente do RTL: 7 bits ativos em
    // nivel baixo, bit 0 = a (topo) ... bit 6 = g (centro), figura 3-18.
    function automatic logic [6:0] seg_esp(input logic [3:0] d);
        case (d)
            4'h0: seg_esp = 7'b1000000;
            4'h1: seg_esp = 7'b1111001;
            4'h2: seg_esp = 7'b0100100;
            4'h3: seg_esp = 7'b0110000;
            4'h4: seg_esp = 7'b0011001;
            4'h5: seg_esp = 7'b0010010;
            4'h6: seg_esp = 7'b0000010;
            4'h7: seg_esp = 7'b1111000;
            4'h8: seg_esp = 7'b0000000;
            4'h9: seg_esp = 7'b0010000;
            4'hA: seg_esp = 7'b0001000;
            4'hB: seg_esp = 7'b0000011;
            4'hC: seg_esp = 7'b1000110;
            4'hD: seg_esp = 7'b0100001;
            4'hE: seg_esp = 7'b0000110;
            4'hF: seg_esp = 7'b0001110;
            default: seg_esp = 7'b1111111;
        endcase
    endfunction

    // ---------------- estimulos ----------------
    task automatic seleciona(input int n);
        @(negedge clk);
        SW = {3'b000, n[6:0]};
    endtask

    // Pulsa KEY[1] (nivel baixo) por algumas bordas e solta.
    task automatic toca_inicio();
        @(negedge clk);
        KEY[1] = 1'b0;
        repeat (4) @(negedge clk);
        KEY[1] = 1'b1;
    endtask

    // Espera LEDR[1] subir e LEDR[2] voltar a 1 (fim da inferencia).
    // Devolve a contagem de bordas entre a subida de ocupado e o pronto.
    task automatic espera_fim(input int n, output int bordas);
        int t;
        bit subiu;
        subiu = 1'b0;
        t = 0;
        while (LEDR[1] !== 1'b1 && t < LIMITE_BUSY) begin
            @(negedge clk);
            t++;
        end
        if (LEDR[1] !== 1'b1) begin
            verifica(1'b0, $sformatf("img %0d: LEDR[1] (ocupado) nao subiu", n));
        end else begin
            subiu = 1'b1;
            verifica(1'b1, "");
        end
        t = 0;
        while (LEDR[2] !== 1'b1 && t < LIMITE_FIM) begin
            @(negedge clk);
            t++;
        end
        bordas = t;
        if (LEDR[2] !== 1'b1) begin
            verifica(1'b0, $sformatf("img %0d: LEDR[2] (pronto) nao voltou em %0d bordas",
                                     n, LIMITE_FIM));
        end
    endtask

    task automatic confere_resultado(input int n);
        logic [3:0] e;
        logic [6:0] seg_e;
        e     = exp_pred[n][3:0];
        seg_e = seg_esp(e);
        verifica(dut.classe === e,
                 $sformatf("img %0d: classe interna = %0d, esperado %0d", n, dut.classe, e));
        verifica(dut.ciclos === 32'(CICLOS_IMG),
                 $sformatf("img %0d: contador = %0d, esperado %0d", n, dut.ciclos, CICLOS_IMG));
        verifica(HEX5 === seg_e,
                 $sformatf("img %0d: HEX5 = %b, esperado %b (classe %0d)", n, HEX5, seg_e, e));
        verifica(HEX4 === 7'b1111111,
                 $sformatf("img %0d: HEX4 = %b, esperado apagado", n, HEX4));
        verifica(HEX3 === seg_esp(4'h8),
                 $sformatf("img %0d: HEX3 = %b, esperado %b", n, HEX3, seg_esp(4'h8)));
        verifica(HEX2 === seg_esp(4'hE),
                 $sformatf("img %0d: HEX2 = %b, esperado %b", n, HEX2, seg_esp(4'hE)));
        verifica(HEX1 === seg_esp(4'h5),
                 $sformatf("img %0d: HEX1 = %b, esperado %b", n, HEX1, seg_esp(4'h5)));
        verifica(HEX0 === seg_esp(4'h0),
                 $sformatf("img %0d: HEX0 = %b, esperado %b", n, HEX0, seg_esp(4'h0)));
        verifica(LEDR[0] === 1'b0, $sformatf("img %0d: LEDR[0] = %b, esperado 0", n, LEDR[0]));
        verifica(LEDR[1] === 1'b0, $sformatf("img %0d: LEDR[1] = %b, esperado 0", n, LEDR[1]));
        verifica(LEDR[2] === 1'b1, $sformatf("img %0d: LEDR[2] = %b, esperado 1", n, LEDR[2]));
    endtask

    task automatic corre_imagem(input int n);
        int bordas;
        seleciona(n);
        toca_inicio();
        espera_fim(n, bordas);
        confere_resultado(n);
    endtask

    // ---------------- fluxo principal ----------------
    initial begin
        KEY = 4'b1111;
        SW  = 10'd0;

        $readmemh("mem/test_pred_int8.mem", exp_pred);
        if (^exp_pred[0] === 1'bx || ^exp_pred[N_IMG-1] === 1'bx) begin
            $display("FATAL: vetores de predicao nao foram lidos");
            $fatal(1);
        end

        // Reset por KEY[0] ativo em nivel baixo.
        KEY[0] = 1'b0;
        repeat (4) @(negedge clk);
        KEY[0] = 1'b1;
        repeat (4) @(negedge clk);

        verifica(LEDR[2] === 1'b1, $sformatf("reset: LEDR[2] = %b, esperado 1", LEDR[2]));
        verifica(LEDR[1] === 1'b0, $sformatf("reset: LEDR[1] = %b, esperado 0", LEDR[1]));
        verifica(LEDR[0] === 1'b0, $sformatf("reset: LEDR[0] = %b, esperado 0", LEDR[0]));
        verifica(dut.classe === 4'd0, $sformatf("reset: classe = %0d, esperado 0", dut.classe));
        verifica(dut.ciclos === 32'd0, $sformatf("reset: contador = %0d, esperado 0", dut.ciclos));
        verifica(HEX5 === seg_esp(4'h0), $sformatf("reset: HEX5 = %b, esperado %b", HEX5, seg_esp(4'h0)));
        verifica(HEX0 === seg_esp(4'h0), $sformatf("reset: HEX0 = %b, esperado %b", HEX0, seg_esp(4'h0)));

        $display("Topo da DE10-Standard com as 100 imagens no chip:");
        $display("  imagem pelas chaves SW[6:0] (0 a 99), inicio por KEY[1]");
        $display("  contador esperado por imagem: %0d = 0x8E50", CICLOS_IMG);
        $display("  HEX3 esperado = %b (8), HEX2 = %b (E), HEX1 = %b (5), HEX0 = %b (0)",
                 seg_esp(4'h8), seg_esp(4'hE), seg_esp(4'h5), seg_esp(4'h0));

        // 100 imagens; a imagem 0 roda com KEY[1] segurado ate depois do fim.
        begin
            int bordas;
            seleciona(0);
            @(negedge clk);
            KEY[1] = 1'b0;
            espera_fim(0, bordas);
            repeat (20) @(negedge clk);
            verifica(LEDR[1] === 1'b0 && LEDR[2] === 1'b1,
                     $sformatf("img 0: com KEY[1] segurado o topo reiniciou (LEDR[1] = %b, LEDR[2] = %b)",
                               LEDR[1], LEDR[2]));
            KEY[1] = 1'b1;
            repeat (10) @(negedge clk);
            verifica(LEDR[1] === 1'b0 && LEDR[2] === 1'b1,
                     $sformatf("img 0: soltar KEY[1] gerou inicio espurio (LEDR[1] = %b, LEDR[2] = %b)",
                               LEDR[1], LEDR[2]));
            confere_resultado(0);
        end

        for (int n = 1; n < N_IMG; n++) begin
            corre_imagem(n);
        end

        // Indices invalidos: 100 e 127 nao iniciam e acendem LEDR[0]; os
        // displays e o contador preservam o resultado da imagem 99.
        begin
            int invalidos [0:1];
            invalidos[0] = 100;
            invalidos[1] = 127;
            for (int k = 0; k < 2; k++) begin
                int idx;
                logic [3:0] e;
                idx = invalidos[k];
                e   = exp_pred[99][3:0];
                seleciona(idx);
                toca_inicio();
                repeat (20) @(negedge clk);
                verifica(LEDR[0] === 1'b1,
                         $sformatf("indice %0d: LEDR[0] = %b, esperado 1", idx, LEDR[0]));
                verifica(LEDR[1] === 1'b0,
                         $sformatf("indice %0d: LEDR[1] = %b, esperado 0", idx, LEDR[1]));
                verifica(LEDR[2] === 1'b1,
                         $sformatf("indice %0d: LEDR[2] = %b, esperado 1", idx, LEDR[2]));
                verifica(dut.classe === e,
                         $sformatf("indice %0d: classe = %0d, esperado %0d (imagem 99)", idx, dut.classe, e));
                verifica(dut.ciclos === 32'(CICLOS_IMG),
                         $sformatf("indice %0d: contador = %0d, esperado %0d", idx, dut.ciclos, CICLOS_IMG));
                verifica(HEX5 === seg_esp(e),
                         $sformatf("indice %0d: HEX5 = %b, esperado %b", idx, HEX5, seg_esp(e)));
                verifica(HEX4 === 7'b1111111,
                         $sformatf("indice %0d: HEX4 = %b, esperado apagado", idx, HEX4));
                verifica(HEX3 === seg_esp(4'h8),
                         $sformatf("indice %0d: HEX3 = %b, esperado %b", idx, HEX3, seg_esp(4'h8)));
                verifica(HEX2 === seg_esp(4'hE),
                         $sformatf("indice %0d: HEX2 = %b, esperado %b", idx, HEX2, seg_esp(4'hE)));
                verifica(HEX1 === seg_esp(4'h5),
                         $sformatf("indice %0d: HEX1 = %b, esperado %b", idx, HEX1, seg_esp(4'h5)));
                verifica(HEX0 === seg_esp(4'h0),
                         $sformatf("indice %0d: HEX0 = %b, esperado %b", idx, HEX0, seg_esp(4'h0)));
            end
        end

        // Imagem 99 valida depois dos invalidos: LEDR[0] apaga.
        corre_imagem(99);

        // PLL sem trava no meio de uma inferencia: o reinicio do nucleo entra
        // sem esperar o relogio e so e liberado em sincronia com ele.
        seleciona(0);
        toca_inicio();
        repeat (1000) @(negedge clk);
        verifica(LEDR[1] === 1'b1,
                 $sformatf("locked: inferencia nao estava em andamento (LEDR[1] = %b)", LEDR[1]));
        force dut.pll_locked = 1'b0;
        #3;                                          // antes da proxima borda
        verifica(dut.rst_n === 1'b0,
                 $sformatf("locked = 0: reinicio = %b sem borda de relogio, esperado 0", dut.rst_n));
        repeat (2) @(negedge clk);
        verifica(LEDR[1] === 1'b0, $sformatf("locked = 0: LEDR[1] = %b, esperado 0", LEDR[1]));
        verifica(LEDR[2] === 1'b1, $sformatf("locked = 0: LEDR[2] = %b, esperado 1", LEDR[2]));
        verifica(dut.classe === 4'd0, $sformatf("locked = 0: classe = %0d, esperado 0", dut.classe));
        verifica(dut.ciclos === 32'd0, $sformatf("locked = 0: contador = %0d, esperado 0", dut.ciclos));
        verifica(HEX5 === seg_esp(4'h0), $sformatf("locked = 0: HEX5 = %b, esperado %b", HEX5, seg_esp(4'h0)));
        verifica(HEX0 === seg_esp(4'h0), $sformatf("locked = 0: HEX0 = %b, esperado %b", HEX0, seg_esp(4'h0)));
        toca_inicio();
        repeat (20) @(negedge clk);
        verifica(LEDR[1] === 1'b0,
                 $sformatf("locked = 0: o topo aceitou inicio (LEDR[1] = %b)", LEDR[1]));
        verifica(dut.ciclos === 32'd0,
                 $sformatf("locked = 0: contador = %0d depois do toque, esperado 0", dut.ciclos));
        @(negedge clk);
        force dut.pll_locked = 1'b1;
        #1;
        release dut.pll_locked;
        verifica(dut.rst_n === 1'b0,
                 $sformatf("locked = 1: reinicio liberado sem borda (rst_n = %b)", dut.rst_n));
        @(negedge clk);
        verifica(dut.rst_n === 1'b0,
                 $sformatf("locked = 1: reinicio liberado na primeira borda (rst_n = %b)", dut.rst_n));
        @(negedge clk);
        verifica(dut.rst_n === 1'b1,
                 $sformatf("locked = 1: reinicio nao liberado na segunda borda (rst_n = %b)", dut.rst_n));
        corre_imagem(0);

        $display("");
        $display("indice invalido (SW[6:0] = 100 e 127): nao inicia, LEDR[0] = 1,");
        $display("  displays e contador preservados; inicio valido apaga LEDR[0]");
        $display("botao segurado (imagem 0): um unico inicio por toque");
        $display("PLL sem trava (locked = 0) no meio da inferencia: reinicio imediato,");
        $display("  liberacao na segunda borda e inferencia seguinte igual a referencia");
        $display("Verificacoes: %0d | Erros: %0d", verificacoes, erros);
        if (erros == 0) begin
            $display(" *** TEST PASSED ***");
        end else begin
            $display(" *** TEST FAILED (%0d erros) ***", erros);
            $fatal(1, "testbench detectou divergencia no topo da DE10-Standard");
        end
        $finish;
    end

endmodule
