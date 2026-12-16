#!/usr/bin/env bash
# Simula o caminho de dados da conv1 (M2.4, passo 1) no Icarus.
# A opcao --bug ativa a janela de pooling deslocada em 1 pista, e somente em
# rtl/conv_datapath.sv: o arquivo e pre-processado com -DINJECT_BUG e os demais
# modulos sao compilados sem a macro, para que a contagem de erros seja a da
# falha injetada e nao a de todas as falhas do projeto somadas.
# O testbench le mem/test_images.mem e sim/vetores/pool1_ref.mem (gerado por
# make -C sw vetores-pool1) e confere os 117.600 valores do pool1 nas 100
# imagens, alem dos 1.176 bytes gravados, do pulso unico de done, da ocupacao
# sem lacuna e do start espurio ignorado por imagem.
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
binario="sim/build/conv1_${modo}.vvp"
log="sim/logs/conv1_${modo}.log"
fontes=(rtl/mac_int8.sv rtl/param_mem.sv rtl/act_buf.sv rtl/ctrl_conv.sv
        rtl/ctrl_dense.sv rtl/requant.sv rtl/conv_datapath.sv tb/tb_conv1.sv)
preproc="sim/build/conv_datapath_bug.sv"
compilar=(iverilog -g2012)

{
    date '+Data: %Y-%m-%dT%H:%M:%S%:z'
    iverilog -V | sed -n '1p'
} > "$log"

if [[ $modo == bug ]]; then
    # so o alvo recebe a macro; o resto do projeto fica identico ao de sim-conv1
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
