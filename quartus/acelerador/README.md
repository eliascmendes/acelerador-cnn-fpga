# Projeto do Quartus do acelerador completo (DE10-Standard)

Projeto do acelerador da LeNet-5 completo para a DE10-Standard (meta M2.5, passo 1, parte 2), com o topo `rtl/top_de10.sv`, o caminho de dados `rtl/conv_datapath.sv` e os demais módulos de `rtl/`, as 100 imagens de `mem/test_images.mem` e os pesos derivados de `mem/` em `rtl/init/`. A compilação é executada por `quartus/compilar.sh acelerador`, que monta uma pasta temporária ASCII com o projeto, `rtl/` (inclusive `rtl/init/`) e `mem/test_images.mem` dentro da pasta do projeto, porque os caminhos do `.qsf` e dos `$readmemh` são relativos a ela. A saída volta para `quartus/acelerador/output_files/`, inclusive o relatório de caminhos `acelerador.caminhos.rpt`, gerado no fim do fluxo por `quartus_sta -t caminhos.tcl`.

Arquivos:

- `acelerador.qpf` e `acelerador.qsf`: dispositivo `5CSXFC6D6F31C6`, família Cyclone V, topo `top_de10`, IP da PLL (`pll/pll_core.qip`), arquivos de `rtl/`, `acelerador.sdc` e os 67 pinos com `set_location_assignment` e `IO_STANDARD`. O reconhecimento automático de registradores de deslocamento fica desligado, para a síntese não trocar as cadeias de contexto da pipeline por `altshift_taps`;
- `acelerador.sdc`: relógio de 20,000 ns em `CLOCK_50`, `derive_pll_clocks` e `derive_clock_uncertainty` (o núcleo roda no relógio da PLL, `...|PLL_OUTPUT_COUNTER|divclk`), falsos caminhos justificados para `KEY`, `SW`, `LEDR` e `HEX0` a `HEX5` (entradas e saídas assíncronas);
- `pll/pll_core.v` e `pll/pll_core.qip`: IP `altera_pll` gerado por `quartus/gerar_pll.sh` (seção abaixo);
- `caminhos.tcl`: executado por `quartus_sta -t caminhos.tcl` na pasta do projeto depois da compilação completa; abre o projeto, lê o `.sdc`, percorre as condições de operação disponíveis (lento e rápido, 1100 mV, 0 °C e 85 °C) e grava `output_files/acelerador.caminhos.rpt` com os 20 piores caminhos de setup e os 20 de hold de cada modelo, com `-npaths 20 -detail full_path`;
- `docs/pinos_de10.md`: tabela dos 67 pinos com pino, padrão de I/O, tabela e página do manual da DE10-Standard, mais a conferência das duas extrações do manual e das portas de `rtl/top_de10.sv` (`scripts/conferir_pinos_de10.py`).

Padrão de I/O das chaves: o manual traz `Depend on JP3` na tabela 3-6; o `.qsf` usa `2.5 V`, posição de fábrica do JP3 (pinos 5 e 6 em curto, tabela 3-13, p. 28). Conferir o jumper na placa antes de gravar: se estiver em outra posição, ajustar o `IO_STANDARD` de `SW[9:0]` no `.qsf`.

## PLL do relógio do núcleo

O núcleo roda a **100 MHz**, gerados a partir do `CLOCK_50` por uma PLL (`rtl/clk_core.sv`). Os arquivos do IP estão versionados em `pll/`, então quem clona o repositório não precisa gerar nada. Para regerar (ou mudar a frequência), com o Quartus Prime Lite 25.1 instalado:

```bash
cd "$HOME/dev/TCC"
bash quartus/gerar_pll.sh                 # 100 MHz
PLL_MHZ=75.0 bash quartus/gerar_pll.sh    # outra frequência
```

O script chama o `ip-generate` do Quartus (`sopc_builder/bin`; `IP_GENERATE` indica outra instalação) com o componente `altera_pll`: entrada de 50 MHz, uma saída, operação `direct` e porta `locked`. A frequência fica só em `PLL_MHZ`; o `.sdc` a deriva do IP. O script retira do `.qip` gerado a linha em que o arquivo inclui a si mesmo, que o Quartus recusa (erro 125093).

## Compilar e registrar a saída

Os comandos abaixo são para colar no terminal do Linux com o Quartus Prime Lite 25.1 instalado. As quatro compilações de 18/12/2026 estão registradas nas seções seguintes, em cinco execuções: a primeira rodou duas vezes e parou no erro 10686 antes da elaboração; a segunda elaborou o topo, terminou a análise e síntese com 0 erros e 51 avisos e parou no Fitter no erro de capacidade 170011; a terceira falhou durante a elaboração de `act_buf`, por um latch em `bank_ctl` (erro 10166), e não chegou ao Fitter; a quarta concluiu todas as etapas com 0 erros e código 0, resolveu o erro de capacidade com 0 M10K no `act_buf` e 80 M10K no `img_mem`, e não atendeu à temporização de 50 MHz (Fmax de 28,88 MHz e folga de setup de -14,627 ns). A quinta compilação, de 19/12/2026, fechou a temporização a 50 MHz (registro em `docs/temporizacao.md`, log em `quartus/relatorios/2026-12-19-quartus-acelerador-5.txt`). A sexta, também de 19/12/2026, é a de referência do RTL atual: fechou a temporização a 100 MHz (log em `quartus/relatorios/2026-12-19-quartus-acelerador-6.txt`). Uma próxima coleta usa o sufixo `-7`.

1. Entre na raiz do repositório:

   ```bash
   cd "$HOME/dev/TCC"
   ```

2. Se `quartus_sh` estiver no `PATH`, siga para o passo 3. Caso contrário, ajuste o caminho abaixo para o diretório da instalação que contém `quartus_sh`:

   ```bash
   export QUARTUS_BIN="$HOME/altera_lite/25.1std/quartus/bin"
   ```

3. Compile e grave a saída literal, inclusive em caso de erro:

   ```bash
   cd "$HOME/dev/TCC"
   set -o pipefail
   log="entrada/$(date +%F)-quartus-acelerador-7.txt"
   (
       date -Is
       if bash quartus/compilar.sh acelerador; then codigo=0; else codigo=$?; fi
       printf 'Código de saída de compilar.sh: %d\n' "$codigo"
       exit "$codigo"
   ) 2>&1 | tee -a "$log"
   ```

   O sufixo `-7` é novo para não acrescentar (`tee -a`) à saída de uma compilação anterior; se houver outra execução, use o sufixo seguinte.

4. Confira o fim do log. Com o RTL atual, o esperado é código 0: folga de setup, de hold, de *recovery* e de *removal* maior ou igual a zero nos quatro modelos, sem aviso de latch, `act_buf` em 16 blocos M10K e `img_mem` em 80. O resumo traz o relógio do núcleo em 100,0 MHz. Na compilação de referência de 19/12/2026 (`docs/temporizacao.md`) as folgas de setup foram 1,255, 1,420, 4,777 e 5,205 ns (lento a 85 °C e a 0 °C, rápido a 85 °C e a 0 °C), com Fmax de 114,35 MHz no lento a 85 °C, os mesmos valores do ensaio 3; uma nova compilação pode diferir pouco deles.

   ```
   acelerador | núcleo a 100,0 MHz (PLL) | Slow 1100mV 85C
   ...
   Conferência da porta de temporização e de memória:
     Latch: sem aviso (10240) em .../acelerador.map.rpt.
     Memória: act_buf em 16 blocos M10K (1 linhas na tabela do Fitter).
     Memória: img_mem em 80 blocos M10K (1 linhas na tabela do Fitter).

   Código de saída de compilar.sh: 0
   ```

   **Roteiro de placa (para janeiro de 2027, com a placa disponível; não faz parte da compilação):** depois de gravar, com `SW[6:0] = 0` e um toque em `KEY[1]`, o esperado para a imagem 0 é `HEX5` = 7 e `HEX3` a `HEX0` = `8E50` (36.432 ciclos).

5. Entregue o arquivo `entrada/AAAA-MM-DD-quartus-acelerador-7.txt` gerado no passo 3. Ele deve trazer a versão do Quartus, os avisos, o resumo de recursos (DSP, ALMs, registradores, blocos M10K, bits de memória e pinos), o resumo e as linhas de conferência de temporização (frequência da PLL, Fmax e folga de *setup* do relógio do núcleo no modelo lento, mais a conferência das folgas dos quatro modelos) e o código de saída. Os relatórios completos ficam em `quartus/acelerador/output_files/` (pasta ignorada pelo git), inclusive `acelerador.caminhos.rpt`, com os 20 piores caminhos de setup e os 20 de hold de cada um dos quatro modelos. Se a compilação parar antes de o `compilar.sh` copiá-los para lá, os relatórios ficam em `<Pasta desta execução>/quartus/acelerador/output_files/` (`acelerador.map.rpt` e `acelerador.fit.rpt`), e podem ser entregues em `entrada/AAAA-MM-DD-quartus-acelerador-7-map.rpt` e `-7-fit.rpt`, como os da segunda e da quarta compilações.

O script compila em uma subpasta nova de `~/.cache/tcc_quartus_build`, fora do `/tmp`, e a pasta de cada execução fica preservada. `QUARTUS_BUILD_DIR` pode indicar outra pasta ASCII, sem espaços. Sem argumentos, `quartus/compilar.sh` continua compilando apenas `mac_int8` e o arranjo de 16 MACs, como antes. `make lint-quartus` roda só `quartus_map --analysis_and_elaboration` do acelerador, na mesma cópia em pasta ASCII que o `compilar.sh` monta, para pegar antes da compilação completa o que o Icarus aceita e o Quartus recusa; código diferente de 0 se houver erro.

## Códigos de saída e regra de detecção

O `quartus/compilar.sh` só sai com código 0 depois de conferir a temporização e, no alvo `acelerador`, o latch e a memória em M10K:

| Código | Significado |
|---|---|
| 0 | compilação concluída, folgas de setup e de hold não negativas nos quatro modelos e, no alvo `acelerador`, sem latch, com `act_buf` em pelo menos 16 blocos M10K (um por banco) e `img_mem` em M10K |
| 1 | outra compilação está usando estes projetos (`flock`) |
| 2 | uso incorreto ou `QUARTUS_BUILD_DIR` inválido |
| 3 | o Quartus falhou em alguma etapa (código devolvido pelo `quartus_sh`) |
| 4 | alguma folga de setup, de hold, de *recovery* ou de *removal* é negativa em algum dos quatro modelos |
| 5 | aviso de latch (10240), `act_buf` com menos de 16 blocos M10K (um por banco) ou `img_mem` fora do M10K; se as condições ocorrerem, sai com 5 e imprime todas |
| 127 | executável do Quartus não encontrado |

O alvo sem argumento (MAC e 16 MACs) aplica só a regra da folga (código 4). As linhas que justificam o código aparecem no fim da saída, na seção `Conferência da porta de temporização e de memória`.

Regra de detecção, lida depois de a compilação terminar:

- **Folgas de setup e de hold:** painéis `"<modelo> Model Setup Summary"` e `"<modelo> Model Hold Summary"` dos quatro modelos (Slow e Fast, 1100 mV, 0 °C e 85 °C) de `acelerador.sta.rpt`, coluna `Slack` de todas as linhas; a folga é negativa quando o valor é menor que zero. O mesmo vale para os painéis de *Recovery* e *Removal*, quando existem. No alvo `acelerador`, o relógio do núcleo é o do contador de saída da PLL (nome com `PLL_OUTPUT_COUNTER|divclk`). No alvo sem argumento, são lidos `quartus/output_files/mac_int8.sta.rpt` e `quartus/estimativa/output_files/mac_array16.sta.rpt`, com o relógio `clk`. Se algum dos oito painéis (quatro de setup e quatro de hold) não trouxer a linha do relógio do núcleo, a folga é tratada como negativa.
- **Latch:** linha com `Warning (10240)` na seção `Analysis & Synthesis Messages` de `acelerador.map.rpt`.
- **Memória em M10K:** tabela `Fitter Resource Utilization by Entity` de `acelerador.fit.rpt`, linhas cujo nó de hierarquia contém `act_buf` e linhas cujo nó contém `img_mem`, coluna `M10Ks`. O `act_buf` está em M10K quando a soma dos M10Ks das suas linhas é pelo menos 16 (um bloco por banco, `N_BANKS = 16` em `rtl/act_buf.sv`; o banco de logits pode somar mais um); a `img_mem` está em M10K quando a soma é pelo menos 1. Sem linha encontrada, conta como fora de M10K.

## Primeira compilação do acelerador (18/12/2026)

O log literal está em [`../relatorios/2026-12-18-quartus-acelerador.txt`](../relatorios/2026-12-18-quartus-acelerador.txt). A primeira compilação foi executada duas vezes em 18/12/2026, às 12:07, pelo Quartus Prime Shell 25.1std.0 Build 1129 SC Lite Edition (command: `quartus_sh --flow compile acelerador`); nas duas, a análise e síntese leu os oito arquivos de `rtl/` (sete antes do topo) e parou no oitavo, `rtl/top_de10.sv`:

```
Error (10686): SystemVerilog error at top_de10.sv(135): IMG_FILE has an aggregate value
```

O `compilar.sh` saiu com código 3 nas duas execuções. Nenhum número de síntese, de recursos ou de temporização foi gerado.

Causa: o parâmetro `IMG_FILE` do topo estava declarado com o tipo `string` (`parameter string IMG_FILE = "mem/test_images.mem"`), e o Quartus Prime 25.1 Lite trata esse tipo como valor agregado e não aceita usá-lo no `$readmemh(IMG_FILE, img_mem)` da linha 135.

Correção: `rtl/top_de10.sv` passou a declarar o parâmetro sem tipo (`parameter IMG_FILE = "mem/test_images.mem"`), mantida a sobreposição `.IMG_FILE("mem/test_images.mem")` de `tb/tb_top_de10.sv`. A forma sem tipo foi aceita pelo Icarus, e as simulações `make sim-top`, `make sim-top-bug`, `make sim-rede` e `make sim-rede-bug` foram repetidas depois da troca, com os mesmos números de antes: 1.243 verificações e 0 erros, 478 erros e `vvp` 1, 1.500 verificações e 0 erros, 454 erros e `vvp` 1. O aceite da forma sem tipo pelo Quartus ficou comprovado na segunda compilação (seção seguinte): o erro 10686 não apareceu, `top_de10` foi elaborado e a análise e síntese terminou com `Quartus Prime Analysis & Synthesis was successful. 0 errors, 51 warnings`. A lógica do topo, os pinos, o `.qsf` e o `.sdc` não mudaram com essa troca.

Outras construções do mesmo tipo em `rtl/`: todos os arquivos de `rtl/` listados no `acelerador.qsf` foram lidos e não há outro `parameter string`, `localparam string`, parâmetro com tipo agregado ou `string` em código sintetizável; os parâmetros restantes são `int` e `bit` (valores escalares), e os outros `$readmemh` de `rtl/param_mem.sv` usam caminhos literais.

## Segunda compilação do acelerador (18/12/2026, 12:56 a 13:09)

O log literal está em [`../relatorios/2026-12-18-quartus-acelerador-2.txt`](../relatorios/2026-12-18-quartus-acelerador-2.txt) (cópia sem edição de `entrada/2026-12-18-quartus-acelerador.txt`). Os relatórios de mapeamento e de posicionamento estão em [`../relatorios/2026-12-18-quartus-acelerador-2-map.rpt`](../relatorios/2026-12-18-quartus-acelerador-2-map.rpt) e [`../relatorios/2026-12-18-quartus-acelerador-2-fit.rpt`](../relatorios/2026-12-18-quartus-acelerador-2-fit.rpt) (cópias sem edição dos arquivos de `entrada/`). A compilação partiu às 12:56:03 com o RTL já corrigido e o mesmo Quartus Prime Shell 25.1std.0 Build 1129 SC Lite Edition, terminou às 13:09:37 com `compilar.sh` em código 3, depois de 13 min 34 s.

**Aceite do parâmetro sem tipo.** Nesta execução o erro 10686 não apareceu. O log traz `Info (12021): Found 1 design units, including 1 entities, in source file rtl/top_de10.sv` (linha 49), `Info (12127): Elaborating entity "top_de10" for the top level hierarchy` (linha 51) e, ao fim da análise e síntese, `Info: Quartus Prime Analysis & Synthesis was successful. 0 errors, 51 warnings` (linha 417). Com isso, a forma sem tipo do parâmetro `IMG_FILE` foi aceita tanto pelo Icarus quanto pelo Quartus Prime 25.1 Lite.

**Erro de capacidade no posicionamento.** O Fitter parou com:

```
Error (170011): Design contains 139178 blocks of type combinational node.  However, the device contains only 83820 blocks.
```

A seção "Analysis & Synthesis Resource Utilization by Entity" do `2026-12-18-quartus-acelerador-2-map.rpt` (linhas 409 a 411) traz:

| Entidade | ALUTs combinacionais (próprios) | Registradores (próprios) | Bits de memória em bloco | DSP |
|---|---:|---:|---:|---:|
| `top_de10` | 139.178 (12.599) | 22.476 (59) | 540.509 | 96 |
| `conv_datapath:u_dp` | 126.560 (1.834) | 22.417 (1.082) | 540.509 | 96 |
| `act_buf:u_act` | 119.820 (119.820) | 20.648 (20.648) | 0 | 0 |

Causa, em duas partes:

1. **`act_buf`.** Os 2.564 bytes de ativações estavam num arranjo único com 17 portas de leitura de endereço livre (as 16 pistas do `rd16` e o `rd1`). O Quartus não conseguiu usar blocos M10K e transformou cada byte em registrador com os multiplexadores das 17 portas: 119.820 ALUTs (86,09% dos 139.178 do topo: 100 × 119.820 / 139.178 = 86,09%), 20.648 registradores e 0 bits de memória em bloco.
2. **`img_mem`.** O log traz `Info (276007): RAM logic "img_mem" is uninferred due to asynchronous read logic` (linha 89): a memória das 100 imagens (78.400 bytes) também ficou em lógica, porque era lida no mesmo `always_ff` com reset assíncrono e com dois endereços (`SW[6:0] * IMG_N` e `base_r + idx_r`). A linha 90 traz `Critical Warning (127005): Memory depth (131072) in the design file differs from memory depth (78400) in the Memory Initialization File`, que registra a diferença entre a profundidade do arquivo do projeto (131.072) e a do arquivo de inicialização (78.400). Na quarta compilação, `WIDTHAD_A = 17` coexistiu com `NUMWORDS_A = 78400` (linhas 88 e 89 do log da quarta compilação), e o aviso não reapareceu; os 17 bits de endereço permitem 131.072 endereços sem obrigar a implementação de todas essas palavras, e os logs não isolam a causa do 127005.

A memória em bloco da segunda compilação aparece no relatório de mapeamento e no relatório parcial do Fitter (`2026-12-18-quartus-acelerador-2-fit.rpt`, linhas 294 a 299 e 4600 a 4603). As três ROMs de `param_mem` ocupam 540.464 bits (20.400 de `conv_rom`, 512.512 de `dense_rom`, 7.552 de `bias_rom`) e foram registradas em 4 + 64 + 1 = 69 blocos M10K, contra os 56 do modelo teórico (3 + 52 + 1, em `docs/memoria_parametros.md`). Separado das ROMs, o `altshift_taps` (45 bits) ocupa 1 bloco M10K; o `top_de10` soma 540.509 bits de memória em bloco, e o Fitter registrou 70 de 553 blocos M10K (12,66%) e 716.800 bits de implementação (70 × 10.240; 12,66%). Os multiplicadores estão em 96 DSP, como esperado; o problema apontado pelo erro 170011 estava todo em `act_buf` e em `img_mem`.

**Correções feitas no código (avaliadas na quarta compilação, seção seguinte).**

1. `rtl/act_buf.sv`: os 2.564 bytes foram organizados em 16 bancos intercalados pelo endereço módulo 16, com 161 palavras de 8 bits por banco (a palavra é `endereço / 16` e o banco é `endereço % 16`). Cada banco é uma memória simples de duas portas, com uma escrita e uma leitura registrada, sem reset no registrador de saída, na intenção de que o Quartus inferisse um bloco M10K por banco; na quarta compilação isso não ocorreu e o `act_buf` ficou em lógica, com 0 M10K (seção seguinte). A porta `rd16` lê uma posição de cada banco e remonta a palavra de 128 bits na saída por rotação de `base mod 16` posições, mascarando as pistas fora do mapa ou do preenchimento; a porta `rd1` lê um único banco. `rd1` e `rd16` compartilham a porta de leitura de cada banco, porque em `rtl/conv_datapath.sv` nunca são habilitadas no mesmo ciclo (`rd16` durante as convoluções; `rd1` nas densas ou na conferência com `run = 0`; `ctrl_dense` só é armado em `conv_end`, quando `ctrl_conv` já está ocioso). A interface, a latência de 1 ciclo, o preenchimento com zeros e o comportamento das escritas não mudaram; o banco de logits continua com 10 palavras de 32 bits e leitura registrada. A saída inativa das duas portas está explicitada no cabeçalho e em `docs/buffers_ativacao.md`: só vale quando a outra porta também está desabilitada, porque uma leitura habilitada da outra porta pode alterar o banco e a saída inativa, que o caminho de dados não usa. No `always_comb : bank_ctl`, `bank_lane_calc` passou a ser calculado no início de cada iteração do laço, fora do `if (rd16_en)`, sem mudar o comportamento; era o latch que parou a terceira compilação. Os demais `always_comb` de `rtl/act_buf.sv` e `rtl/top_de10.sv` foram conferidos e atribuem todas as variáveis em todos os caminhos. A organização lógica, a estimativa que não se confirmou e a distribuição real de M10K estão em `docs/buffers_ativacao.md`.
2. `rtl/top_de10.sv`: a leitura de `img_mem` passou para um `always_ff` próprio, sem reset, com um único endereço escolhido antes da borda (`img_raddr`): em repouso, `SW[6:0] * IMG_N` para índice válido (0 a 99) e 0 fora disso; na cópia, `base_r + idx_r`. O comportamento do topo não mudou (as 100 imagens, a cópia de 784 ciclos e a contagem de um ciclo por borda); o valor do contador passou a 36.427 com o pipeline de 19/12 e a 36.432 com o pipeline da PLL, na mesma data (o valor anterior está no relatório da quarta compilação). Na quarta compilação o `Info (276007)` não reapareceu, a `img_mem` foi inferida em 80 blocos M10K com profundidade de 78.400 palavras (627.200 bits), e o `Critical Warning (127005)` também não reapareceu: a profundidade implementada foi 78.400, não 131.072 (ver seção seguinte).

**Memória em bloco: estimativa anterior à quarta compilação.** A base da segunda compilação, medida no relatório parcial do Fitter, é de 70 blocos (69 das três ROMs de `param_mem` mais 1 de `altshift_taps`). `act_buf`: 16 bancos de 161 palavras × 8 bits cabem em um bloco M10K cada (aspecto 1.024 × 10: 161 ≤ 1.024 na profundidade e 8 ≤ 10 na largura), 16 blocos; o banco de logits (10 × 32) cabe em 1 bloco no aspecto 256 × 40 ou, se o Quartus preferir lógica, fica em 320 registradores; total de 16 a 17 blocos (2,89% a 3,07% dos 553). `img_mem`: 78.400 bytes × 8 = 627.200 bits; com blocos de 1.024 palavras na profundidade e 8 bits na largura, são ⌈78.400 / 1.024⌉ = 77 blocos se a profundidade efetiva for 78.400, ou 131.072 / 1.024 = 128 blocos se o Quartus usar os 2^17 endereços possíveis (a profundidade de 131.072 que o aviso 127005 registrou na segunda compilação); 13,92% a 23,15% dos 553. Com a base parcial de 70 blocos, o total fica entre 70 + 16 + 77 = 163 e 70 + 17 + 128 = 215 blocos, ou 29,48% a 38,88% dos 553 M10K do dispositivo. A título de comparação, com a base teórica das ROMs (56 + 1 do `altshift_taps` = 57 blocos), seriam 57 + 16 + 77 = 150 e 57 + 17 + 128 = 202 blocos (27,12% a 36,53%). São cenários anteriores à quarta compilação, que não confirmou a estimativa do `act_buf` (0 M10K, e não 16 ou 17) e ficou dentro do intervalo previsto para a `img_mem` (80 blocos, dentro de 77 a 128).

**Verificação em simulação depois da correção.** Os alvos `make sim-act`, `sim-act-bug`, `sim-conv1`, `sim-conv1-bug`, `sim-conv2`, `sim-conv2-bug`, `sim-fc12`, `sim-fc12-bug`, `sim-rede`, `sim-rede-bug`, `sim-top` e `sim-top-bug` foram executados uma vez, em lote, com o código corrigido (inclusive o cálculo de `bank_lane_calc` fora do `if`), e os logs em `sim/logs/` repetiram os números de referência: `act_buf` 272.221 verificações e 0 erros (16.252 erros com a falha injetada, `vvp` 1); conv1 118.000 e 0 (36.744); conv2 40.400 e 0 (17.189); fc12 20.800 e 0 (4.764); rede 1.500 e 0 (454, `vvp` 1); topo 1.243 e 0 (478, `vvp` 1), com o contador de ciclos igual nas 100 imagens (o valor da época está no relatório da quarta compilação; com o pipeline da PLL é 36.432, ver `docs/temporizacao.md`).

## Terceira compilação do acelerador (18/12/2026, 17:02 a 17:04)

O log literal está em [`../relatorios/2026-12-18-quartus-acelerador-3.txt`](../relatorios/2026-12-18-quartus-acelerador-3.txt) (cópia sem edição de `entrada/2026-12-18-quartus-acelerador-3.txt`), com o mesmo Quartus Prime Shell 25.1std.0 Build 1129 SC Lite Edition. O comando começou às 17:02:30 (linha 1); o Shell registra 1 min 32 s, das 17:02:31 (linha 23) às 17:04:03 (linha 96, `Elapsed time: 00:01:32` na linha 97), e a diferença entre a data do comando e o fim é 1 min 33 s. O `compilar.sh` saiu com código 3; a análise e síntese levou 1 min 30 s e falhou, e o Fitter não foi executado.

A análise leu os oito arquivos de `rtl/`, elaborou `top_de10` (linha 51) e iniciou a elaboração de `act_buf` (linha 80, `Info (12128): Elaborating entity "act_buf"`), que falhou durante a elaboração:

```
Warning (10240): Verilog HDL Always Construct warning at act_buf.sv(338): inferring latch(es) for variable "bank_lane_calc", which holds its previous value in one or more paths through the always construct
Error (10166): SystemVerilog RTL Coding error at act_buf.sv(338): always_comb construct does not infer purely combinational logic.
Error (12152): Can't elaborate user hierarchy "conv_datapath:u_dp|act_buf:u_act"
```

As linhas 81 a 83 do log trazem esses três avisos e erros; a linha 84 traz `Quartus Prime Analysis & Synthesis was unsuccessful. 2 errors, 26 warnings` e a linha 99, `Código de saída de compilar.sh: 3`. O Fitter não chegou a rodar na terceira compilação, e a organização em 16 bancos do `act_buf` e a leitura síncrona de `img_mem` só foram avaliadas na quarta (seção seguinte).

Causa: no `always_comb : bank_ctl` (linha 338 de `rtl/act_buf.sv`), `bank_lane_calc` só recebia valor dentro de `if (rd16_en)`; nos demais caminhos guardava o valor anterior, o que é um latch. O Icarus aceitava; o Quartus recusa `always_comb` que não infere lógica puramente combinacional.

Correção: `bank_lane_calc` passou a ser calculado no início de cada iteração do laço, fora do condicional (`bank_lane_calc = (bank_i_calc - int'(rot16)) & (N_BANKS - 1)`), sem mudar o comportamento, e os demais `always_comb` de `rtl/act_buf.sv` e `rtl/top_de10.sv` foram conferidos. A quarta compilação, na seção seguinte, avaliou essa correção: o Quartus concluiu a análise e síntese sem os erros 10166 e 12152, e o Fitter sem o erro 170011. O log da próxima execução deve usar nome novo, `entrada/AAAA-MM-DD-quartus-acelerador-5.txt`, para não misturar com o das compilações já registradas.

## Quarta compilação do acelerador (18/12/2026, 17:33 a 17:47)

O log literal está em [`../relatorios/2026-12-18-quartus-acelerador-4.txt`](../relatorios/2026-12-18-quartus-acelerador-4.txt) (cópia sem edição de `entrada/2026-12-18-quartus-acelerador-4.txt`), com o mesmo Quartus Prime Shell 25.1std.0 Build 1129 SC Lite Edition. Os relatórios de mapeamento, posicionamento e temporização estão em [`../relatorios/2026-12-18-quartus-acelerador-4-map.rpt`](../relatorios/2026-12-18-quartus-acelerador-4-map.rpt), [`../relatorios/2026-12-18-quartus-acelerador-4-fit.rpt`](../relatorios/2026-12-18-quartus-acelerador-4-fit.rpt) e [`../relatorios/2026-12-18-quartus-acelerador-4-sta.rpt`](../relatorios/2026-12-18-quartus-acelerador-4-sta.rpt) (cópias sem edição dos arquivos de `quartus/acelerador/output_files/`). O comando começou às 17:33:31 (linha 1) e o Shell terminou às 17:47:34 (linha 659), depois de 14 min 3 s; o Shell registra 14 min 1 s, das 17:33:33 (linha 23) às 17:47:34 (linha 659, `Elapsed time: 00:14:01` na linha 660). A análise e síntese levou 3 min 12 s (17:33:34 a 17:36:46, linhas 31, 439 e 440) e terminou com `Quartus Prime Analysis & Synthesis was successful. 0 errors, 46 warnings` (linha 437); o Fitter levou 10 min 04 s (17:36:48 a 17:46:52, linhas 445, 500 e 501) e terminou com `Quartus Prime Fitter was successful. 0 errors, 5 warnings` (linha 498); a compilação completa terminou com `Quartus Prime Full Compilation was successful. 0 errors, 55 warnings` (linha 655) e `Código de saída de compilar.sh: 0` (linha 673). O erro 10686, os erros 10166 e 12152 e o erro 170011 não apareceram.

**Capacidade resolvida.** O resumo de recursos (linhas 663 a 672 do log e `acelerador.fit.summary`) registra: 96 de 112 DSP (85,71%), 15.802 de 41.910 ALMs (37,70%), 22.805 registradores, 150 de 553 blocos M10K (27,12%), 1.167.709 de 5.662.720 bits de memória em bloco (20,62%) e 67 de 499 pinos (13,43%). A distribuição dos 150 blocos M10K, pelas linhas 4851 a 4855 e pela tabela "Fitter Resource Utilization by Entity" (linhas 1720 a 1730) do `-4-fit.rpt`, é:

| Instância | Blocos M10K | Bits de memória em bloco |
|---|---:|---:|
| `img_mem` (profundidade 78.400, 8 bits) | 80 | 627.200 |
| `param_mem:conv_rom` | 4 | 20.400 |
| `param_mem:dense_rom` | 64 | 512.512 |
| `param_mem:bias_rom` | 1 | 7.552 |
| `altshift_taps` | 1 | 45 |
| **Total** | **150** | **1.167.709** |

Contas: 80 + 4 + 64 + 1 + 1 = 150 blocos; 627.200 + 20.400 + 512.512 + 7.552 + 45 = 1.167.709 bits; 150 × 10.240 = 1.536.000 bits de implementação alocados. O `act_buf` contribui com **0 blocos M10K** e 0 bits de memória em bloco: os 16 bancos lógicos e o banco de logits foram implementados em lógica, com 10.899 ALUTs combinacionais e 20.763 registradores no Fitter (linha 1730 do `-4-fit.rpt`; no mapa, 10.897 ALUTs e 20.762 registradores, linha 421 do `-4-map.rpt`). Contra os 119.820 ALUTs do `act_buf` na segunda compilação, a queda no mapa é de 119.820 - 10.897 = 108.923 ALUTs, e é ela que resolve o erro 170011 sem converter as ativações em M10K. A `img_mem` foi inferida em 80 blocos, com profundidade de 78.400 palavras, e os avisos `Info (276007)` e `Critical Warning (127005)` não reapareceram no log da quarta compilação. A estimativa anterior, de 16 a 17 blocos para o `act_buf` e de 77 a 128 para a `img_mem`, não se confirmou para o `act_buf` e ficou dentro do intervalo para a `img_mem`.

**Temporização não atende a 50 MHz.** O relatório de temporização (`-4-sta.rpt`, linhas 144 a 148, 160 a 164 e 402, e log linhas 530 a 564) registra `Critical Warning (332148): Timing requirements not met` no modelo lento de 1.100 mV e 85 °C, com `Worst-case setup slack is -14.627` (linha 532, TNS de -1892,840 ns na linha 535) e Fmax de 28,88 MHz (linha 148 do `-4-sta.rpt`). A conta confere: 20,000 - (-14,627) = 34,627 ns, e 1.000 / 34,627 = 28,88 MHz. No modelo lento a 0 °C a folga de setup também é negativa, -14,404 ns (linha 564). O código de saída 0 confirma apenas que a compilação terminou; não comprova operação a 50 MHz, que exige folga de setup não negativa no modelo lento. O relatório `.sta.rpt` resume a temporização por relógio e não identifica os extremos do pior caminho; o detalhamento dos caminhos de setup ainda não foi extraído.

## Ensaio de 19/12/2026 (instrumentação e diagnóstico, RTL sem mudança)

Ensaio executado por mim em 19/12/2026 com `bash quartus/compilar.sh acelerador`, depois de instrumentar o script do passo 1 do plano de temporização: pasta padrão `~/.cache/tcc_quartus_build` preservada, `quartus_sta -t caminhos.tcl` gerando `acelerador.caminhos.rpt`, códigos 4 e 5 e `make lint-quartus`. O log literal está em [`../relatorios/2026-12-19-ensaio-1.txt`](../relatorios/2026-12-19-ensaio-1.txt) e o relatório de caminhos em [`../relatorios/2026-12-19-ensaio-1-caminhos.rpt`](../relatorios/2026-12-19-ensaio-1-caminhos.rpt); o diagnóstico está em [`../../docs/temporizacao.md`](../../docs/temporizacao.md). É ensaio de diagnóstico, não a compilação de referência de `entrada/`.

O ensaio repetiu a 4ª compilação: 15.802 ALMs, 22.805 registradores, 150 blocos M10K, 96 DSP, Fmax de 28,88 MHz, folga de setup de -14,627 ns (lento a 85 °C) e -14,404 ns (lento a 0 °C), e os oito valores de folga de setup e de hold iguais aos da 4ª, portanto sem diferença a explicar. O `compilar.sh` saiu com código 5, com folga negativa em dois modelos e `act_buf` em 0 M10K (as linhas estão no log). O relatório de caminhos tem 20 caminhos de setup e 20 de hold em cada um dos quatro modelos; o pior caminho de setup está em `rtl/conv_datapath.sv` (argmax em série dos 10 logits da fc3, 41 níveis de lógica, 34,028 ns, 0 DSP) e nenhum dos 160 caminhos passa por `rtl/requant.sv`.

O `make lint-quartus` foi executado no mesmo dia sobre o RTL do passo 1, anterior às mudanças dos passos 2 e 3: 0 erros, 25 avisos, 59 s no Quartus (1 min no relógio), log em [`../relatorios/2026-12-19-lint-ensaio.txt`](../relatorios/2026-12-19-lint-ensaio.txt).
