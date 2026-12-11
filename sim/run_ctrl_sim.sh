#!/usr/bin/env bash
# Simula o controlador das convolucoes (M2.3, passo 3) no Icarus.
# A opcao --bug ativa o deslocamento de 1 coluna no segundo grupo da conv1.
# O testbench le sim/vetores/ctrl_conv_h2.mem (make vetores-ctrl) e compara as
# 12 saidas em 13 comparacoes por ciclo, inclusive o done em 0, em cada um dos
# 32.400 ciclos, mais o repouso, o pulso de fim e a cobertura dos pesos medida
# nas saidas observadas. O script registra a saida das ferramentas em sim/logs/
# e devolve o codigo do vvp apos a simulacao.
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
binario="sim/build/ctrl_${modo}.vvp"
log="sim/logs/ctrl_conv_${modo}.log"
compilar+=(-o "$binario" rtl/ctrl_conv.sv tb/tb_ctrl_conv.sv)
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
