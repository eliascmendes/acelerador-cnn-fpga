#!/bin/sh
# Coleta a frequência do Cortex-A9: relógios do kernel e medição direta.
cd /tcc-medicao || exit 1
n=1; while [ -e "clock-$n.log" ]; do n=$((n+1)); done
{
  echo "# clock $n"
  mount -t debugfs none /sys/kernel/debug 2>/dev/null
  echo "## clk_summary"; cat /sys/kernel/debug/clk/clk_summary 2>&1
  echo "## cpufreq"; ls /sys/devices/system/cpu/cpu0/ 2>&1; cat /sys/devices/system/cpu/cpu0/cpufreq/* 2>&1
  echo "## dmesg (clock, MHz, CPU)"; dmesg 2>&1 | grep -i -E "mhz|clock|cpu|bogomips|timer" | head -60
  echo "## /proc/cpuinfo"; cat /proc/cpuinfo
  echo "## freq_arm"; chmod 755 freq_arm; ./freq_arm 2>&1
} > "clock-$n.log" 2>&1
sync
