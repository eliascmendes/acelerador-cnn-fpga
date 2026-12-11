#!/usr/bin/env bash
# Simula a requantizacao (M2.4, passo 1) no Icarus.
# A opcao --bug ativa a falha injetada no RTL (truncar em vez de arredondar).
# O testbench le sim/vetores/requant_conv1.mem (gerado por
# scripts/gerar_vetores_requant.py) e confere, caso a caso, a saida y e o
# pulso valid_out. O script registra a saida das ferramentas em sim/logs/ e
# devolve o codigo do vvp apos a simulacao.
set -euo pipefail

modo=ok
compilar=(iverilog -g2012)
if [[ $# -eq 1 && $1 == --bug ]]; then
    modo=bug
    compilar+=(-DINJECT_BUG)
elif [[ $# -ne 0 ]]; then
    echo "Uso: $0 [--bug]" >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
mkdir -p sim/build sim/logs
binario="sim/build/requant_${modo}.vvp"
log="sim/logs/requant_${modo}.log"
compilar+=(-o "$binario" rtl/requant.sv tb/tb_requant.sv)
simular=(vvp "$binario")

{
    date '+Data: %Y-%m-%dT%H:%M:%S%:z'
    iverilog -V | sed -n '1p'
    printf 'Compilação:'
    printf ' %q' "${compilar[@]}"
    printf '\nSimulação:'
    printf ' %q' "${simular[@]}"
    printf '\n'
} > "$log"

if ! "${compilar[@]}" >> "$log" 2>&1; then
    cat "$log" >&2
    exit 2
fi
codigo=0
"${simular[@]}" >> "$log" 2>&1 || codigo=$?
printf 'Código de saída do vvp: %d\n' "$codigo" >> "$log"
cat "$log"
exit "$codigo"
