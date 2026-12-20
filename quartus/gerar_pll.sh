#!/usr/bin/env bash
# Gera a PLL do núcleo (IP altera_pll, Cyclone V, 50 MHz de entrada) em
# quartus/acelerador/pll/ (pll_core.v e pll_core.qip, versionados). A
# frequência do núcleo é definida só aqui, em PLL_MHZ; os arquivos gerados
# levam o valor embutido e o .sdc o deriva com derive_pll_clocks.
# Uso:  bash quartus/gerar_pll.sh            (100 MHz)
#       PLL_MHZ=75.0 bash quartus/gerar_pll.sh
# IP_GENERATE pode indicar o ip-generate de outra instalação do Quartus.
set -euo pipefail
export LC_ALL=C

PLL_MHZ=${PLL_MHZ:-100.0}
ip_generate=${IP_GENERATE:-$HOME/altera_lite/25.1std/quartus/sopc_builder/bin/ip-generate}
if [[ ! -x $ip_generate ]]; then
    echo "ip-generate não encontrado em $ip_generate. Indique em IP_GENERATE." >&2
    exit 127
fi

raiz=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
destino=$raiz/quartus/acelerador/pll
mkdir -p -- "$raiz/.tmp" "$destino"
tmp=$(mktemp -d -- "$raiz/.tmp/pll.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

# Operação "direct" (sem realimentação): toda a lógica usa só o relógio da PLL
# e as entradas da placa são assíncronas, então não há fase a compensar.
if ! (cd -- "$tmp" && "$ip_generate" \
    --component-name=altera_pll \
    --output-name=pll_core \
    --output-directory="$tmp/out" \
    --file-set=QUARTUS_SYNTH \
    --report-file=qip:"$tmp/out/pll_core.qip" \
    --system-info=DEVICE_FAMILY="Cyclone V" \
    --system-info=DEVICE=5CSXFC6D6F31C6 \
    --system-info=DEVICE_SPEEDGRADE=6 \
    --component-parameter=gui_reference_clock_frequency=50.0 \
    --component-parameter=gui_number_of_clocks=1 \
    --component-parameter=gui_output_clock_frequency0="$PLL_MHZ" \
    --component-parameter=gui_operation_mode=direct \
    --component-parameter=gui_use_locked=true \
    > "$tmp/gen.log" 2>&1); then
    cat "$tmp/gen.log" >&2
    exit 3
fi

# O relatório qip do ip-generate inclui o próprio .qip, o que o Quartus recusa
# (erro 125093, recursão); a linha QIP_FILE é retirada.
sed -i '/-name QIP_FILE /d' "$tmp/out/pll_core.qip"
cp -- "$tmp/out/pll_core.v" "$tmp/out/pll_core.qip" "$destino/"
grep -E 'output_clock_frequency0' "$destino/pll_core.v"
echo "PLL gerada em quartus/acelerador/pll/ (${PLL_MHZ} MHz)."
