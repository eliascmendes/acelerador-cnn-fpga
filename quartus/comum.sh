# Funções compartilhadas por quartus/compilar.sh e quartus/lint.sh. O caminho
# dos projetos e a pasta de compilação vêm de quem lê este arquivo. Nenhuma
# função altera arquivos do repositório.

# quartus_bin <nome> imprime o caminho do executável do Quartus pedido, de
# QUARTUS_BIN (diretório bin ou o próprio quartus_sh) ou do PATH; sai com 127
# se não achar.
quartus_bin() {
    local nome=$1 caminho
    if [[ -n ${QUARTUS_BIN:-} ]]; then
        caminho=$QUARTUS_BIN
        if [[ -d $caminho ]]; then
            caminho=${caminho%/}/$nome
        else
            caminho=$(dirname -- "$caminho")/$nome
        fi
    else
        caminho=$(type -P "$nome" || true)
    fi
    if [[ ! -f $caminho || ! -x $caminho ]]; then
        echo "$nome não encontrado. Indique quartus_sh em QUARTUS_BIN ou adicione seu diretório ao PATH." >&2
        exit 127
    fi
    realpath -s -- "$caminho"
}

# base_quartus imprime a pasta base das compilações: QUARTUS_BUILD_DIR ou
# ~/.cache/tcc_quartus_build, sempre em caminho ASCII sem espaços; sai com 2 se
# o caminho tiver outro caractere.
base_quartus() {
    local base
    base=$(realpath -m -- "${QUARTUS_BUILD_DIR:-$HOME/.cache/tcc_quartus_build}")
    if [[ ! $base =~ ^/[a-zA-Z0-9_./-]+$ ]]; then
        echo 'Escolha QUARTUS_BUILD_DIR com caminho ASCII sem espaços.' >&2
        exit 2
    fi
    printf '%s\n' "$base"
}

# montar_acelerador <build> <projetos> monta a pasta ASCII do acelerador com a
# mesma cópia para a compilação completa e para o lint: rtl/ (inclusive
# rtl/init/), mem/test_images.mem, pll/ (IP da PLL), qpf, qsf, sdc e
# caminhos.tcl, nos caminhos relativos que o .qsf e os $readmemh esperam.
montar_acelerador() {
    local build=$1 projetos=$2
    local projeto=$build/quartus/acelerador
    mkdir -p -- "$projeto/mem"
    cp -R -- "$projetos/../rtl" "$projeto/rtl"
    cp -- "$projetos/../mem/test_images.mem" "$projeto/mem/"
    cp -- "$projetos"/acelerador/acelerador.{qpf,qsf,sdc} "$projeto/"
    cp -- "$projetos"/acelerador/caminhos.tcl "$projeto/"
    cp -R -- "$projetos/acelerador/pll" "$projeto/pll"
}
