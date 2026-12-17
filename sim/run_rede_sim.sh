#!/usr/bin/env bash
# Simula a rede completa da LeNet-5 conv1 -> conv2 -> fc1 -> fc2 -> fc3 (M2.4,
# passo 4) no Icarus. Roda as cinco camadas encadeadas por imagem (FC3_EN = 1),
# confere os 1.000 logits int32 (100 imagens x 10) contra
# mem/test_logits_int8.mem e as 100 classes previstas contra
# mem/test_pred_int8.mem, e mede os ciclos entre o start e o done. A opcao --bug
# ativa a falha injetada so em rtl/conv_datapath.sv: no modo completo com
# FC3_EN = 1, os 16 bits baixos do vies da fc3 sao estendidos com zero ao somar
# o logit (extensao de zero em vez de sinal); conv1, conv2, fc1 e fc2 ficam
# corretas e logits e classes divergem. Os demais modulos sao compilados sem a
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
binario="sim/build/rede_${modo}.vvp"
log="sim/logs/rede_${modo}.log"
fontes=(rtl/mac_int8.sv rtl/param_mem.sv rtl/act_buf.sv rtl/ctrl_conv.sv
        rtl/ctrl_dense.sv rtl/requant.sv rtl/conv_datapath.sv tb/tb_rede.sv)
preproc="sim/build/conv_datapath_rede_bug.sv"
compilar=(iverilog -g2012)

{
    date '+Data: %Y-%m-%dT%H:%M:%S%:z'
    iverilog -V | sed -n '1p'
} > "$log"

if [[ $modo == bug ]]; then
    # so o alvo recebe a macro; o resto do projeto fica identico ao de sim-rede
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
