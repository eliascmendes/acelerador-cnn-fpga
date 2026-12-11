#!/bin/sh
# Mede a latência da referência em C no HPS da DE10-Standard (M3.2, M5.2).
# Uso na placa: ./medir_arm.sh ao lado de lenet5_int8_arm e mem/.
# Grava a saída e o código de retorno em sw_arm.log no mesmo diretório.
# Compatível com POSIX sh: roda em dash, em busybox sh e em bash.
set -eu
cd "$(dirname "$0")"

codigo=0
{
    printf '# Data: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')"
    printf '# uname -a: %s\n' "$(uname -a)"
    printf '# Resumo de /proc/cpuinfo:\n'
    awk -F: '/^(processor|Processor|model name|CPU architecture|CPU part|Hardware)[[:space:]]*:/ {print}' /proc/cpuinfo

    frequencia=indisponivel
    for fonte in \
        /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_cur_freq \
        /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq
    do
        if [ -r "$fonte" ] && read -r khz < "$fonte"; then
            frequencia="$khz kHz ($fonte)"
            break
        fi
    done
    printf '# Frequência do HPS antes da execução: %s\n' "$frequencia"
    printf '# Comando: ./lenet5_int8_arm mem 30\n\n'
    ./lenet5_int8_arm mem 30 || codigo=$?
    printf '\n# codigo de saida: %d\n' "$codigo"
} > sw_arm.log 2>&1
cat sw_arm.log
exit "$codigo"
