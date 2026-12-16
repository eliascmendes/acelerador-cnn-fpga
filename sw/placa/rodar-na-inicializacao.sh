#!/bin/sh
# Roda a medição de T_SW sozinho na inicialização (sem console serial).
# LED do HPS: pisca devagar = esperando/medindo; aceso fixo = terminou bem;
# pisca rápido = terminou com erro. Os logs ficam em /tcc-medicao.
dir=/tcc-medicao
led=/sys/class/leds/hps_led0
pisca() { [ -d "$led" ] || return 0; echo timer > "$led/trigger" 2>/dev/null; echo "$1" > "$led/delay_on" 2>/dev/null; echo "$1" > "$led/delay_off" 2>/dev/null; }
fixo() { [ -d "$led" ] || return 0; echo none > "$led/trigger" 2>/dev/null; echo 1 > "$led/brightness" 2>/dev/null; }
cd "$dir" || exit 1
n=1; while [ -e "execucao-$n.log" ]; do n=$((n+1)); done
exec > "execucao-$n.log" 2>&1
echo "# execução $n"
pisca 500
echo "# esperando 60 s para a inicialização assentar"; sleep 60
echo "# uptime antes: $(cat /proc/uptime)"; cat /proc/loadavg
ps 2>/dev/null | head -40
[ -e sw_arm.log ] && mv sw_arm.log "sw_arm-anterior-$n.log"
chmod 755 lenet5_int8_arm medir_arm.sh
codigo=0; sh ./medir_arm.sh > /dev/null 2>&1 || codigo=$?
cp sw_arm.log "sw_arm-$n.log"
echo "# codigo de saida da medicao: $codigo"
echo "# uptime depois: $(cat /proc/uptime)"; cat /proc/loadavg
sh ./coletar-clock.sh
echo "# clock coletado"
sync
if [ "$codigo" -eq 0 ]; then fixo; else pisca 80; fi
sync
