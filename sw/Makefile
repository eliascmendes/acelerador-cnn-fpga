# Referência INT8 para a verificação funcional (M4.3) e a medição (M5.2).
# Uso na raiz: make -C sw pc|arm|validar-pc|clean. Os dados vêm de ../mem/.

CC = gcc
ARM_CC = arm-linux-gnueabihf-gcc
CFLAGS = -O2 -std=c11 -Wall -Wextra
ARM_FLAGS = -mcpu=cortex-a9 -mfpu=vfpv3-d16 -mfloat-abi=hard -static
LDLIBS = -lm

.PHONY: pc arm validar-pc vetores-pool1 clean

pc: lenet5_int8

arm: lenet5_int8_arm

lenet5_int8: lenet5_int8.c Makefile
	$(CC) $(CFLAGS) -o $@ $< $(LDLIBS)

lenet5_int8_arm: lenet5_int8.c Makefile
	$(ARM_CC) $(CFLAGS) $(ARM_FLAGS) -o $@ $< $(LDLIBS)

validar-pc: pc
	@set -e; cd ..; mkdir -p sw/logs; \
	log=$$(mktemp sw/logs/sw_pc_linux.log.XXXXXX); \
	trap 'rm -f "$$log"' EXIT; \
	data=$$(date '+%Y-%m-%d %H:%M:%S %z'); \
	cpu=$$(LC_ALL=C lscpu | sed -n 's/^Model name:[[:space:]]*//p'); \
	versao=$$($(CC) --version); \
	codigo=0; saida=$$(sw/lenet5_int8 mem 30 2>&1) || codigo=$$?; \
	{ printf '%s\n' '# MEDICAO NO PC: NAO E A REFERENCIA TSW'; \
	  printf '# Data: %s\n# CPU: %s\n%s\n' "$$data" "$${cpu:-$$(uname -m)}" "$$versao"; \
	  printf '%s\n' '# Comando: sw/lenet5_int8 mem 30 (na raiz)' "# codigo de saida: $$codigo"; \
	  printf '\n%s\n' "$$saida"; \
	} > "$$log"; \
	mv "$$log" sw/logs/sw_pc_linux.log; \
	cat sw/logs/sw_pc_linux.log; exit "$$codigo"

# Vetor do pool1 das 100 imagens (6 x 14 x 14 x 100 = 117.600 valores), lido
# por tb/tb_conv1.sv. Grava em sim/vetores/, fora de mem/, que nunca muda.
vetores-pool1: pc
	@set -e; cd ..; mkdir -p sim/vetores sw/logs; \
	codigo=0; saida=$$(sw/lenet5_int8 mem 2 --exportar-pool1 sim/vetores/pool1_ref.mem 2>&1) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	{ printf '%s\n' '# Exportacao do pool1 para o testbench do caminho de dados'; \
	  printf '%s\n' "# Comando: sw/lenet5_int8 mem 2 --exportar-pool1 sim/vetores/pool1_ref.mem (na raiz)"; \
	  printf '%s\n' "# codigo de saida: $$codigo"; printf '\n%s\n' "$$saida"; \
	} > sw/logs/sw_pool1_export.log; \
	exit "$$codigo"

clean:
	$(RM) lenet5_int8 lenet5_int8_arm
