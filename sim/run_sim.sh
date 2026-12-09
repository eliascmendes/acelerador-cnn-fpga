#!/usr/bin/env bash
# Simula a MAC INT8 no Icarus (M2.2). A opção --bug ativa a falha de sinal.
# O testbench lê mem/ a partir da raiz. O script registra a saída das
# ferramentas em sim/logs/ e devolve o código do vvp após a simulação.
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
binario="sim/build/mac_${modo}.vvp"
log="sim/logs/sim_${modo}.log"
compilar+=(-o "$binario" rtl/mac_int8.sv tb/tb_mac_int8.sv)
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
