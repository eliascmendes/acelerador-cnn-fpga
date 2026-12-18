# Acelerador completo na DE10-Standard (M2.5, passo 1, parte 2): restricoes de
# temporizacao. O projeto usa so o relogio de 50 MHz da placa (periodo de
# 20,000 ns) em CLOCK_50, pino PIN_AF14 (manual da DE10-Standard, tabela 3-5,
# p. 20). O nome clk e o que o resumo de quartus/resumo.awk procura nos paineis
# Fmax e Setup do modelo lento (Slow 1100mV 85C).
create_clock -name clk -period 20.000 [get_ports {CLOCK_50}]

# Margem de 200 ps no setup e 100 ps no hold para jitter do oscilador e skew
# de roteamento. O projeto nao tem outro relogio nem PLL; a incerteza cobre
# so a variacao do proprio CLOCK_50. A transferencia e de clk para ele mesmo;
# no hold, -enable_same_physical_edge faz o Timing Analyzer aplicar a margem
# tambem aos caminhos lancados e capturados na mesma borda de subida.
set_clock_uncertainty -setup -from [get_clocks {clk}] -to [get_clocks {clk}] 0.200
set_clock_uncertainty -hold -from [get_clocks {clk}] -to [get_clocks {clk}] -enable_same_physical_edge 0.100

# Entradas assincronas ao relogio:
#   KEY[3:0] botoes com debounce por gatilho Schmitt na placa (manual, secao
#     3.6.1). KEY[0] e o reinicio assincrono do topo e do caminho de dados;
#     KEY[1] passa por dois flip-flops de sincronizacao e por deteccao de borda
#     no proprio topo (rtl/top_de10.sv); KEY[3:2] nao sao usados.
#   SW[9:0] chaves deslizantes sem debounce, operadas a mao (manual, secao
#     3.6.1), usadas como dado quase estatico e amostradas apenas na borda do
#     botao de inicio. Nao ha relacao de tempo com CLOCK_50, por isso o
#     caminho das chaves e dos botoes e tratado como falso caminho.
set_false_path -from [get_ports {KEY[*] SW[*]}]

# Saidas assincronas ao relogio:
#   LEDR[9:0] e HEX0..HEX5 sao indicadores visuais (LEDs e displays de 7
#     segmentos de anodo comum, manual, secao 3.6.2), sem dispositivo externo
#     sincronizado por CLOCK_50. O tempo de resposta percebido e o do olho
#     humano, muito maior que 20 ns, por isso nao ha restricao de atraso de
#     saida a cumprir.
set_false_path -to [get_ports {LEDR[*] HEX0[*] HEX1[*] HEX2[*] HEX3[*] HEX4[*] HEX5[*]}]
