#!/usr/bin/env bash
# Prévia da M2.5 e projeto do acelerador completo. Sem argumentos, compila a MAC
# e o arranjo de 16 MACs com o Quartus para Linux. Com o argumento "acelerador",
# compila o acelerador completo da DE10-Standard (quartus/acelerador/).
# QUARTUS_BIN pode indicar o diretório bin ou o próprio executável quartus_sh.
set -euo pipefail
export LC_ALL=C

if [[ $# -gt 1 || ( $# -eq 1 && $1 != acelerador ) ]]; then
    echo "Uso: $0 [acelerador]" >&2
    exit 2
fi
alvo=${1:-}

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
if [[ $alvo == acelerador ]]; then
    # O projeto do acelerador fica com rtl/ (inclusive rtl/init/) e
    # mem/test_images.mem dentro da pasta do projeto, porque os caminhos do
    # .qsf e dos $readmemh são relativos a ela.
    projeto=$build/quartus/acelerador
    mkdir -p -- "$projeto/mem"
    cp -R -- "$projetos/../rtl" "$projeto/rtl"
    cp -- "$projetos/../mem/test_images.mem" "$projeto/mem/"
    cp -- "$projetos"/acelerador/acelerador.{qpf,qsf,sdc} "$projeto/"
else
    mkdir -p -- "$build/quartus/estimativa"
    cp -R -- "$projetos/../rtl" "$build/rtl"
    cp -- "$projetos"/mac_int8.{qpf,qsf,sdc} "$build/quartus/"
    cp -- "$projetos"/estimativa/mac_array16.{qpf,qsf} \
        "$projetos/estimativa/mac_array16_top.sv" "$build/quartus/estimativa/"
fi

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
if [[ $alvo == acelerador ]]; then
    compilar acelerador acelerador

    rel="$build/quartus/acelerador/output_files/acelerador"
    awk -v revisao=acelerador -f "$projetos/resumo.awk" \
        "$rel.fit.summary" "$rel.sta.rpt"
else
    compilar . mac_int8
    compilar estimativa mac_array16

    for projeto in mac_int8 estimativa/mac_array16; do
        revisao=${projeto##*/}
        pasta=$(dirname -- "$projeto")
        rel="$build/quartus/$pasta/output_files/$revisao"
        awk -v revisao="$revisao" -f "$projetos/resumo.awk" "$rel.fit.summary" "$rel.sta.rpt"
    done
fi
