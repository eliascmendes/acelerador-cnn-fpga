# Acelerador completo na DE10-Standard: os 20 piores caminhos de setup e os 20
# piores de hold em cada um dos quatro modelos (lento e rápido, 1100 mV, 0 C e
# 85 C), com -detail full_path. Chamado por quartus/compilar.sh no fim do fluxo
# do alvo acelerador, na pasta ASCII do projeto:
#   quartus_sta -t caminhos.tcl
# Gera output_files/acelerador.caminhos.rpt ao lado deste script.
# Premissas: compilação completa já executada (a base do Fitter está em db/) e
# acelerador.sdc com CLOCK_50 e os relógios da PLL (derive_pll_clocks).
set pasta [file dirname [file normalize [info script]]]
set saida [file join $pasta output_files]
file mkdir $saida
set rpt [file join $saida acelerador.caminhos.rpt]
file delete -force $rpt

project_open acelerador
create_timing_netlist
read_sdc
update_timing_netlist

foreach_in_collection opcond [get_available_operating_conditions] {
    set_operating_conditions $opcond -force_dat
    update_timing_netlist
    set modelo [get_operating_conditions_info -display_name $opcond]

    set fh [open $rpt a]
    puts $fh "=============================================================================="
    puts $fh "Modelo: $modelo"
    puts $fh "20 piores caminhos de setup (-setup -npaths 20 -detail full_path)"
    puts $fh "=============================================================================="
    close $fh
    report_timing -setup -npaths 20 -detail full_path -file $rpt -append

    set fh [open $rpt a]
    puts $fh ""
    puts $fh "=============================================================================="
    puts $fh "Modelo: $modelo"
    puts $fh "20 piores caminhos de hold (-hold -npaths 20 -detail full_path)"
    puts $fh "=============================================================================="
    close $fh
    report_timing -hold -npaths 20 -detail full_path -file $rpt -append
}

delete_timing_netlist
project_close
