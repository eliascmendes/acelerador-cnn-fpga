# Referência INT8 para a verificação funcional (M4.3) e a medição (M5.2).
# Uso na raiz: make -C sw pc|arm|validar-pc|clean. Os dados vêm de ../mem/.

CC = gcc
ARM_CC = arm-linux-gnueabihf-gcc
CFLAGS = -O2 -std=c11 -Wall -Wextra
ARM_FLAGS = -mcpu=cortex-a9 -mfpu=vfpv3-d16 -mfloat-abi=hard -static
LDLIBS = -lm

.PHONY: pc arm freq-arm validar-pc vetores-pool1 vetores-pool2 vetores-fc1 vetores-fc2 acuracia clean

pc: lenet5_int8

arm: lenet5_int8_arm

freq-arm: freq_arm

lenet5_int8: lenet5_int8.c Makefile
	$(CC) $(CFLAGS) -o $@ $< $(LDLIBS)

lenet5_int8_arm: lenet5_int8.c Makefile
	$(ARM_CC) $(CFLAGS) $(ARM_FLAGS) -o $@ $< $(LDLIBS)

freq_arm: freq_arm.c Makefile
	$(ARM_CC) -O2 -std=gnu11 -Wall -Wextra $(ARM_FLAGS) -o $@ $<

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

# Vetor do pool2 das 100 imagens (16 x 5 x 5 x 100 = 40.000 valores), lido
# por tb/tb_conv2.sv. Grava em sim/vetores/, fora de mem/, que nunca muda.
vetores-pool2: pc
	@set -e; cd ..; mkdir -p sim/vetores sw/logs; \
	codigo=0; saida=$$(sw/lenet5_int8 mem 2 --exportar-pool2 sim/vetores/pool2_ref.mem 2>&1) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	{ printf '%s\n' '# Exportacao do pool2 para o testbench do caminho de dados'; \
	  printf '%s\n' "# Comando: sw/lenet5_int8 mem 2 --exportar-pool2 sim/vetores/pool2_ref.mem (na raiz)"; \
	  printf '%s\n' "# codigo de saida: $$codigo"; printf '%s\n' "" "$$saida"; \
	} > sw/logs/sw_pool2_export.log; \
	exit "$$codigo"

# Vetor da fc2 das 100 imagens (84 neuronios x 100 = 8.400 valores), lido por
# tb/tb_fc12.sv. Grava em sim/vetores/, fora de mem/, que nunca muda.
vetores-fc2: pc
	@set -e; cd ..; mkdir -p sim/vetores sw/logs; \
	codigo=0; saida=$$(sw/lenet5_int8 mem 2 --exportar-fc2 sim/vetores/fc2_ref.mem 2>&1) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	{ printf '%s\n' '# Exportacao da fc2 para o testbench do caminho de dados'; \
	  printf '%s\n' "# Comando: sw/lenet5_int8 mem 2 --exportar-fc2 sim/vetores/fc2_ref.mem (na raiz)"; \
	  printf '%s\n' "# codigo de saida: $$codigo"; printf '%s\n' "" "$$saida"; \
	} > sw/logs/sw_fc2_export.log; \
	exit "$$codigo"

# Vetor da fc1 das 100 imagens (120 neuronios x 100 = 12.000 valores), lido por
# tb/tb_fc12.sv. Grava em sim/vetores/, fora de mem/, que nunca muda.
vetores-fc1: pc
	@set -e; cd ..; mkdir -p sim/vetores sw/logs; \
	codigo=0; saida=$$(sw/lenet5_int8 mem 2 --exportar-fc1 sim/vetores/fc1_ref.mem 2>&1) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	{ printf '%s\n' '# Exportacao da fc1 para o testbench do caminho de dados'; \
	  printf '%s\n' "# Comando: sw/lenet5_int8 mem 2 --exportar-fc1 sim/vetores/fc1_ref.mem (na raiz)"; \
	  printf '%s\n' "# codigo de saida: $$codigo"; printf '%s\n' "" "$$saida"; \
	} > sw/logs/sw_fc1_export.log; \
	exit "$$codigo"

# Acuracia INT8 nas 10.000 imagens do MNIST. Os arquivos .gz do conjunto de
# teste publico ficam em data/ (fora do git). A conversao para .mem e a
# conferencia das 100 imagens de mem/ rodam antes da inferencia em C.
acuracia: pc
	@set -e; cd ..; mkdir -p sw/logs; \
	if [ ! -f data/t10k-images-idx3-ubyte.gz ] || [ ! -f data/t10k-labels-idx1-ubyte.gz ]; then \
	  printf '%s\n' 'erro: baixe t10k-images-idx3-ubyte.gz e t10k-labels-idx1-ubyte.gz para data/'; exit 2; \
	fi; \
	data=$$(date '+%Y-%m-%d %H:%M:%S %z'); \
	versao=$$($(CC) --version | sed -n '1p'); \
	conv=$$(python3 scripts/mnist_para_mem.py data 2>&1); \
	saida=$$(sw/lenet5_int8 mem 2 --acuracia data/test_images_10000.mem data/test_labels_10000.mem 10000 2>&1) || codigo=$$?; \
	codigo=$${codigo:-0}; \
	h_imgs=$$(sha256sum data/t10k-images-idx3-ubyte.gz | cut -d' ' -f1); \
	h_labs=$$(sha256sum data/t10k-labels-idx1-ubyte.gz | cut -d' ' -f1); \
	{ printf '%s\n' '# ACURACIA INT8 NAS 10000 IMAGENS DE TESTE DO MNIST'; \
	  printf '%s\n' '# Data: '"$$data"; \
	  printf '%s\n' '# Compilador: '"$$versao"; \
	  printf '%s\n' '# Conjunto: MNIST t10k, https://storage.googleapis.com/cvdf-datasets/mnist/t10k-images-idx3-ubyte.gz'; \
	  printf '%s\n' '#            https://storage.googleapis.com/cvdf-datasets/mnist/t10k-labels-idx1-ubyte.gz'; \
	  printf '%s\n' '# sha256 t10k-images-idx3-ubyte.gz: '"$$h_imgs"; \
	  printf '%s\n' '# sha256 t10k-labels-idx1-ubyte.gz: '"$$h_labs"; \
	  printf '%s\n' '# Comando de conversao: python3 scripts/mnist_para_mem.py data (na raiz)'; \
	  printf '%s\n' '# Comando: sw/lenet5_int8 mem 2 --acuracia data/test_images_10000.mem data/test_labels_10000.mem 10000 (na raiz)'; \
	  printf '%s\n' '# codigo de saida: '"$$codigo"; \
	  printf '\n%s\n' '--- conversao e conferencia contra mem/ ---'; printf '%s\n' "$$conv"; \
	  printf '\n%s\n' '--- inferencia em C ---'; printf '%s\n' "$$saida"; \
	} > sw/logs/acuracia_int8_10000.log; \
	cat sw/logs/acuracia_int8_10000.log; exit "$$codigo"

clean:
	$(RM) lenet5_int8 lenet5_int8_arm freq_arm
