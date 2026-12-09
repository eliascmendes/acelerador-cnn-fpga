#!/usr/bin/env bash
# Prévia da M2.5. Compila a MAC e o arranjo de 16 MACs com o Quartus para Linux.
# QUARTUS_BIN pode indicar o diretório bin ou o próprio executável quartus_sh.
set -euo pipefail
export LC_ALL=C

if [[ -n ${QUARTUS_BIN:-} ]]; then
    quartus_sh=$QUARTUS_BIN
    if [[ -d $quartus_sh ]]; then
        quartus_sh=$quartus_sh/quartus_sh
    fi
else
    quartus_sh=$(type -P quartus_sh || true)
fi
if [[ ! -f $quartus_sh || ! -x $quartus_sh ]]; then
    echo 'Quartus não encontrado. Indique quartus_sh em QUARTUS_BIN ou adicione seu diretório ao PATH.' >&2
    exit 127
fi
# Preserva o caminho do lançador na instalação, inclusive se for um link.
quartus_sh=$(realpath -s -- "$quartus_sh")
projetos=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
base=$(realpath -m -- "${QUARTUS_BUILD_DIR:-/tmp/tcc_quartus_build}")
if [[ ! $base =~ ^/[a-zA-Z0-9_./-]+$ ]]; then
    echo 'Escolha QUARTUS_BUILD_DIR com caminho ASCII sem espaços.' >&2
    exit 2
fi

# Uma execução por repositório. A cópia nova exclui saídas de ensaios antigos.
exec 9<"$projetos"
flock -n 9 || { echo 'Outra compilação está usando estes projetos.' >&2; exit 1; }
mkdir -p -- "$base"
build=$(mktemp -d -- "$base/ensaio.XXXXXXXX")
printf 'Pasta desta execução: %s\n' "$build"
mkdir -p -- "$build/quartus/estimativa"
cp -R -- "$projetos/../rtl" "$build/rtl"
cp -- "$projetos"/mac_int8.{qpf,qsf,sdc} "$build/quartus/"
cp -- "$projetos"/estimativa/mac_array16.{qpf,qsf} \
    "$projetos/estimativa/mac_array16_top.sv" "$build/quartus/estimativa/"

compilar() {
    local pasta=$1 revisao=$2
    local destino="$projetos/$pasta"
    local saida="$build/quartus/$pasta/output_files"

    (cd -- "$build/quartus/$pasta" && "$quartus_sh" --flow compile "$revisao")

    # A cópia termina antes da troca. A pasta de trabalho guarda a saída anterior.
    local copia
    copia=$(mktemp -d -- "$destino/.copia.XXXXXXXX")
    cp -a -- "$saida/." "$copia/"
    if [[ -d $destino/output_files ]]; then
        mv -- "$destino/output_files" "$build/${revisao}_anterior"
    fi
    mv -T -- "$copia" "$destino/output_files"
}

"$quartus_sh" --version
compilar . mac_int8
compilar estimativa mac_array16

for projeto in mac_int8 estimativa/mac_array16; do
    revisao=${projeto##*/}
    pasta=$(dirname -- "$projeto")
    rel="$build/quartus/$pasta/output_files/$revisao"
    awk -v revisao="$revisao" -f "$projetos/resumo.awk" "$rel.fit.summary" "$rel.sta.rpt"
done
