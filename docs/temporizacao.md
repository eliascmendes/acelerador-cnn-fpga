# Temporização do acelerador

Passos 1 a 3 do [plano de temporização](plano_temporizacao.md), 19/12/2026: instrumentação, diagnóstico, fechamento dos 50 MHz e, com PLL, dos 100 MHz. Os números dos ensaios são de diagnóstico e não entram no texto do TCC; os das duas compilações de referência, a [de 50 MHz](#compilação-de-referência-a-50-mhz-19122026) e a [de 100 MHz](#compilação-de-referência-a-100-mhz-19122026), têm seções próprias. A versão atual do RTL é a de [100 MHz com PLL](#100-mhz-com-pll-passo-3).

## Instrumentação (passo 1)

- `quartus/compilar.sh`: a pasta de compilação padrão passou de `/tmp/tcc_quartus_build` para `~/.cache/tcc_quartus_build`, fora do `/tmp`, e cada execução fica preservada (`ensaio.XXXXXXXX`). `QUARTUS_BUILD_DIR` continua valendo. No alvo `acelerador`, depois da compilação completa, `quartus_sta -t caminhos.tcl` grava `output_files/acelerador.caminhos.rpt` com os 20 piores caminhos de setup e os 20 de hold nos quatro modelos (lento e rápido, 1100 mV, 0 °C e 85 °C), com `-npaths 20 -detail full_path`; o relatório é copiado junto com as outras saídas para `quartus/acelerador/output_files/`.
- Códigos de saída novos, depois de a compilação terminar: **4** quando alguma folga de setup ou de hold é negativa em algum modelo; **5** quando há aviso de latch (`Warning (10240)`), quando `act_buf` fica com menos de 16 blocos M10K (um por banco, `N_BANKS = 16` em `rtl/act_buf.sv`) ou quando `img_mem` fica sem bloco M10K. Com as duas condições, sai com 5 e imprime as duas. Os códigos 1, 2, 3 e 127 mantêm o significado, o `flock` continua, e o alvo sem argumento (MAC e 16 MACs) aplica só a regra da folga (código 4). A regra de detecção (linhas e colunas lidas de `acelerador.sta.rpt`, `acelerador.map.rpt` e `acelerador.fit.rpt`) está no cabeçalho de `quartus/compilar.sh` e em `quartus/acelerador/README.md`.
- `make lint-quartus`: só `quartus_map --analysis_and_elaboration` do acelerador, sobre a mesma cópia em pasta ASCII que o `compilar.sh` monta (`quartus/comum.sh`). No RTL do passo 2: 0 erros, 22 avisos, código 0; log em `quartus/relatorios/2026-12-19-lint.txt`. No RTL anterior ao passo 2: 0 erros, 25 avisos, 59 s no Quartus (1 min no relógio), código 0; log em `quartus/relatorios/2026-12-19-lint-ensaio.txt`.

## Ensaio de 19/12/2026 (RTL sem mudança)

Executado por mim em 19/12/2026 com `bash quartus/compilar.sh acelerador`, o mesmo RTL da 4ª compilação. O log literal está em [`../quartus/relatorios/2026-12-19-ensaio-1.txt`](../quartus/relatorios/2026-12-19-ensaio-1.txt) e o relatório de caminhos em [`../quartus/relatorios/2026-12-19-ensaio-1-caminhos.rpt`](../quartus/relatorios/2026-12-19-ensaio-1-caminhos.rpt). A pasta da execução, preservada, é `~/.cache/tcc_quartus_build/ensaio.ZEBQ2jhG`.

O comando começou às 08:53:03 e terminou às 09:03:33 (10 min 30 s no relógio). O Quartus Prime Shell registra 9 min 50 s: análise e síntese 2 min 07 s, Fitter 6 min 56 s e a análise de temporização do fluxo 30 s; o `quartus_sta -t caminhos.tcl` levou mais 40 s. Recursos: 15.802 de 41.910 ALMs, 22.805 registradores, 150 de 553 blocos M10K, 96 de 112 DSP, 67 de 499 pinos, 1.167.709 de 5.662.720 bits de memória, os mesmos valores da 4ª compilação.

O `compilar.sh` saiu com **código 5**. As linhas que o justificam, no fim do log:

```
Conferência da porta de temporização e de memória:
  Folga negativa (acelerador): acelerador.sta.rpt, Slow 1100mV 85C Model Setup Summary, clk = -14.627 ns
  Folga negativa (acelerador): acelerador.sta.rpt, Slow 1100mV 0C Model Setup Summary, clk = -14.404 ns
  Latch: sem aviso (10240) em /home/eliasmendes/dev/TCC/quartus/acelerador/output_files/acelerador.map.rpt.
  Memória: act_buf em 0 blocos M10K, fora do M10K (1 linhas na tabela do Fitter).
  Memória: img_mem em 80 blocos M10K (1 linhas na tabela do Fitter).

Conferência reprovada: aviso de latch (10240) ou memória do act_buf ou da img_mem fora do M10K (código 5).
Conferência reprovada: folga de setup ou de hold negativa em pelo menos um modelo (código 4).
Código de saída de compilar.sh: 5
```

As duas condições ocorreram: folga de setup negativa em dois modelos e `act_buf` fora do M10K. O script sai com 5 e imprime as duas.

### Folga de setup e de hold nos quatro modelos

Valores em ns, do modelo `clk` a 50 MHz (período de 20,000 ns). A coluna da 4ª compilação vem de `quartus/relatorios/2026-12-18-quartus-acelerador-4.txt` (linhas 529 a 638) e do `-4-sta.rpt`; a do ensaio, do `2026-12-19-ensaio-1.txt`.

| Modelo | Setup ensaio | Setup 4ª | Hold ensaio | Hold 4ª | Fmax ensaio (MHz) | Fmax 4ª (MHz) |
|---|---:|---:|---:|---:|---:|---:|
| Slow 1100mV 85C | -14,627 | -14,627 | 0,258 | 0,258 | 28,88 | 28,88 |
| Slow 1100mV 0C | -14,404 | -14,404 | 0,275 | 0,275 | 29,07 | 29,07 |
| Fast 1100mV 85C | 0,153 | 0,153 | 0,076 | 0,076 | não informada | não informada |
| Fast 1100mV 0C | 1,960 | 1,960 | 0,069 | 0,069 | não informada | não informada |

Os oito valores de folga são idênticos aos da 4ª compilação, e os recursos também; não houve diferença a explicar. O painel de Fmax do `.sta.rpt` existe só para os modelos lentos (Slow 1100mV 85C e 0C), por isso os modelos rápidos aparecem como "não informada".

A conta da Fmax confere: 20,000 - (-14,627) = 34,627 ns, e 1.000 / 34,627 = 28,88 MHz.

### Piores caminhos

O relatório `acelerador.caminhos.rpt` tem 160 linhas `Path #`: 20 de setup e 20 de hold em cada um dos quatro modelos (`grep -c '^Path #'` = 160; `grep -c 'Report Timing: Found 20 setup paths'` = 4 e `grep -c 'Report Timing: Found 20 hold paths'` = 4; a contagem por bloco `Modelo:` e tipo dá 20 em cada um dos oito blocos).

**Setup.** Em todos os modelos, os 20 piores caminhos de setup partem dos registradores do viés da fc3 (`conv_datapath:u_dp|bias_d[...]`) ou do acumulador da MAC (`conv_datapath:u_dp|mac_int8:macs[0].u_mac|acc[...]`) e terminam em `conv_datapath:u_dp|pred_class[...]`. O pior de cada modelo:

| Modelo | Pior caminho (de -> para) | Folga (ns) | Atraso de dado (ns) | Níveis de lógica | Blocos DSP no caminho |
|---|---|---:|---:|---:|---:|
| Slow 1100mV 85C | `conv_datapath:u_dp\|bias_d[1][4]` -> `conv_datapath:u_dp\|pred_class[3]` | -14,627 | 34,028 | 41 | 0 |
| Slow 1100mV 0C | `conv_datapath:u_dp\|bias_d[1][4]` -> `conv_datapath:u_dp\|pred_class[3]` | -14,404 | 33,820 | 41 | 0 |
| Fast 1100mV 85C | `conv_datapath:u_dp\|mac_int8:macs[0].u_mac\|acc[1]~DUPLICATE` -> `conv_datapath:u_dp\|pred_class[2]` | 0,153 | 19,446 | 36 | 0 |
| Fast 1100mV 0C | `conv_datapath:u_dp\|mac_int8:macs[0].u_mac\|acc[1]~DUPLICATE` -> `conv_datapath:u_dp\|pred_class[2]` | 1,960 | 17,643 | 38 | 0 |

No modelo lento a 85 °C, o pior caminho (Path #1) tem chegada em 37,839 ns, exigido em 23,212 ns e folga de -14,627 ns (margem de 200 ps no setup e -0,399 ns de *clock skew*). Os outros 19 caminhos de setup desse modelo têm 41 níveis de lógica, atraso de dado entre 33,965 e 34,027 ns, folga entre -14,567 e -14,626 ns, e partem de `bias_d[1][4]`, `bias_d[1][2]~DUPLICATE` ou `mac_int8:macs[0].u_mac|acc[0]`.

Os elementos das tabelas de chegada de todos os 20 caminhos de setup de cada modelo são os somadores `Add0`/`Add1` (a soma do logit, `acc + bias`) e a cadeia de comparadores `LessThan1` a `LessThan9` com `fc3_best` e `fc3_best_idx`. Nenhum dos 160 caminhos cita `requant`, `u_rq` ou `DSP` (a busca por `DSP` no arquivo inteiro, sem diferenciar maiúsculas, dá 0).

**Hold.** Os 20 piores caminhos de hold de cada modelo são de um registrador para ele mesmo (ou para a cópia duplicada `~DUPLICATE`), com 1 nível de lógica. O pior é `conv_datapath:u_dp|d_drain_idx[3]` -> `conv_datapath:u_dp|d_drain_idx[3]~DUPLICATE`, com folga de 0,258 ns no modelo lento a 85 °C (atraso de dado de 0,448 ns), 0,275 ns no lento a 0 °C (0,463 ns), 0,076 ns no rápido a 85 °C (0,215 ns) e 0,069 ns no rápido a 0 °C (0,202 ns). Aparecem ainda `ciclos`, `estado`, `run`, `lg_wr_idx`, `lg_wr_left`, `ctrl_conv` (`row_r`, `ch_r`, `grp_r`) e `ctrl_dense` (`grp_r`, `layer_r`). Nenhum bloco DSP nos caminhos de hold.

### Conclusão sobre a suspeita do `rtl/requant.sv`

**O `rtl/requant.sv` não é o caminho crítico desta compilação.** O pior caminho está em `rtl/conv_datapath.sv`: o argmax em série dos 10 logits da fc3, no bloco `always_comb : fc3_logits` (linhas 632 a 653), que calcula `logit[kf] = acc[kf] + bias_d[kf]` e compara os 10 logits com `fc3_best` num encadeamento de nove comparadores (`LessThan1` a `LessThan9`). De `bias_d` ou `acc` até `pred_class` são 41 níveis de lógica e 34,028 ns no modelo lento a 85 °C, sem nenhum bloco DSP.

A suspeita do plano de 19/12, de que o `requant` seria o responsável pela folga negativa, não se confirmou. O ensaio não mede a folga do caminho da requantização, porque o relatório traz só os 20 piores de cada modelo e nenhum deles passa por `requant`: no modelo lento a 85 °C, a requantização tem folga melhor que -14,567 ns (a do vigésimo pior caminho), mas o valor dela não foi medido. Pelo ensaio, registrar o `requant` em três etapas (passo 2 do plano) não basta sozinho para fechar 50 MHz, porque o argmax da fc3 também está no mesmo ciclo de 20 ns e precisa ser registrado ou virar árvore.

## Verificação da instrumentação

- `bash -n quartus/compilar.sh`, `quartus/lint.sh` e `quartus/comum.sh`: sem erro.
- `make lint-quartus` no RTL do passo 1: código 0, 0 erros, 25 avisos, 59 s no Quartus.
- Ensaio do RTL do passo 1: código 5, com as linhas de folga negativa e de `act_buf` fora do M10K no fim do log.
- `acelerador.caminhos.rpt`: 20 caminhos de setup e 20 de hold em cada um dos quatro modelos.
- Regra do `act_buf` em pelo menos 16 blocos M10K: `conferir_memoria` aplicada ao `acelerador.fit.rpt` do ensaio (`act_buf` com 0 blocos, reprova) e a cópias forjadas do mesmo relatório com 1 e 15 blocos no `act_buf` (reprovam), 16 e 17 blocos (passam) e 16 blocos com `img_mem` em 0 (reprova).
- conferência do hash dos 17 arquivos de `mem/`: 17 de 17 OK antes e depois do ensaio.

## Fechamento dos 50 MHz (passo 2)

A porta de temporização **fechou no ensaio 3**: `compilar.sh acelerador` com código 0, folga de setup e de hold positiva nos quatro modelos, sem latch, `act_buf` em 16 blocos M10K e `img_mem` em 80.

### Ensaios

| Ensaio | Mudança no RTL sintetizado | Setup Slow 85 / Slow 0 / Fast 85 / Fast 0 (ns) | Hold Slow 85 / Slow 0 / Fast 85 / Fast 0 (ns) | ALMs | Registradores | M10K | DSP | Código |
|---|---|---|---|---:|---:|---:|---:|---:|
| 1 | nenhuma (diagnóstico) | -14,627 / -14,404 / 0,153 / 1,960 | 0,258 / 0,275 / 0,076 / 0,069 | 15.802 | 22.805 | 150 | 96 | 5 |
| 2 | `requant` em três etapas, argmax da fc3 em árvore registrada, `act_buf` com `ramstyle` | -13,903 / -14,259 / 0,934 / 2,387 | 0,247 / 0,132 / 0,076 / 0,067 | 14.957 | 23.851 | 151 | 70 | 5 |
| 3 | bancos do `act_buf` em módulo próprio (`act_bank`), endereço por banco sem somador por pista, `ctrl_conv` sem divisor | 4,819 / 4,624 / 11,095 / 11,780 | 0,222 / 0,088 / 0,077 / 0,048 | 3.376 | 3.202 | 167 | 68 | 0 |

Logs e relatórios de caminhos, literais: [`ensaio-2.txt`](../quartus/relatorios/2026-12-19-ensaio-2.txt), [`ensaio-2-caminhos.rpt`](../quartus/relatorios/2026-12-19-ensaio-2-caminhos.rpt), [`ensaio-3.txt`](../quartus/relatorios/2026-12-19-ensaio-3.txt) e [`ensaio-3-caminhos.rpt`](../quartus/relatorios/2026-12-19-ensaio-3-caminhos.rpt).

Fim do log do ensaio 3:

```
Conferência da porta de temporização e de memória:
  Latch: sem aviso (10240) em /home/eliasmendes/dev/TCC/quartus/acelerador/output_files/acelerador.map.rpt.
  Memória: act_buf em 16 blocos M10K (1 linhas na tabela do Fitter).
  Memória: img_mem em 80 blocos M10K (1 linhas na tabela do Fitter).

Código de saída de compilar.sh: 0
```

### O que cada ensaio mostrou

**Ensaio 2.** O argmax deixou de ser o pior caminho e os DSPs caíram de 96 para 70, mas o `act_buf` continuou em registradores, sem nenhum aviso do Quartus. O pior caminho (-13,903 ns, 33,179 ns de atraso, 31 níveis de lógica) saía de `ctrl_conv|ter_r[5]`, passava por dois divisores em série, o de `ter_r % 25` (`lpm_divide:Mod0`, 8,728 ns) e o seguinte (`lpm_divide:Div1`, 9,568 ns), 18,30 ns dos 33,179 ns, depois pelo cálculo do endereço das 16 pistas e pelo multiplexador de 161 posições do banco em lógica.

**Por que o banco não ficava em M10K.** Sintetizado sozinho (`quartus_map`, [resumos](../quartus/relatorios/2026-12-19-sintese-isolada-act_buf.txt)), o `act_buf` do ensaio 2 ficou com 20.763 registradores e 320 bits de memória em bloco (só o banco de logits). Com cada banco em um módulo próprio, `act_bank`, o mesmo teste dá 20.928 bits de memória em bloco e 27 registradores. Com a memória declarada direto dentro do `generate`, o Quartus 25.1 Lite não a reconheceu, nem com o atributo `ramstyle`.

**Ensaio 3.** Três mudanças, nenhuma com latência nova:

- `rtl/act_buf.sv`: bancos em `act_bank`. O endereço de cada banco passou a ser `base / 16`, mais 1 quando o banco vem antes de `base % 16`, no lugar de um somador por pista seguido de um multiplexador de 16 posições. O modo de leitura durante escrita inferido nos bancos é `OLD_DATA`, o mesmo comportamento da simulação.
- `rtl/ctrl_conv.sv`: o canal de entrada, `ky` e `kx` do termo passaram a ser contadores, assim como o primeiro endereço do canal de saída. Saíram os divisores e a multiplicação do endereço do peso.
- O restante do ensaio 2 (requantização e argmax) ficou como estava.

No ensaio 3 o pior caminho de setup, em todos os modelos, vai da saída de um banco M10K do `act_buf` ao acumulador de uma MAC (rotação das pistas, multiplicação e soma). Fmax nos modelos lentos: 65,87 MHz a 85 °C e 65,04 MHz a 0 °C. O pior caminho de hold é de 0,048 ns (`bias_d[7][0]` até `requant|soma_r[0]`, modelo rápido a 0 °C).

## Ciclos por imagem a 50 MHz: 36.427

A contagem é de **36.427 ciclos**, medida no Icarus nas 100 imagens (mínimo = máximo), 2 ciclos a mais que antes da requantização em três etapas, os dois no mesmo lugar:

| Parcela | Ciclos | Acréscimo |
|---|---:|---:|
| leitura das cinco camadas (32.400 + 3.200 + 720 + 84) | 36.404 | 0 |
| fim da conv2: latência depois do último pedido (era 3) | 5 | 2 |
| fim da conv2: escoamento do pool2 | 5 | 0 |
| transição entre o pool2 e a fc1 | 1 | 0 |
| fim da fc3: 2 de latência e 10 gravações de *logit* | 12 | 0 |
| **total** | **36.427** | **2** |

A requantização passou de 1 para 3 etapas registradas, 2 ciclos a mais. Só o fim da conv2 espera por ela em série, porque a fc1 só parte com o pool2 completo. Na conv1, na fc1 e na fc2 os 2 ciclos ficam escondidos atrás da leitura da camada seguinte, que já está em andamento. A fc3 não passa pela requantização, e a árvore de argmax roda em paralelo às 10 gravações dos *logits*. As mudanças do ensaio 3 não alteram latência.

## Compilação de referência a 50 MHz (19/12/2026)

**A porta de temporização fechou.** `compilar.sh acelerador` terminou com código 0, as folgas de setup e de hold são positivas nos quatro modelos, não há aviso de latch, o `act_buf` está em 16 blocos M10K e a `img_mem` em 80. O fim do log:

```
Conferência da porta de temporização e de memória:
  Latch: sem aviso (10240) em /home/eliasmendes/dev/TCC/quartus/acelerador/output_files/acelerador.map.rpt.
  Memória: act_buf em 16 blocos M10K (1 linhas na tabela do Fitter).
  Memória: img_mem em 80 blocos M10K (1 linhas na tabela do Fitter).

Código de saída de compilar.sh: 0
```

Executei o bloco de comandos de [`../quartus/acelerador/README.md`](../quartus/acelerador/README.md) a partir das 15:51:09, com o Quartus Prime 25.1std.0 Build 1129 Lite, na pasta `~/.cache/tcc_quartus_build/ensaio.npvTt1FV`. Arquivos, cópias idênticas dos originais: log [`2026-12-19-quartus-acelerador-5.txt`](../quartus/relatorios/2026-12-19-quartus-acelerador-5.txt) (o mesmo de `entrada/`), [`-5-sta.rpt`](../quartus/relatorios/2026-12-19-quartus-acelerador-5-sta.rpt) e [`-5-caminhos.rpt`](../quartus/relatorios/2026-12-19-quartus-acelerador-5-caminhos.rpt). Nas tabelas abaixo, "linha" é a linha do log `-5.txt`.

### Folgas e Fmax

Relógio `clk` de 20,000 ns (50 MHz). Diferença = referência menos ensaio 3.

| Modelo | Folga | Ensaio 3 (ns) | Referência (ns) | Diferença | Linha |
|---|---|---:|---:|---:|---:|
| Slow 1100mV 85C | setup | 4,819 | 4,819 | 0,000 | 664 |
| Slow 1100mV 85C | hold | 0,222 | 0,222 | 0,000 | 668 |
| Slow 1100mV 0C | setup | 4,624 | 4,624 | 0,000 | 694 |
| Slow 1100mV 0C | hold | 0,088 | 0,088 | 0,000 | 698 |
| Fast 1100mV 85C | setup | 11,095 | 11,095 | 0,000 | 724 |
| Fast 1100mV 85C | hold | 0,077 | 0,077 | 0,000 | 728 |
| Fast 1100mV 0C | setup | 11,780 | 11,780 | 0,000 | 752 |
| Fast 1100mV 0C | hold | 0,048 | 0,048 | 0,000 | 756 |

| Fmax de `clk` | Ensaio 3 (MHz) | Referência (MHz) | Diferença | Fonte |
|---|---:|---:|---:|---|
| Slow 1100mV 85C | 65,87 | 65,87 | 0,00 | log, linha 892; `-5-sta.rpt`, linha 148 |
| Slow 1100mV 0C | 65,04 | 65,04 | 0,00 | `-5-sta.rpt`, linha 221 (o log não traz este valor) |

As folgas de *recovery*, *removal* e largura mínima de pulso também são positivas nos quatro modelos (linhas 672 a 768).

### Recursos e memória

| Item | Ensaio 3 | Referência | Diferença | Linha |
|---|---:|---:|---:|---:|
| ALMs (de 41.910) | 3.376 | 3.376 | 0 | 887 |
| Registradores | 3.202 | 3.202 | 0 | 888 |
| Blocos M10K (de 553) | 167 | 167 | 0 | 889 |
| Blocos DSP (de 112) | 68 | 68 | 0 | 886 |
| Bits de memória (de 5.662.720) | 1.188.461 | 1.188.461 | 0 | 890 |
| Pinos (de 499) | 67 | 67 | 0 | 891 |
| Aviso de latch (10240) | não | não | | 896 |
| `act_buf` em blocos M10K | 16 | 16 | 0 | 897 |
| `img_mem` em blocos M10K | 80 | 80 | 0 | 898 |
| Código de saída | 0 | 0 | | 900 |

As quatro etapas do fluxo terminaram com 0 erros e 50 avisos no total (linha 785), os mesmos 43, 5, 1 e 1 do ensaio 3.

### Tempo de compilação

| Etapa | Ensaio 3 | Referência | Diferença | Linha |
|---|---:|---:|---:|---:|
| Análise e síntese | 1 min 26 s | 1 min 36 s | +10 s | 572 |
| Fitter | 1 min 42 s | 1 min 15 s | -27 s | 635 |
| Assembler | 8 s | 7 s | -1 s | 647 |
| Análise de temporização do fluxo | 14 s | 12 s | -2 s | 783 |
| Quartus Prime Shell (fluxo completo) | 3 min 35 s | 3 min 15 s | -20 s | 790 |
| `quartus_sta -t caminhos.tcl` | 18 s | 15 s | -3 s | 881 |

No relógio, da linha 1 à linha 880 de cada log, a referência foi das 15:51:09 às 15:54:40, 3 min 31 s; o ensaio 3, das 11:17:34 às 11:21:28, 3 min 54 s. A causa da diferença de tempo é não determinada: a carga da máquina não foi registrada em nenhuma das duas execuções.

### Por que os números se repetem

O RTL compilado na referência é o de `rtl/` antes da PLL. Comparado com a cópia que o ensaio 3 preservou em `~/.cache/tcc_quartus_build/ensaio.ocobu0sJ`, difere só em comentários de cabeçalho de `act_buf.sv` e `conv_datapath.sv`; `acelerador.qsf`, `acelerador.sdc`, `caminhos.tcl` e `test_images.mem` são idênticos. Tirando horários, durações (inclusive o tempo de análise de temporização no Fitter, linha 625) e o nome da pasta, os dois logs diferem em três números de linha de `act_buf.sv` (linhas 42, 43 e 79; o cabeçalho ganhou uma linha) e no pico de memória virtual das etapas (linhas 570, 633, 645, 781, 788 e 879); o log do ensaio 3 tem ainda uma linha 901, com o horário final, que o da referência não tem. Tirando os horários, os dois relatórios de caminhos são iguais. O pior caminho de setup continua, portanto, o descrito no ensaio 3: da saída de um banco M10K do `act_buf` ao acumulador de uma MAC.

## 100 MHz com PLL (passo 3)

Os números desta seção são de **ensaio**; os da compilação de referência estão na [seção seguinte](#compilação-de-referência-a-100-mhz-19122026). O relógio do núcleo passou a ser gerado por uma PLL (`altera_pll`, `quartus/gerar_pll.sh`, invólucro `rtl/clk_core.sv`), o reinício passou a incluir a trava da PLL com liberação sincronizada, o `.sdc` usa `derive_pll_clocks` e `derive_clock_uncertainty`, e a pipeline ficou mais funda.

### O que impedia os 100 MHz

Diagnóstico antes das mudanças, só com `quartus_sta` sobre o netlist da compilação de referência a 50 MHz, com o período trocado para 10 ns: 2.074 destinos com folga de setup negativa, o pior com -5,181 ns. Os valores são do modelo lento a 85 °C; a 0 °C são 2.018 destinos, o pior com -5,376 ns, sem os dois grupos que terminam no viés. O script é o [`2026-12-19-diag-100mhz.tcl`](../quartus/relatorios/2026-12-19-diag-100mhz.tcl), com a [saída literal](../quartus/relatorios/2026-12-19-diag-100mhz.txt) e a [folga, a origem e o destino de cada caminho](../quartus/relatorios/2026-12-19-diag-100mhz-caminhos.rpt). Os grupos de caminhos e a mudança que ataca cada um:

| Pior folga (ns) | Destinos | De -> para | Mudança |
|---:|---:|---|---|
| -5,181 | 591 | banco M10K do `act_buf` -> acumulador da MAC | operandos das MACs registrados |
| -4,440 | 137 | índice do escoamento -> escrita no `act_buf` | endereço de escrita num contador sequencial |
| -2,976 | 805 | `ctrl_dense\|layer_r` -> ROM de pesos (por um multiplicador) | endereço dos pesos densos num contador |
| -2,148 | 349 | `requant\|m0_r` -> `requant\|prod_r` | produto em duas metades do M0 (requantização em 4 etapas) |
| -2,040 | 82 | `ctrl_conv\|ky_r` -> endereço de leitura do `act_buf` | estágio de endereço no `act_buf` |
| -1,381 | 53 | `d_s2_layer` -> `requant\|soma_r` | seleção densa registrada (`rq_sel_r`, `rq_fc2_r`) |
| -1,236 | 4 | `ctrl_dense\|estado` -> escrita no `act_buf` | estágio de endereço no `act_buf` |
| -1,236 | 16 | `img_mem` -> dado de escrita do `act_buf` | escrita da imagem registrada |
| -0,943 | 7 | `d_s2_layer` -> multiplicador do `requant` | seleção densa registrada |
| -0,877 | 26 | `requant\|y` -> `prow` | comparações do pooling em paralelo |
| -0,382 | 2 | ROM de viés -> `bias_d` | viés registrado antes de `bias_d` |
| -0,307 | 2 | `bias_r` -> `requant\|soma_r` | nenhuma específica; sumiu no posicionamento e roteamento |

### Ensaios

Usei 3 dos 5 ensaios disponíveis; o primeiro já fechou a porta.

| Ensaio | Mudança | Frequência | Setup Slow 85 / Slow 0 / Fast 85 / Fast 0 (ns) | Hold Slow 85 / Slow 0 / Fast 85 / Fast 0 (ns) | ALMs | Registradores | M10K | DSP | Código |
|---|---|---:|---|---|---:|---:|---:|---:|---:|
| 1 | PLL a 100 MHz e a pipeline da tabela acima | 100 MHz | 1,285 / 1,507 / 4,849 / 5,414 | 0,166 / 0,041 / 0,116 / 0,034 | 3.134 | 3.891 | 168 | 81 | 0 |
| 2 | reconhecimento automático de registradores de deslocamento desligado no `.qsf` | 100 MHz | 1,116 / 1,341 / 4,787 / 5,291 | 0,257 / 0,141 / 0,167 / 0,082 | 3.088 | 4.014 | 165 | 81 | 0 |
| 3 | correção do viés das camadas densas (RTL final) | 100 MHz | 1,255 / 1,420 / 4,777 / 5,205 | 0,248 / 0,119 / 0,162 / 0,100 | 3.085 | 4.029 | 165 | 81 | 0 |

Logs e relatórios de caminhos, literais: [`pll-ensaio-1.txt`](../quartus/relatorios/2026-12-19-pll-ensaio-1.txt), [`-1-caminhos.rpt`](../quartus/relatorios/2026-12-19-pll-ensaio-1-caminhos.rpt), [`pll-ensaio-2.txt`](../quartus/relatorios/2026-12-19-pll-ensaio-2.txt), [`-2-caminhos.rpt`](../quartus/relatorios/2026-12-19-pll-ensaio-2-caminhos.rpt), [`pll-ensaio-3.txt`](../quartus/relatorios/2026-12-19-pll-ensaio-3.txt) e [`-3-caminhos.rpt`](../quartus/relatorios/2026-12-19-pll-ensaio-3-caminhos.rpt).

**Ensaio 1.** Fechou a porta, mas o Quartus tinha trocado três cadeias de registradores de contexto da pipeline por `altshift_taps` em três blocos M10K, emulando o reinício: um circuito diferente do que o Icarus simula.

**Ensaio 2.** Com a troca desligada, o contexto fica nos registradores do RTL (165 blocos M10K) e a porta continua fechada.

**Correção antes do ensaio 3.** Os ensaios 1 e 2 compilaram um RTL com um erro funcional, que o lote de simulação mostrou em paralelo (`fc1`, `fc2` e *logits* divergindo, `conv1` e `conv2` corretas): o viés da pista 0 do grupo denso seguinte sobrescrevia `bias_d[0]` na borda anterior à amostragem pela requantização do grupo atual. A gravação de `bias_d` passou para o estágio dos operandos, um ciclo depois. Os dois ensaios valem só como medida de temporização e de recursos.

### Ensaio 3: resultado

Fim do log:

```
Conferência da porta de temporização e de memória:
  Latch: sem aviso (10240) em /home/eliasmendes/dev/TCC/quartus/acelerador/output_files/acelerador.map.rpt.
  Memória: act_buf em 16 blocos M10K (1 linhas na tabela do Fitter).
  Memória: img_mem em 80 blocos M10K (1 linhas na tabela do Fitter).

Código de saída de compilar.sh: 0
```

| Relógio do núcleo, 100 MHz (período de 10,000 ns) | Setup (ns) | Hold (ns) | Recovery (ns) | Removal (ns) |
|---|---:|---:|---:|---:|
| Slow 1100mV 85C | 1,255 | 0,248 | 4,580 | 0,568 |
| Slow 1100mV 0C | 1,420 | 0,119 | 4,820 | 0,522 |
| Fast 1100mV 85C | 4,777 | 0,162 | 6,216 | 0,302 |
| Fast 1100mV 0C | 5,205 | 0,100 | 6,688 | 0,271 |

Fmax do relógio do núcleo nos modelos lentos: 114,35 MHz a 85 °C e 116,55 MHz a 0 °C. O pior caminho de setup no modelo lento a 85 °C vai de `requant|m0_r` a `requant|parc_lo_r`, a multiplicação por metade do M0 no DSP. Não há porta nem caminho sem restrição (`Unconstrained Paths Summary` zerado).

**Incertezas.** `derive_clock_uncertainty` aplica 0,080 ns no setup e 0 no hold para o relógio do núcleo, no lugar das margens manuais de 0,200 ns e 0,100 ns usadas quando o núcleo rodava direto no `CLOCK_50`. Com o mesmo sinal de relógio lançando e capturando na mesma borda, o jitter se cancela no hold; o menor hold deste ensaio é de 0,100 ns.

**Recursos.** Em relação à compilação de referência a 50 MHz: ALMs de 3.376 para 3.085, registradores de 3.202 para 4.029, blocos M10K de 167 para 165, blocos DSP de 68 para 81 (a requantização multiplica por duas metades do M0, 4 DSP por pista) e 1 das 15 PLLs.

### Ciclos por imagem: 36.432

A pipeline mais funda muda a latência. Contagem medida no Icarus nas 100 imagens (mínimo = máximo), 5 ciclos a mais que os 36.427 da versão de 50 MHz:

| Parcela | Ciclos | Acréscimo |
|---|---:|---:|
| leitura das cinco camadas (32.400 + 3.200 + 720 + 84) | 36.404 | 0 |
| fim da conv2: latência depois do último pedido (era 5): estágio de endereço do `act_buf`, operandos registrados e quarta etapa da requantização | 8 | 3 |
| fim da conv2: escoamento do pool2 | 5 | 0 |
| transição entre o pool2 e a fc1 | 1 | 0 |
| fim da fc3: latência (era 2: estágio de endereço e operandos registrados) e 10 gravações de *logit* | 14 | 2 |
| **total** | **36.432** | **5** |

Na conv1, na fc1 e na fc2, a latência a mais fica escondida atrás da leitura da camada seguinte, que já está em andamento.

### T_HW (estimativa por simulação, com o relógio de ensaio)

T_HW = ciclos ÷ frequência do núcleo com a porta de temporização fechada:

- 100 MHz (ensaio): 36.432 ÷ 100 MHz = **364,32 µs**;
- 50 MHz (compilação de referência, RTL anterior): 36.427 ÷ 50 MHz = 728,54 µs.

Os ciclos vêm da simulação e a frequência, da análise estática de temporização. Não é uma medição na placa, e não inclui a cópia de 784 ciclos da imagem para o `act_buf`.

## Compilação de referência a 100 MHz (19/12/2026)

**A porta de temporização fechou a 100 MHz.** `compilar.sh acelerador` terminou com código 0. O fim do log:

```
Conferência da porta de temporização e de memória:
  Latch: sem aviso (10240) em /home/eliasmendes/dev/TCC/quartus/acelerador/output_files/acelerador.map.rpt.
  Memória: act_buf em 16 blocos M10K (1 linhas na tabela do Fitter).
  Memória: img_mem em 80 blocos M10K (1 linhas na tabela do Fitter).

Código de saída de compilar.sh: 0
```

Executei o bloco de comandos de [`../quartus/acelerador/README.md`](../quartus/acelerador/README.md) a partir das 19:54:22, com o Quartus Prime 25.1std.0 Build 1129 Lite, na pasta `~/.cache/tcc_quartus_build/ensaio.IfG1DlKE`; o `quartus_sta -t caminhos.tcl` terminou às 19:57:33. Arquivos, cópias idênticas dos originais: log [`2026-12-19-quartus-acelerador-6.txt`](../quartus/relatorios/2026-12-19-quartus-acelerador-6.txt), [`-6-sta.rpt`](../quartus/relatorios/2026-12-19-quartus-acelerador-6-sta.rpt) e [`-6-caminhos.rpt`](../quartus/relatorios/2026-12-19-quartus-acelerador-6-caminhos.rpt) e o relatório de posicionamento do Fitter [`-6-fit.rpt`](../quartus/relatorios/2026-12-19-quartus-acelerador-6-fit.rpt) (cópia byte a byte de `acelerador.fit.rpt`, `sha256` `b4c18e8d8041c6d5514b963d27fb4e1116a37089916698f18c8ab4dd692994c2`, igual na origem e no destino). Nas tabelas abaixo, "linha" é a linha do log `-6.txt`.

### Porta de temporização, item a item

| Item | Resultado | Onde está |
|---|---|---|
| Compilação completa com código 0 | código 0; 0 erros e 52 avisos | log, linhas 993 e 854 |
| Folga de setup maior ou igual a zero nos quatro modelos | atendido; mínima de 1,255 ns | tabela abaixo |
| Folga de hold maior ou igual a zero nos quatro modelos | atendido; mínima de 0,100 ns | tabela abaixo |
| Sem latch inferido | sem aviso (10240) | log, linha 989 |
| `act_buf` em M10K | 16 blocos, um por banco | log, linha 990 |
| `img_mem` em M10K | 80 blocos | log, linha 991 |

As folgas de *recovery* e de *removal* também são positivas nos quatro modelos, assim como a de largura mínima de pulso (a menor é 1,666 ns, no relógio interno da PLL). O `Unconstrained Paths Summary` do `-6-sta.rpt` está zerado.

### Folgas e Fmax

Relógio do núcleo de 10,000 ns (100 MHz), saída da PLL. Diferença = referência menos ensaio 3.

| Modelo | Folga | Ensaio 3 (ns) | Referência (ns) | Diferença | Linha |
|---|---|---:|---:|---:|---:|
| Slow 1100mV 85C | setup | 1,255 | 1,255 | 0,000 | 713 |
| Slow 1100mV 85C | hold | 0,248 | 0,248 | 0,000 | 717 |
| Slow 1100mV 0C | setup | 1,420 | 1,420 | 0,000 | 749 |
| Slow 1100mV 0C | hold | 0,119 | 0,119 | 0,000 | 753 |
| Fast 1100mV 85C | setup | 4,777 | 4,777 | 0,000 | 785 |
| Fast 1100mV 85C | hold | 0,162 | 0,162 | 0,000 | 789 |
| Fast 1100mV 0C | setup | 5,205 | 5,205 | 0,000 | 819 |
| Fast 1100mV 0C | hold | 0,100 | 0,100 | 0,000 | 823 |

| Modelo | *Recovery* (ns) | *Removal* (ns) | Linhas |
|---|---:|---:|---|
| Slow 1100mV 85C | 4,580 | 0,568 | 721 e 725 |
| Slow 1100mV 0C | 4,820 | 0,522 | 757 e 761 |
| Fast 1100mV 85C | 6,216 | 0,302 | 793 e 797 |
| Fast 1100mV 0C | 6,688 | 0,271 | 827 e 831 |

| Fmax do relógio do núcleo | Ensaio 3 (MHz) | Referência (MHz) | Diferença | Fonte |
|---|---:|---:|---:|---|
| Slow 1100mV 85C | 114,35 | 114,35 | 0,00 | log, linha 985; `-6-sta.rpt`, linha 150 |
| Slow 1100mV 0C | 116,55 | 116,55 | 0,00 | `-6-sta.rpt`, linha 225 (o log não traz este valor) |

O painel de Fmax existe só para os modelos lentos. O pior caminho de setup nos modelos lentos vai de `requant|m0_r` a `requant|parc_lo_r` (a multiplicação por metade do M0 no DSP); nos modelos rápidos, da saída de um banco M10K do `act_buf` ao operando registrado de uma MAC (`mac_a`).

### Recursos e memória

| Item | Ensaio 3 | Referência | Diferença | Linha |
|---|---:|---:|---:|---:|
| Blocos DSP (de 112) | 81 | 81 | 0 | 979 |
| ALMs (de 41.910) | 3.085 | 3.085 | 0 | 980 |
| Registradores | 4.029 | 4.029 | 0 | 981 |
| Blocos M10K (de 553) | 165 | 165 | 0 | 982 |
| Bits de memória (de 5.662.720) | 1.188.272 | 1.188.272 | 0 | 983 |
| Pinos (de 499) | 67 | 67 | 0 | 984 |
| Aviso de latch (10240) | não | não | | 989 |
| `act_buf` em blocos M10K | 16 | 16 | 0 | 990 |
| `img_mem` em blocos M10K | 80 | 80 | 0 | 991 |
| Código de saída | 0 | 0 | | 993 |

Os 4.029 registradores vêm do relatório de posicionamento versionado, `quartus/relatorios/2026-12-19-quartus-acelerador-6-fit.rpt`: linha 3211, `Dedicated logic registers ; 4,029`; linha 3213, `Primary logic registers ; 3,731 / 83,820`; linha 3214, `Secondary logic registers ; 298 / 83,820`. Conta: 3.731 + 298 = 4.029, de 83.820 + 83.820 = 167.640 registradores do dispositivo.

A compilação usa ainda 1 PLL (`Implemented 1 PLLs`, linha 599 do log). Os avisos das quatro etapas do fluxo são 45, 5, 1 e 1 (linhas 601, 673, 685 e 849), 52 no total, como no ensaio 3.

### Tempo de compilação

| Etapa | Ensaio 3 | Referência | Diferença | Linha |
|---|---:|---:|---:|---:|
| Análise e síntese | 1 min 27 s | 1 min 09 s | -18 s | 604 |
| Fitter | 1 min 59 s | 1 min 25 s | -34 s | 676 |
| Assembler | 8 s | 7 s | -1 s | 688 |
| Análise de temporização do fluxo | 14 s | 11 s | -3 s | 852 |
| Quartus Prime Shell (fluxo completo) | 3 min 54 s | 2 min 56 s | -58 s | 859 |
| `quartus_sta -t caminhos.tcl` | 19 s | 14 s | -5 s | 974 |

A causa da diferença de tempo é não determinada: a carga da máquina não foi registrada em nenhuma das duas execuções.

### Comparação com o ensaio 3

Folgas, Fmax e recursos são iguais aos do ensaio 3; não há diferença de resultado. O que muda entre os dois:

- **RTL.** Comparado com a cópia que o ensaio 3 preservou (`~/.cache/tcc_quartus_build/ensaio.8kRcyDbj`), o RTL da referência difere só em comentários de `ctrl_conv.sv` e `top_de10.sv`. `acelerador.qsf`, `acelerador.sdc`, `caminhos.tcl`, os arquivos da PLL e `test_images.mem` são idênticos.
- **Log.** Além de datas, durações e do nome da pasta, mudam um número de linha de `ctrl_conv.sv` (linha 49: 86 para 85, efeito do cabeçalho) e o pico de memória virtual das etapas (linhas 674, 686 e 850).
- **Relatório de caminhos.** Os valores de folga dos 160 caminhos são os mesmos. No hold do modelo rápido a 0 °C, as posições 17 e 18, empatadas em 0,159 ns, aparecem invertidas: no ensaio 3 a origem é `bias_d[0][13]` na 17 e `bias_d[0][29]` na 18, e na referência é o contrário, tanto no resumo quanto no detalhe dos caminhos. As duas continuam com 0,159 ns.

**O RTL de hoje é o compilado.** Os arquivos de `rtl/` (inclusive `rtl/init/`) e da PLL são idênticos aos da pasta desta execução, e `git diff --stat dd9f774 HEAD -- rtl tb quartus`, sem contar o log, os relatórios `-6` e o `quartus/acelerador/README.md`, que são deste registro, não lista nada: a compilação rodou às 19:54, depois do commit `dd9f774` (19:13), e nenhum arquivo dessas pastas mudou desde então. A cópia compilada do `.qsf` difere do versionado só pela linha `LAST_QUARTUS_VERSION`, acrescentada pelo próprio Quartus.

### T_HW (estimativa por simulação, com a porta fechada na referência)

T_HW = 36.432 ciclos ÷ 100 MHz = **364,32 µs** por imagem.

A frequência agora é a da compilação de referência, com a porta fechada. Os 36.432 ciclos continuam vindo da simulação do topo nas 100 imagens (`sim/logs/top_de10_ok.log`), e o valor segue sendo **estimativa por simulação, não medida na placa**. Não inclui a cópia de 784 ciclos da imagem para o `act_buf`.
