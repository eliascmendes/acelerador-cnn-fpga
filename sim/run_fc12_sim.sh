#!/usr/bin/env bash
# Simula o caminho de dados completo conv1 -> conv2 -> fc1 -> fc2 (M2.4, passo
# 3) no Icarus. O modo padrao roda as quatro camadas encadeadas por imagem e
# confere os 20.400 valores das densas (12.000 da fc1 + 8.400 da fc2) contra
# sim/vetores/fc1_ref.mem e sim/vetores/fc2_ref.mem (gerados por
# make vetores-fc1 e make vetores-fc2), alem de conferir o pool2 como
# diagnostico (40.000 valores) contra sim/vetores/pool2_ref.mem. A opcao --bug
# ativa a falha injetada so em rtl/conv_datapath.sv: no modo padrao, o M0 das
# densas e trocado (fc1 usa M0_FC2 e fc2 usa M0_FC1), as convolucoes e o pool2
# ficam corretos e fc1/fc2 divergem. Os demais modulos sao compilados sem a
# macro, para que a contagem de erros seja a da falha injetada e nao a de
# todas as falhas do projeto somadas. O script registra a saida das ferramentas
# em sim/logs/ e devolve o codigo do vvp apos a simulacao.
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
binario="sim/build/fc12_${modo}.vvp"
log="sim/logs/fc12_${modo}.log"
fontes=(rtl/mac_int8.sv rtl/param_mem.sv rtl/act_buf.sv rtl/ctrl_conv.sv
        rtl/ctrl_dense.sv rtl/requant.sv rtl/conv_datapath.sv tb/tb_fc12.sv)
preproc="sim/build/conv_datapath_fc12_bug.sv"
compilar=(iverilog -g2012)

{
    date '+Data: %Y-%m-%dT%H:%M:%S%:z'
    iverilog -V | sed -n '1p'
} > "$log"

if [[ $modo == bug ]]; then
    # so o alvo recebe a macro; o resto do projeto fica identico ao de sim-fc12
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
