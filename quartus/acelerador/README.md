# Projeto do Quartus do acelerador completo (DE10-Standard)

Projeto do acelerador da LeNet-5 completo para a DE10-Standard (meta M2.5, passo 1, parte 2), com o topo `rtl/top_de10.sv`, o caminho de dados `rtl/conv_datapath.sv` e os demais módulos de `rtl/`, as 100 imagens de `mem/test_images.mem` e os pesos derivados de `mem/` em `rtl/init/`. A compilação é executada por `quartus/compilar.sh acelerador`, que monta uma pasta temporária ASCII com o projeto, `rtl/` (inclusive `rtl/init/`) e `mem/test_images.mem` dentro da pasta do projeto, porque os caminhos do `.qsf` e dos `$readmemh` são relativos a ela. A saída volta para `quartus/acelerador/output_files/`.

Arquivos:

- `acelerador.qpf` e `acelerador.qsf`: dispositivo `5CSXFC6D6F31C6`, família Cyclone V, topo `top_de10`, arquivos de `rtl/`, `acelerador.sdc` e os 67 pinos com `set_location_assignment` e `IO_STANDARD`;
- `acelerador.sdc`: relógio `clk` de 20,000 ns em `CLOCK_50`, incerteza de 200 ps no setup e 100 ps no hold, falsos caminhos justificados para `KEY`, `SW`, `LEDR` e `HEX0` a `HEX5` (entradas e saídas assíncronas);
- `docs/pinos_de10.md`: tabela dos 67 pinos com pino, padrão de I/O, tabela e página do manual da DE10-Standard, mais a conferência das duas extrações do manual e das portas de `rtl/top_de10.sv` (`scripts/conferir_pinos_de10.py`).

Padrão de I/O das chaves: o manual traz `Depend on JP3` na tabela 3-6; o `.qsf` usa `2.5 V`, posição de fábrica do JP3 (pinos 5 e 6 em curto, tabela 3-13, p. 28). Conferir o jumper na placa antes de gravar: se estiver em outra posição, ajustar o `IO_STANDARD` de `SW[9:0]` no `.qsf`.

## Compilar e registrar a saída

Os comandos abaixo são para colar no terminal do Linux com o Quartus Prime Lite 25.1 instalado. O resultado ainda não foi gerado: a compilação do acelerador completo é executada na máquina com Quartus, e a saída literal vai para `entrada/`.

1. Entre na raiz do repositório:

   ```bash
   cd "$HOME/dev/TCC"
   ```

2. Se `quartus_sh` estiver no `PATH`, siga para o passo 3. Caso contrário, ajuste o caminho abaixo para o diretório da instalação que contém `quartus_sh`:

   ```bash
   export QUARTUS_BIN="$HOME/altera_lite/25.1std/quartus/bin"
   ```

3. Compile e grave a saída literal, inclusive em caso de erro. O arquivo usa a data da execução; se repetir no mesmo dia, o comando acrescenta a nova saída ao mesmo arquivo:

   ```bash
   cd "$HOME/dev/TCC"
   set -o pipefail
   log="entrada/$(date +%F)-quartus-acelerador.txt"
   (
       date -Is
       if bash quartus/compilar.sh acelerador; then codigo=0; else codigo=$?; fi
       printf 'Código de saída de compilar.sh: %d\n' "$codigo"
       exit "$codigo"
   ) 2>&1 | tee -a "$log"
   ```

4. Entregue o arquivo `entrada/AAAA-MM-DD-quartus-acelerador.txt` gerado no passo 3. Ele deve trazer a versão do Quartus, os avisos, o resumo de recursos (DSP, ALMs, registradores, blocos M10K, bits de memória e pinos) e de temporização (Fmax e folga de *setup* de `clk` no modelo lento a 50 MHz) e o código de saída. Os relatórios completos ficam em `quartus/acelerador/output_files/` (pasta ignorada pelo git).

O script compila em uma subpasta nova de `/tmp/tcc_quartus_build` e imprime o caminho. `QUARTUS_BUILD_DIR` pode indicar outra pasta ASCII, sem espaços. Sem argumentos, `quartus/compilar.sh` continua compilando apenas `mac_int8` e o arranjo de 16 MACs, como antes.
