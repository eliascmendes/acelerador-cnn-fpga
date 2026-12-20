// ============================================================================
// clk_core.sv - Relogio do nucleo do acelerador
// TCC: Acelerador de Redes Neurais Quantizadas em FPGA (meta M2.5, temporizacao
//      a 100 MHz)
//
//   Involucro da PLL que gera o relogio do nucleo a partir do CLOCK_50 da
//   placa. Na sintese instancia pll_core (IP altera_pll, gerado por
//   quartus/gerar_pll.sh em quartus/acelerador/pll/); a frequencia do nucleo e
//   definida somente naquele script. Na simulacao com o Icarus (macro
//   predefinida __ICARUS__) o CLOCK_50 passa direto e locked vale 1: os bancos
//   contam ciclos, que nao dependem da frequencia.
//
// Interface:
//   clk_in   CLOCK_50 da placa (50 MHz)
//   clk_out  relogio do nucleo
//   locked   1 quando a PLL esta travada; enquanto 0, o topo mantem o nucleo
//            em reinicio (rtl/top_de10.sv)
//
// Premissas:
//   - A PLL nao e reiniciada por botao (rst preso em 0): KEY[0] reinicia so a
//     logica, pelo sincronizador do topo.
//   - locked e assincrono ao relogio de saida; quem o usa sincroniza.
// ============================================================================
`timescale 1ns/1ps

module clk_core (
    input  logic clk_in,
    output logic clk_out,
    output logic locked
);

`ifdef __ICARUS__
    assign clk_out = clk_in;
    assign locked  = 1'b1;
`else
    pll_core u_pll (
        .refclk  (clk_in),
        .rst     (1'b0),
        .outclk_0(clk_out),
        .locked  (locked)
    );
`endif

endmodule
