# Prévia da M2.5. Uso: awk -v revisao=... -f resumo.awk rev.fit.summary rev.sta.rpt
# A primeira coluna da comparação usa apenas os relatórios desta compilação.
function limpar(s) {
    sub(/^[[:space:]]+/, "", s)
    sub(/[[:space:]]+$/, "", s)
    return s
}
function recurso(linha,    valor) {
    valor = limpar(substr(linha, index(linha, ":") + 1))
    sub(/[[:space:]]*\/.*/, "", valor)
    if (valor ~ /^[0-9,]+$/) {
        gsub(/,/, ".", valor)
        return valor
    }
    return ""
}
function total_uso(linha,    valor) {
    valor = limpar(substr(linha, index(linha, ":") + 1))
    sub(/[[:space:]]*\(.*/, "", valor)
    sub(/^.*\/[[:space:]]*/, "", valor)
    gsub(/,/, ".", valor)
    return valor
}
# Relogio do nucleo: o contador de saida da PLL no acelerador; "clk" nos demais.
function do_nucleo(nome) {
    if (revisao == "acelerador")
        return index(nome, "PLL_OUTPUT_COUNTER|divclk") > 0
    return nome == "clk"
}
FILENAME == ARGV[1] {
    if (/^[[:space:]]*Total DSP Blocks[[:space:]]*:/) { dsp = recurso($0); dsp_t = total_uso($0) }
    if (/^[[:space:]]*Logic utilization \(in ALMs\)[[:space:]]*:/) { alms = recurso($0); alms_t = total_uso($0) }
    if (/^[[:space:]]*Total registers[[:space:]]*:/) regs = recurso($0)
    if (/^[[:space:]]*Total pins[[:space:]]*:/) { pinos = recurso($0); pinos_t = total_uso($0) }
    if (/^[[:space:]]*Total block memory bits[[:space:]]*:/) { bits = recurso($0); bits_t = total_uso($0) }
    if (/^[[:space:]]*Total RAM Blocks[[:space:]]*:/) { m10k = recurso($0); m10k_t = total_uso($0) }
    next
}
/^[[:space:]]*;/ {
    linha = limpar($0)
    sub(/^;/, "", linha)
    sub(/;$/, "", linha)
    n = split(linha, campo, ";")
    for (i = 1; i <= n; i++) campo[i] = limpar(campo[i])
    if (n == 1) {
        painel = campo[1]
        coluna_clk = coluna_valor = 0
        next
    }
    if (painel == "Clocks") {
        for (i = 1; i <= n; i++) {
            if (campo[i] == "Clock Name") coluna_clk = i
            if (campo[i] == "Frequency") coluna_valor = i
        }
        if (coluna_clk && coluna_valor && do_nucleo(campo[coluna_clk])) {
            relogio = campo[coluna_valor]
            sub(/[[:space:]]+MHz$/, "", relogio)
        }
        next
    }
    fmax = (painel == "Slow 1100mV 85C Model Fmax Summary")
    setup = (painel == "Slow 1100mV 85C Model Setup Summary")
    if (!fmax && !setup) next
    for (i = 1; i <= n; i++) {
        if (campo[i] == "Clock Name" || campo[i] == "Clock") coluna_clk = i
        if ((fmax && campo[i] == "Fmax") || (setup && campo[i] == "Slack")) coluna_valor = i
    }
    if (!coluna_clk || !coluna_valor || !do_nucleo(campo[coluna_clk])) next
    valor = campo[coluna_valor]
    if (fmax && valor ~ /^[0-9.]+[[:space:]]+MHz$/) {
        sub(/[[:space:]]+MHz$/, "", valor)
        frequencia = valor
    }
    if (setup && valor ~ /^[+-]?[0-9]+(\.[0-9]+)?([[:space:]]+ns)?$/) {
        sub(/[[:space:]]+ns$/, "", valor)
        folga = valor
    }
}
END {
    if (revisao == "acelerador") {
        if (dsp == "" || alms == "" || regs == "" || m10k == "" || bits == "" || \
            pinos == "" || frequencia == "" || folga == "" || relogio == "") {
            print "Resumo incompleto. Confira DSP, ALMs, registradores, M10K, bits de memória e pinos em " ARGV[1] \
                  " e os painéis Clocks, Fmax e Setup do relógio do núcleo (Slow 1100mV 85C) em " ARGV[2] > "/dev/stderr"
            exit 1
        }
        sub(/\./, ",", frequencia)
        sub(/\./, ",", folga)
        sub(/\./, ",", relogio)
        printf "\nacelerador | núcleo a %s MHz (PLL) | Slow 1100mV 85C\n", relogio
        print  "Recurso              | Uso no dispositivo"
        printf "DSP                  | %s / %s\n", dsp, dsp_t
        printf "ALMs                 | %s / %s\n", alms, alms_t
        printf "Registradores        | %s\n", regs
        printf "Blocos M10K          | %s / %s\n", m10k, m10k_t
        printf "Bits de memória      | %s / %s\n", bits, bits_t
        printf "Pinos                | %s / %s\n", pinos, pinos_t
        printf "Fmax (MHz)           | %s\n", frequencia
        printf "Folga de setup (ns)  | %s\n", folga
        exit 0
    }
    if (dsp == "" || alms == "" || regs == "" || frequencia == "" || folga == "") {
        print "Resumo incompleto. Confira DSP, ALMs e registradores em " ARGV[1] \
              " e os painéis Fmax e Setup de clk (Slow 1100mV 85C) em " ARGV[2] > "/dev/stderr"
        exit 1
    }
    sub(/\./, ",", frequencia)
    sub(/\./, ",", folga)
    isolada = (revisao == "mac_int8")
    printf "\n%s | clk a 50 MHz | Slow 1100mV 85C\n", revisao
    print  "Métrica              | Execução atual | Referência de 06/11/2026"
    printf "DSP                  | %14s | %s\n", dsp, (isolada ? 1 : 16)
    printf "ALMs                 | %14s | %s\n", alms, (isolada ? 34 : 677)
    printf "Registradores        | %14s | %s\n", regs, (isolada ? 32 : 954)
    printf "Fmax (MHz)           | %14s | %s\n", frequencia, (isolada ? "267,45" : "98,26")
    printf "Folga de setup (ns)  | %14s | %s\n", folga, (isolada ? "16,261" : "9,823")
}
