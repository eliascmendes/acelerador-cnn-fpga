#!/usr/bin/env bash
# Prévia da M2.5 e projeto do acelerador completo. Sem argumentos, compila a MAC
# e o arranjo de 16 MACs com o Quartus para Linux. Com o argumento "acelerador",
# compila o acelerador completo da DE10-Standard (quartus/acelerador/), gera
# output_files/acelerador.caminhos.rpt com quartus_sta -t caminhos.tcl (os 20
# piores caminhos de setup e os 20 de hold em cada um dos quatro modelos: lento
# e rápido, 0 C e 85 C, a 1100 mV, com -detail full_path) e copia as saídas,
# inclusive o relatório de caminhos, para quartus/<projeto>/output_files/.
# QUARTUS_BIN pode indicar o diretório bin ou o próprio executável quartus_sh;
# quartus_sta e quartus_map são procurados no mesmo diretório.
# A pasta de compilação padrão é ~/.cache/tcc_quartus_build, fora do /tmp, e a
# pasta de cada execução fica preservada; QUARTUS_BUILD_DIR pode indicar outra
# pasta ASCII sem espaços. Uma compilação por vez (flock na pasta dos projetos).
#
# Códigos de saída, conferidos depois de a compilação terminar:
#   0   compilação concluída; folgas de setup e de hold não negativas nos quatro
#       modelos e, no alvo acelerador, sem aviso de latch, com act_buf em pelo
#       menos 16 blocos M10K e img_mem em M10K;
#   4   alguma folga de setup, de hold, de recovery ou de removal negativa em
#       algum dos quatro modelos;
#   5   aviso de latch (10240), act_buf com menos de 16 blocos M10K (um por
#       banco) ou img_mem fora do M10K; se as condições ocorrerem, sai com 5 e
#       imprime todas;
#   1   outra compilação está usando estes projetos (flock);
#   2   uso incorreto ou QUARTUS_BUILD_DIR inválido;
#   3   o Quartus falhou em alguma etapa (código devolvido por quartus_sh);
#   127 executável do Quartus não encontrado.
# O alvo sem argumento (MAC e 16 MACs) aplica só a regra da folga (código 4).
#
# Regra de detecção (lida depois que a compilação termina):
#   Folgas de setup e de hold: painéis "<modelo> Model Setup Summary" e
#   "<modelo> Model Hold Summary" dos quatro modelos (Slow e Fast, 1100 mV, 0 C
#   e 85 C) de <projeto>.sta.rpt, coluna "Slack" de todas as linhas; a folga é
#   negativa quando o valor é menor que zero. O mesmo vale para os painéis de
#   Recovery e de Removal, quando existem. No alvo acelerador, o relatório é
#   quartus/acelerador/output_files/acelerador.sta.rpt e o relógio do núcleo é
#   o do contador de saída da PLL (nome com "PLL_OUTPUT_COUNTER|divclk"); no
#   alvo sem argumento, são quartus/output_files/mac_int8.sta.rpt e
#   quartus/estimativa/output_files/mac_array16.sta.rpt, com o relógio "clk".
#   Se algum dos oito painéis (quatro de setup e quatro de hold) não trouxer a
#   linha do relógio do núcleo, a folga é tratada como negativa.
#   Latch: linha com "Warning (10240)" na seção "Analysis & Synthesis Messages"
#   de quartus/acelerador/output_files/acelerador.map.rpt.
#   Memória em M10K: tabela "Fitter Resource Utilization by Entity" de
#   quartus/acelerador/output_files/acelerador.fit.rpt, linhas cujo nó de
#   hierarquia contém "act_buf" e linhas cujo nó contém "img_mem", coluna
#   "M10Ks". O act_buf está em M10K quando a soma dos M10Ks das suas linhas é
#   pelo menos 16 (um bloco por banco, N_BANKS = 16 em rtl/act_buf.sv; o banco
#   de logits pode somar mais um); a img_mem está em M10K quando a soma é pelo
#   menos 1. Sem linha encontrada, conta como fora de M10K.
set -euo pipefail
export LC_ALL=C

if [[ $# -gt 1 || ( $# -eq 1 && $1 != acelerador ) ]]; then
    echo "Uso: $0 [acelerador]" >&2
    exit 2
fi
alvo=${1:-}

projetos=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=quartus/comum.sh
. "$projetos/comum.sh"

quartus_sh=$(quartus_bin quartus_sh)
if [[ $alvo == acelerador ]]; then
    quartus_sta=$(quartus_bin quartus_sta)
fi

base=$(base_quartus)

# Uma execução por repositório. A cópia nova exclui saídas de ensaios antigos.
exec 9<"$projetos"
flock -n 9 || { echo 'Outra compilação está usando estes projetos.' >&2; exit 1; }

mkdir -p -- "$base"
build=$(mktemp -d -- "$base/ensaio.XXXXXXXX")
printf 'Pasta desta execução: %s\n' "$build"

if [[ $alvo == acelerador ]]; then
    montar_acelerador "$build" "$projetos"
else
    mkdir -p -- "$build/quartus/estimativa"
    cp -R -- "$projetos/../rtl" "$build/rtl"
    cp -- "$projetos"/mac_int8.{qpf,qsf,sdc} "$build/quartus/"
    cp -- "$projetos"/estimativa/mac_array16.{qpf,qsf} \
        "$projetos/estimativa/mac_array16_top.sv" "$build/quartus/estimativa/"
fi

# copiar_saida <pasta> <revisao> troca a pasta output_files do repositório pela
# pasta de saída da compilação. A cópia termina antes da troca; a pasta de
# trabalho guarda a saída anterior.
copiar_saida() {
    local pasta=$1 revisao=$2
    local destino="$projetos/$pasta"
    local saida="$build/quartus/$pasta/output_files"
    local copia

    copia=$(mktemp -d -- "$destino/.copia.XXXXXXXX")
    cp -a -- "$saida/." "$copia/"
    if [[ -d $destino/output_files ]]; then
        mv -- "$destino/output_files" "$build/${revisao}_anterior"
    fi
    mv -T -- "$copia" "$destino/output_files"
}

compilar() {
    local pasta=$1 revisao=$2
    (cd -- "$build/quartus/$pasta" && "$quartus_sh" --flow compile "$revisao")
    copiar_saida "$pasta" "$revisao"
}

# ler_folgas <sta.rpt> imprime uma linha por relógio de cada painel de setup,
# hold, recovery ou removal: "<painel>|<slack>|<relógio>". O nome do relógio
# fica por último porque o da PLL contém "|".
ler_folgas() {
    awk '
    function limpar(s) {
        sub(/^[[:space:]]+/, "", s)
        sub(/[[:space:]]+$/, "", s)
        return s
    }
    /^[[:space:]]*;/ {
        linha = limpar($0)
        sub(/^;/, "", linha)
        sub(/;$/, "", linha)
        n = split(linha, campo, ";")
        for (i = 1; i <= n; i++) campo[i] = limpar(campo[i])
        if (n == 1) {
            if (campo[1] ~ /Model (Setup|Hold|Recovery|Removal) Summary$/) {
                painel = campo[1]
                col_clk = 0
                col_slack = 0
            } else {
                painel = ""
            }
            next
        }
        if (painel == "") next
        if (!col_clk || !col_slack) {
            for (i = 1; i <= n; i++) {
                if (campo[i] == "Clock") col_clk = i
                if (campo[i] == "Slack") col_slack = i
            }
            next
        }
        print painel "|" campo[col_slack] "|" campo[col_clk]
    }' "$1"
}

# conferir_folgas <rotulo> <sta.rpt> <relogio> imprime cada folga negativa e
# devolve 0 somente com os oito painéis de setup e hold trazendo o relógio do
# núcleo (nome igual a <relogio> ou terminado nele) e nenhum valor menor que
# zero em nenhum relógio.
conferir_folgas() {
    local rotulo=$1 arquivo=$2 relogio=$3
    local lidos=0 negativas=0 painel valor nome

    if [[ ! -f $arquivo ]]; then
        printf '  Folga não conferida (%s): %s não existe.\n' "$rotulo" "$arquivo"
        return 1
    fi
    while IFS='|' read -r painel valor nome; do
        if [[ $painel =~ (Setup|Hold)\ Summary$ && $nome == *"$relogio" ]]; then
            lidos=$((lidos + 1))
        fi
        if awk -v v="$valor" 'BEGIN { exit !(v + 0 < 0) }'; then
            printf '  Folga negativa (%s): %s, %s, %s = %s ns\n' \
                "$rotulo" "$(basename -- "$arquivo")" "$painel" "$nome" "$valor"
            negativas=$((negativas + 1))
        fi
    done < <(ler_folgas "$arquivo")
    if (( lidos != 8 )); then
        printf '  Folga incompleta (%s): %s traz o relógio %s em %d de 8 painéis (setup e hold dos quatro modelos).\n' \
            "$rotulo" "$(basename -- "$arquivo")" "$relogio" "$lidos"
        return 1
    fi
    (( negativas == 0 ))
}

# conferir_latch <map.rpt> marca porta_falha se houver "Warning (10240)".
conferir_latch() {
    local arquivo=$1 linhas linha

    if [[ ! -f $arquivo ]]; then
        printf '  Latch: %s não existe; a condição do código 5 não pôde ser conferida.\n' "$arquivo"
        porta_falha=1
        return
    fi
    linhas=$(grep -n 'Warning (10240)' -- "$arquivo" || true)
    if [[ -n $linhas ]]; then
        printf '  Aviso de latch (10240) encontrado em %s:\n' "$arquivo"
        while IFS= read -r linha; do
            printf '    %s\n' "$linha"
        done <<< "$linhas"
        porta_falha=1
    else
        printf '  Latch: sem aviso (10240) em %s.\n' "$arquivo"
    fi
}

# ler_m10k <fit.rpt> lê a tabela "Fitter Resource Utilization by Entity" e
# imprime "<nome>|<soma M10Ks>|<linhas>" para act_buf e img_mem.
ler_m10k() {
    awk '
    function limpar(s) {
        sub(/^[[:space:]]+/, "", s)
        sub(/[[:space:]]+$/, "", s)
        return s
    }
    BEGIN {
        nn = split("act_buf img_mem", nomes, " ")
        for (i = 1; i <= nn; i++) {
            soma[nomes[i]] = 0
            linhas[nomes[i]] = 0
        }
    }
    /^[[:space:]]*;/ {
        linha = limpar($0)
        sub(/^;/, "", linha)
        sub(/;$/, "", linha)
        n = split(linha, campo, ";")
        for (i = 1; i <= n; i++) campo[i] = limpar(campo[i])
        if (n == 1) {
            tabela = (campo[1] == "Fitter Resource Utilization by Entity")
            col_no = 0
            col_m10k = 0
            next
        }
        if (!tabela) next
        for (i = 1; i <= n; i++) {
            if (campo[i] == "Compilation Hierarchy Node") col_no = i
            if (campo[i] == "M10Ks") col_m10k = i
        }
        if (!col_no || !col_m10k) next
        if (campo[col_no] !~ /^\|/) next
        for (i = 1; i <= nn; i++) {
            if (index(campo[col_no], nomes[i]) > 0) {
                soma[nomes[i]] += campo[col_m10k] + 0
                linhas[nomes[i]]++
            }
        }
    }
    END {
        for (i = 1; i <= nn; i++) {
            printf "%s|%d|%d\n", nomes[i], soma[nomes[i]], linhas[nomes[i]]
        }
    }' "$1"
}

# conferir_memoria <fit.rpt> marca porta_falha se act_buf tiver menos de 16
# blocos M10K (um por banco) ou img_mem não tiver bloco M10K.
conferir_memoria() {
    local arquivo=$1 nome soma linhas minimo

    if [[ ! -f $arquivo ]]; then
        printf '  Memória: %s não existe; act_buf e img_mem não puderam ser conferidos.\n' "$arquivo"
        porta_falha=1
        return
    fi
    while IFS='|' read -r nome soma linhas; do
        case $nome in
            act_buf) minimo=16 ;;
            *)       minimo=1 ;;
        esac
        if (( linhas == 0 )); then
            printf '  Memória: nenhuma linha de %s na tabela do Fitter; conta como fora do M10K.\n' "$nome"
            porta_falha=1
        elif (( soma >= minimo )); then
            printf '  Memória: %s em %d blocos M10K (%d linhas na tabela do Fitter).\n' "$nome" "$soma" "$linhas"
        elif (( soma == 0 )); then
            printf '  Memória: %s em 0 blocos M10K, fora do M10K (%d linhas na tabela do Fitter).\n' "$nome" "$linhas"
            porta_falha=1
        else
            printf '  Memória: %s em %d blocos M10K, abaixo do mínimo de %d (%d linhas na tabela do Fitter).\n' \
                "$nome" "$soma" "$minimo" "$linhas"
            porta_falha=1
        fi
    done < <(ler_m10k "$arquivo")
}

"$quartus_sh" --version
folga_neg=0
porta_falha=0

if [[ $alvo == acelerador ]]; then
    (cd -- "$build/quartus/acelerador" && "$quartus_sh" --flow compile acelerador)
    (cd -- "$build/quartus/acelerador" && "$quartus_sta" -t caminhos.tcl)
    copiar_saida acelerador acelerador

    rel="$build/quartus/acelerador/output_files/acelerador"
    awk -v revisao=acelerador -f "$projetos/resumo.awk" \
        "$rel.fit.summary" "$rel.sta.rpt"

    echo
    echo 'Conferência da porta de temporização e de memória:'
    if ! conferir_folgas acelerador "$projetos/acelerador/output_files/acelerador.sta.rpt" \
        'PLL_OUTPUT_COUNTER|divclk'; then
        folga_neg=1
    fi
    conferir_latch "$projetos/acelerador/output_files/acelerador.map.rpt"
    conferir_memoria "$projetos/acelerador/output_files/acelerador.fit.rpt"
else
    compilar . mac_int8
    compilar estimativa mac_array16

    echo
    echo 'Conferência das folgas de setup e de hold:'
    for projeto in mac_int8 estimativa/mac_array16; do
        revisao=${projeto##*/}
        pasta=$(dirname -- "$projeto")
        rel="$build/quartus/$pasta/output_files/$revisao"
        awk -v revisao="$revisao" -f "$projetos/resumo.awk" "$rel.fit.summary" "$rel.sta.rpt"
        if ! conferir_folgas "$revisao" "$projetos/$pasta/output_files/$revisao.sta.rpt" clk; then
            folga_neg=1
        fi
    done
fi

echo
if (( porta_falha == 1 )); then
    echo 'Conferência reprovada: aviso de latch (10240), act_buf com menos de 16 blocos M10K ou img_mem fora do M10K (código 5).'
fi
if (( folga_neg == 1 )); then
    echo 'Conferência reprovada: folga de temporização negativa em pelo menos um modelo (código 4).'
fi

codigo=0
if (( porta_falha == 1 )); then
    codigo=5
elif (( folga_neg == 1 )); then
    codigo=4
fi
exit "$codigo"
