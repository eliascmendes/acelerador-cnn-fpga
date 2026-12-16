#!/usr/bin/env bash
# Simula o caminho de dados das convolucoes da conv1 e da conv2 (M2.4, passo 2)
# no Icarus. O recorte do banco (CONV1_ONLY = 0 e DENSE_EN = 0) roda as duas camadas encadeadas por imagem e confere
# os 40.000 valores do pool2 contra sim/vetores/pool2_ref.mem (gerado por
# make vetores-pool2). A opcao --bug ativa a falha injetada so em
# rtl/conv_datapath.sv: no recorte CONV1_ONLY = 0 e DENSE_EN = 0, a conv2 requantiza com o M0 da
# conv1, o pool1 continua correto e o pool2 diverge. Os demais modulos sao
# compilados sem a macro, para que a contagem de erros seja a da falha
# injetada e nao a de todas as falhas do projeto somadas.
# O script registra a saida das ferramentas em sim/logs/ e devolve o codigo do
# vvp apos a simulacao.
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
binario="sim/build/conv2_${modo}.vvp"
log="sim/logs/conv2_${modo}.log"
fontes=(rtl/mac_int8.sv rtl/param_mem.sv rtl/act_buf.sv rtl/ctrl_conv.sv
        rtl/ctrl_dense.sv rtl/requant.sv rtl/conv_datapath.sv tb/tb_conv2.sv)
preproc="sim/build/conv_datapath_bug.sv"
compilar=(iverilog -g2012)

{
    date '+Data: %Y-%m-%dT%H:%M:%S%:z'
    iverilog -V | sed -n '1p'
} > "$log"

if [[ $modo == bug ]]; then
    # so o alvo recebe a macro; o resto do projeto fica identico ao de sim-conv2
    printf 'Pre-processamento da falha injetada: iverilog -E -g2012 -DINJECT_BUG -o %s rtl/conv_datapath.sv\n' \
        "$preproc" >> "$log"
    if ! iverilog -E -g2012 -DINJECT_BUG -o "$preproc" rtl/conv_datapath.sv 2>> "$log"; then
        cat "$log" >&2
        exit 2
    fi
    fontes=("${fontes[@]/rtl\/conv_datapath.sv/$preproc}")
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
