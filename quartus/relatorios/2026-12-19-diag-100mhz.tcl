# Diagnóstico dos 100 MHz: destinos com folga de setup negativa no netlist da
# compilação de referência a 50 MHz, com o período do relógio trocado para
# 10 ns. Usa só o quartus_sta: nada é recompilado. Modelos lentos (1100 mV,
# 85 °C e 0 °C), um pior caminho por destino.
#
# Uso, numa CÓPIA da pasta da compilação de referência (a do log
# entrada/2026-12-19-quartus-acelerador-5.txt, linha "Pasta desta execução"):
#   cd <copia>/quartus/acelerador
#   quartus_sta -t <repositorio>/quartus/relatorios/2026-12-19-diag-100mhz.tcl
#
# Saídas, na pasta corrente: diag-100mhz.sdc (o .sdc da referência com o
# período trocado) e diag-100mhz-caminhos.rpt (folga, origem e destino de cada
# caminho). A contagem e a tabela por grupo saem na saída padrão.

set f [open acelerador.sdc r]
set sdc [read $f]
close $f
if {[regsub -- {-period 20\.000} $sdc {-period 10.000} sdc] != 1} {
    error "acelerador.sdc sem o periodo de 20.000 ns esperado"
}
set f [open diag-100mhz.sdc w]
puts -nonewline $f $sdc
close $f

# Grupos, na ordem de teste: {nome, padrão da origem, padrão do destino}, com
# expressões regulares sobre o nome do nó. Um caminho conta no primeiro grupo
# que casar; os que não casam com nenhum saem em "outros".
set grupos [list \
    {{banco M10K do act_buf -> acumulador da MAC} {u_act\|act_bank.*ram} {u_mac\|acc\[}} \
    {{indice do escoamento -> escrita no act_buf} {drain_ch\[} {u_act\|act_bank}} \
    {{ctrl_dense|layer_r -> ROM de pesos} {u_dense\|layer_r} {u_param\|}} \
    {{requant|m0_r -> requant|prod_r} {u_rq\|m0_r\[} {u_rq\|prod_r\[}} \
    {{ctrl_conv|ky_r -> endereco de leitura do act_buf} {u_ctrl\|ky_r} {u_act\|act_bank}} \
    {{d_s2_layer -> requant|soma_r} {d_s2_layer\[} {u_rq\|soma_r\[}} \
    {{ctrl_dense|estado -> escrita no act_buf} {u_dense\|estado} {u_act\|act_bank}} \
    {{img_mem -> dado de escrita do act_buf} {img_mem} {u_act\|act_bank}} \
    {{d_s2_layer -> multiplicador do requant} {d_s2_layer\[} {u_rq\|Mult}} \
    {{requant|y -> prow} {u_rq\|y\[} {prow\[}} \
    {{ROM de vies -> bias_d} {u_param\|bias_rom} {bias_d\[}} \
    {{bias_r -> requant|soma_r} {bias_r\[} {u_rq\|soma_r\[}} \
]

project_open acelerador
create_timing_netlist
read_sdc diag-100mhz.sdc
update_timing_netlist

set rpt [open diag-100mhz-caminhos.rpt w]
foreach_in_collection opcond [get_available_operating_conditions] {
    set modelo [get_operating_conditions_info -display_name $opcond]
    if {![string match "Slow*" $modelo]} { continue }
    set_operating_conditions $opcond -force_dat
    update_timing_netlist

    array unset n
    array unset pior
    set total 0
    set minimo 0.0
    puts $rpt "Modelo: $modelo (folga em ns; origem -> destino)"
    foreach_in_collection p [get_timing_paths -setup -npaths 100000 -nworst 1 -less_than_slack 0.0] {
        set folga [get_path_info $p -slack]
        set de    [get_node_info -name [get_path_info $p -from]]
        set para  [get_node_info -name [get_path_info $p -to]]
        puts $rpt "$folga  $de -> $para"
        set grupo outros
        foreach g $grupos {
            lassign $g nome re_de re_para
            if {[regexp -- $re_de $de] && [regexp -- $re_para $para]} {
                set grupo $nome
                break
            }
        }
        incr total
        incr n($grupo)
        if {![info exists pior($grupo)] || $folga < $pior($grupo)} { set pior($grupo) $folga }
        if {$folga < $minimo} { set minimo $folga }
    }
    puts $rpt ""

    puts "DIAG Modelo: $modelo"
    puts [format "DIAG destinos com folga de setup negativa a 10 ns: %d, pior %.3f ns" $total $minimo]
    puts "DIAG pior folga (ns) | destinos | grupo"
    set linhas {}
    foreach g [array names n] { lappend linhas [list $pior($g) $n($g) $g] }
    foreach l [lsort -real -index 0 $linhas] {
        lassign $l folga qtd nome
        puts [format "DIAG %8.3f | %4d | %s" $folga $qtd $nome]
    }
}
close $rpt

delete_timing_netlist
project_close
