#!/usr/bin/env bash
# Simula o arranjo de 16 MACs da estimativa da M2.5 no Icarus.
# A opcao --bug ativa a falha de sinal existente em cada mac_int8.
# O testbench confere a cadeia de entradas e o mux de saida a cada borda.
# O script registra a saida das ferramentas em sim/logs/ e devolve o codigo
# do vvp apos a simulacao.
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
binario="sim/build/array_${modo}.vvp"
log="sim/logs/mac_array16_${modo}.log"
compilar+=(-o "$binario" rtl/mac_int8.sv \
    quartus/estimativa/mac_array16_top.sv tb/tb_mac_array16_top.sv)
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
