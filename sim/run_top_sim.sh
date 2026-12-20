#!/usr/bin/env bash
# Simula o topo da DE10-Standard (M2.5, passo 1) no Icarus: as 100 imagens de
# mem/test_images.mem numa memoria no chip, selecao por SW[6:0], inicio por
# KEY[1], classe prevista contra mem/test_pred_int8.mem, contador de 36.432
# ciclos por imagem e padroes dos displays de 7 segmentos. A opcao --bug ativa
# a falha injetada so em rtl/top_de10.sv: o decodificador apaga o segmento g em
# todos os displays; classe, contador e LEDs ficam corretos e os padroes de
# segmentos divergem. Os demais modulos sao compilados sem a macro, para que a
# contagem de erros seja a da falha injetada no topo. O script registra a
# saida das ferramentas em sim/logs/ e devolve o codigo do vvp.
set -euo pipefail

modo=ok
if [[ $# -eq 1 && $1 == --bug ]]; then
    modo=bug
elif [[ $# -ne 0 ]]; then
    echo "Uso: $0 [--bug]" >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
mkdir -p sim/build sim/logs
binario="sim/build/top_de10_${modo}.vvp"
log="sim/logs/top_de10_${modo}.log"
fontes=(rtl/mac_int8.sv rtl/param_mem.sv rtl/act_buf.sv rtl/ctrl_conv.sv
        rtl/ctrl_dense.sv rtl/requant.sv rtl/conv_datapath.sv
        rtl/clk_core.sv rtl/top_de10.sv tb/tb_top_de10.sv)
preproc="sim/build/top_de10_bug.sv"
compilar=(iverilog -g2012)

{
    date '+Data: %Y-%m-%dT%H:%M:%S%:z'
    iverilog -V | sed -n '1p'
} > "$log"

if [[ $modo == bug ]]; then
    # so o topo recebe a macro; o caminho de dados fica identico ao de sim-top
    printf 'Pre-processamento da falha injetada: iverilog -E -g2012 -DINJECT_BUG -o %s rtl/top_de10.sv\n' \
        "$preproc" >> "$log"
    if ! iverilog -E -g2012 -DINJECT_BUG -o "$preproc" rtl/top_de10.sv 2>> "$log"; then
        cat "$log" >&2
        exit 2
    fi
    fontes=("${fontes[@]/rtl\/top_de10.sv/$preproc}")
fi

compilar+=(-o "$binario" "${fontes[@]}")
simular=(vvp "$binario")

{
    printf 'Compilação:'
    printf ' %q' "${compilar[@]}"
    printf '\nSimulação:'
    printf ' %q' "${simular[@]}"
    printf '\n'
} >> "$log"

if ! "${compilar[@]}" >> "$log" 2>&1; then
    cat "$log" >&2
    exit 2
fi
codigo=0
"${simular[@]}" >> "$log" 2>&1 || codigo=$?
printf 'Código de saída do vvp: %d\n' "$codigo" >> "$log"
cat "$log"
exit "$codigo"
