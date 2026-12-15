/*
 * freq_arm.c - Estimativa da frequencia do Cortex-A9 da DE10-Standard
 * TCC: Acelerador de Redes Neurais Quantizadas em FPGA
 * Meta do Plano: M5.2 (confirmacao da frequencia usada no calculo de ciclos da T_SW)
 *
 * Metodo: (1) contador de ciclos via perf_event_open; (2) cadeia de 200 milhoes
 * de somas dependentes (add r4, r4, r4), com 1 ciclo de latencia cada no
 * Cortex-A9, cronometrada com clock_gettime(CLOCK_MONOTONIC). Divide o numero
 * de somas pelo tempo e imprime a frequencia em MHz. O contador por
 * perf_event_open nao esta disponivel na imagem Linux Console 4.5.0 da placa,
 * e o programa registra "perf_event_open indisponivel".
 *
 * Uso:   freq_arm          (sem argumentos; imprime cinco rodadas)
 * Saida: cinco linhas com tempo, somas dependentes por segundo e, quando o
 *        contador existe, os ciclos medidos. Saida literal guardada em
 *        sw/logs/hps_clock.log, junto com clk_summary, dmesg e /proc/cpuinfo.
 *
 * Compilado para o ARM com `make -C sw freq-arm`.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/syscall.h>
#include <sys/ioctl.h>
#include <linux/perf_event.h>
static double agora(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec*1e-9;}
static void cadeia(unsigned long n){
  register unsigned r asm("r4")=1;
  for(unsigned long i=0;i<n;i++){
    __asm__ volatile(
#define A "add r4, r4, r4\n\t"
#define A10 A A A A A A A A A A
#define A100 A10 A10 A10 A10 A10 A10 A10 A10 A10 A10
      A100 A100 A100 A100 A100 A100 A100 A100 A100 A100
      : "+r"(r));
  }
}
int main(void){
  unsigned long n=200000; /* 200.000 x 1.000 somas = 2e8 */
  struct perf_event_attr pe; memset(&pe,0,sizeof pe);
  pe.type=PERF_TYPE_HARDWARE; pe.size=sizeof pe; pe.config=PERF_COUNT_HW_CPU_CYCLES; pe.disabled=1; pe.exclude_kernel=1; pe.exclude_hv=1;
  int fd=syscall(__NR_perf_event_open,&pe,0,-1,-1,0);
  cadeia(n/10);
  for(int k=0;k<5;k++){
    long long ciclos=-1;
    if(fd>=0){ioctl(fd,PERF_EVENT_IOC_RESET,0);ioctl(fd,PERF_EVENT_IOC_ENABLE,0);}
    double t0=agora(); cadeia(n); double t1=agora();
    if(fd>=0){ioctl(fd,PERF_EVENT_IOC_DISABLE,0); if(read(fd,&ciclos,sizeof ciclos)!=sizeof ciclos) ciclos=-1;}
    double s=t1-t0;
    printf("rodada %d: tempo %.6f s | somas dependentes/s = %.1f MHz | contador de ciclos %lld -> %.1f MHz\n",
      k,s,(n*1000.0)/s/1e6,ciclos,ciclos>0?ciclos/s/1e6:-1.0);
  }
  if(fd<0) printf("perf_event_open indisponivel\n");
  return 0;
}
