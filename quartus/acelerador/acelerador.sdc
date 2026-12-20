# Acelerador completo na DE10-Standard (M2.5): restricoes de temporizacao. A
# entrada e o relogio de 50 MHz da placa (periodo de 20,000 ns) em CLOCK_50,
# pino PIN_AF14 (manual da DE10-Standard, tabela 3-5, p. 20). O nucleo roda no
# relogio de saida da PLL (rtl/clk_core.sv; frequencia definida em
# quartus/gerar_pll.sh).
create_clock -name CLOCK_50 -period 20.000 [get_ports {CLOCK_50}]

# Cria os relogios da PLL (VCO e contador de saida) a partir da configuracao do
# IP. O relogio do nucleo e o do contador de saida (nome terminado em
# "PLL_OUTPUT_COUNTER|divclk"), o que o resumo de quartus/resumo.awk e a
# conferencia de quartus/compilar.sh procuram nos paineis do Timing Analyzer.
derive_pll_clocks

# Incerteza calculada pelo Timing Analyzer (jitter e compensacao da PLL), no
# lugar da margem fixa de 200 ps no setup e 100 ps no hold usada enquanto o
# nucleo rodava direto no CLOCK_50.
derive_clock_uncertainty

# Entradas assincronas ao relogio:
#   KEY[3:0] botoes com debounce por gatilho Schmitt na placa (manual, secao
#     3.6.1). KEY[0] e o reinicio do topo e do caminho de dados (assercao
#     assincrona, liberacao sincronizada no topo por dois flip-flops);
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
#     sincronizado pelo relogio. O tempo de resposta percebido e o do olho
#     humano, muito maior que o periodo do relogio, por isso nao ha restricao
#     de atraso de saida a cumprir.
set_false_path -to [get_ports {LEDR[*] HEX0[*] HEX1[*] HEX2[*] HEX3[*] HEX4[*] HEX5[*]}]
