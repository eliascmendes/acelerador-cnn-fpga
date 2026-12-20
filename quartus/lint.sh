#!/usr/bin/env bash
# Lint do acelerador no Quartus (make lint-quartus): só quartus_map
# --analysis_and_elaboration, na mesma cópia em pasta ASCII que
# quartus/compilar.sh monta (rtl/ com rtl/init/, mem/test_images.mem, pll/, qpf,
# qsf, sdc e caminhos.tcl), para pegar antes da compilação completa o que o
# Icarus aceita e o Quartus recusa.
# Código de saída: 0 sem erro; o código do quartus_map se ele reprovar; 1 se
# outra execução estiver com os projetos (flock); 2 para pasta de compilação
# inválida; 127 se quartus_map não for encontrado.
# A pasta de compilação padrão é ~/.cache/tcc_quartus_build, fora do /tmp, e a
# pasta de cada execução (lint.XXXXXXXX) fica preservada; QUARTUS_BUILD_DIR
# pode indicar outra pasta ASCII sem espaços.
set -euo pipefail
export LC_ALL=C

projetos=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=quartus/comum.sh
. "$projetos/comum.sh"

quartus_map=$(quartus_bin quartus_map)
base=$(base_quartus)

# Uma execução por projeto, com o mesmo flock do compilar.sh.
exec 9<"$projetos"
flock -n 9 || { echo 'Outra compilação está usando estes projetos.' >&2; exit 1; }

mkdir -p -- "$base"
build=$(mktemp -d -- "$base/lint.XXXXXXXX")
printf 'Pasta desta execução: %s\n' "$build"

montar_acelerador "$build" "$projetos"

"$quartus_map" --version
cd -- "$build/quartus/acelerador"
"$quartus_map" --analysis_and_elaboration acelerador -c acelerador
