# Acelerador de Redes Neurais Quantizadas em FPGA (TCC)

Elias Camilo Mendes · CI Digital / UEMA · Orientador: Prof. Dr. Paulo Fernandes da Silva Júnior

Metas do Plano de Trabalho com resultados neste repositório:
- **M4.1**, **M4.2** e **M4.3** (modelo da rede neural);
- **M2.1** (especificação numérica);
- **M2.2** (unidade MAC INT8 e testbench);
- **M2.3**, passos 1 a 3 (memória de parâmetros, buffers de ativação e controlador das convoluções, verificados em simulação; síntese não executada);
- **M2.4**, passos 1 a 4 (conv1, conv2, fc1, fc2 e fc3 no caminho de dados, com pool1, pool2, fc1, fc2, os 1.000 *logits* e as 100 classes bit a bit nas 100 imagens, verificado em simulação);
- prévia da **M2.5** (síntese da MAC);
- referência em software em C para a TSW.

## Estado

| Item | Situação | Como reproduzir |
|---|---|---|
| Treino FP32 + PTQ INT8 + exportação `.mem` | INT8 verificado: 99,05% nas 10.000 imagens (9.905 acertos), reproduzido; o treino FP32 de 06/11 (99,06%) é registro não reproduzido, porque o script e os pesos FP32 originais se perderam. Os dados em `mem/` são a fonte da verdade numérica. | `make -C sw acuracia` ([log](sw/logs/acuracia_int8_10000.log)) |
| Simulação da MAC (Icarus) | verificado: TEST PASSED, 0 erros | `make sim` |
| Simulação com falha injetada | verificado: TEST FAILED, código de saída 1 | `make sim-bug` |
| Contagem de ciclos (16 MACs, 50 MHz) | verificado: 28.154 ciclos no mapeamento base | `python3 scripts/contagem_ciclos.py --verificar docs/especificacao_numeros.md` ([log no Linux](docs/logs/contagem_ciclos_linux.log)) |
| Síntese de 1 MAC (Quartus 25.1 Lite) | verificado em 04/12: 1/112 DSP, 34 ALMs, 32 registradores, Fmax 227,53 MHz, folga 15,605 ns (só o laço do acumulador); registro de 06/11 (histórico, a reproduzir): 1/112 DSP, 34 ALMs, 32 registradores, Fmax 267,45 MHz, folga 16,261 ns | `bash quartus/compilar.sh` ([saída de 04/12](quartus/relatorios/2026-12-04-quartus-teste-fumaca.txt)) |
| Síntese de 16 MACs (estimativa) | verificado em 05/12: 16/112 DSP, 676 ALMs, 787 registradores, Fmax 104,77 MHz, folga 10,455 ns; em 06/11 (histórico, a reproduzir): 16 DSP, 677 ALMs, 954 registradores, Fmax 98,26 MHz, folga 9,823 ns | `bash quartus/compilar.sh` ([saída de 05/12](quartus/relatorios/2026-12-05-quartus-16macs.txt)) |
| Referência em C no PC | verificado: APROVADO, 0 de 1.000 logits divergentes | `make -C sw validar-pc` ([log no Linux](sw/logs/sw_pc_linux.log)) |
| TSW no ARM Cortex-A9 da DE10-Standard | medido em 11/12: 4 execuções aprovadas na placa (0 de 1.000 logits divergentes, checksum 13454, código 0); T_SW = 4.366,47 µs (média das 120 repetições, desvio combinado 336,39 µs, mínimo 4.265,48 µs, máximo 7.056,64 µs) | `python3 scripts/combina_tsw.py` ([detalhes](docs/medicao_tsw.md), [resumo](sw/logs/tsw_arm_resumo.log)) |
| Memória de parâmetros em RTL (M2.3, passo 1) | verificado em simulação: 61.706 valores conferidos (61.470 pesos + 236 vieses), 0 erros; latência conferida nas 6.790 leituras e retenção nos três bancos; com falha injetada, 2.527 erros e código 1 | `make sim-param` e `make sim-param-bug` ([detalhes](docs/memoria_parametros.md)) |
| Buffers de ativação em RTL (M2.3, passo 2) | verificado em simulação: 78.400 valores das 100 imagens, 102.400 posições na visão 32 × 32 (24.000 de preenchimento) e os mapas de pool1, pool2, fc1 e fc2 pelas duas portas, 0 erros; latência conferida nas 86.773 leituras habilitadas, com igualdade entre as leituras habilitadas e as conferidas em cada porta; com falha injetada, 16.252 erros e código 1 | `make sim-act` e `make sim-act-bug` ([detalhes](docs/buffers_ativacao.md)) |
| Controlador das convoluções (M2.3, passo 3) | verificado em simulação: 12 saídas em 13 comparações por ciclo nos 32.400 ciclos (8.400 da conv1 + 24.000 da conv2), endereço do peso conferido também por referência independente, `done` em 0 durante a leitura, habilitações desabilitadas no pulso de fim e cobertura dos 2.550 endereços medida nas saídas observadas, 421.230 verificações, 0 erros; com falha injetada, 4.200 erros e código 1 | `make vetores-ctrl`, `make sim-ctrl` e `make sim-ctrl-bug` ([detalhes](docs/controlador_conv.md)) |
| Caminho de dados das convoluções (M2.4, passos 1 e 2) | verificado em simulação: pool1 das 100 imagens conferido bit a bit (117.600 valores, 0 erros; 8.414 ciclos na conv1 isolada); no recorte `CONV1_ONLY = 0` e `DENSE_EN = 0`, com a conv1 e a conv2 encadeadas, pool2 das 100 imagens conferido bit a bit (40.000 valores, 0 erros) em 40.400 verificações, 1.576 bytes gravados (pool1 + pool2), um pulso de `done` por imagem e `busy` sem lacuna do `start` ao `done`, alto inclusive no ciclo do `done` (dois pulsos de `start` espúrio por imagem ignorados, nos ciclos 100 e 32.410); 32.413 ciclos por imagem (8.400 + 24.000 de leitura + 8 de latência + 5 de escoamento), dos quais 24.013 da conv2 (24.000 + 8 + 5); requantização conferida em 1.585 casos (3.172 verificações, latência 4); com falha injetada no recorte encadeado (M0 da conv1 na conv2), 17.189 erros no pool2 (vvp 1), e no passo 1 36.744 erros (vvp 1); na requantização, 216 erros (vvp 1) | `make vetores-pool1`, `make vetores-pool2`, `make sim-conv1`, `make sim-conv2` e os `-bug`; `make sim-requant` e `make sim-requant-bug` ([detalhes](docs/caminho_dados.md)) |
| Caminho de dados completo até a fc2 (M2.4, passo 3, recorte `FC3_EN = 0`) | verificado em simulação: sequência conv1 → conv2 → fc1 → fc2 nas 100 imagens; fc1 com 12.000 valores e fc2 com 8.400 conferidos bit a bit (20.400 no total, 20.800 verificações, 0 erros), 1.780 bytes gravados por imagem (pool1 + pool2 + fc1 + fc2), um pulso de `done` e `busy` sem lacuna, com três pulsos de `start` espúrio ignorados por imagem (ciclo 100, ciclo 32.410 e durante a gravação da fc1); 36.346 ciclos por imagem (32.400 + 3.920 de leitura + 13 do fim da conv2 + 1 de transição entre o pool2 e a fc1 + 12 do fim da fc2, sem ciclo próprio do `done`, que sobe após a última escrita), das densas 3.932 (3.200 da fc1 + 732 da fc2, sendo 720 de leitura + 8 de latência + 4 bytes válidos do último grupo, com o ciclo do `done` excluído dos contadores por convenção); controle de `rd1_off` conferido à parte nas 392.000 leituras densas (offset sem X/Z e igual ao termo); o pool2 foi conferido como diagnóstico (40.000 valores, 0 divergências) nas duas execuções; com falha injetada no M0 das densas, 4.764 erros nas densas e pool2 correto (vvp 1) | `make vetores-fc1`, `make vetores-fc2`, `make sim-fc12` e `make sim-fc12-bug` ([detalhes](docs/caminho_dados.md)) |
| Rede completa: fc3, *logits* e classe prevista (M2.4, passo 4; temporização de 19/12) | verificado em simulação: sequência conv1 → conv2 → fc1 → fc2 → fc3 nas 100 imagens; 1.000 *logits* int32 conferidos bit a bit contra `mem/test_logits_int8.mem` e 100 classes contra `mem/test_pred_int8.mem` (1.100 valores, 1.500 verificações com as 4 por imagem, 0 erros); 1.780 bytes gravados nos mapas por imagem, um pulso de `done` e `busy` sem lacuna, com três pulsos de `start` espúrio ignorados por imagem; 36.432 ciclos por imagem (36.404 de leitura = 32.400 + 3.200 + 720 + 84, mais 13 do fim da conv2, 1 de transição entre o pool2 e a fc1 e 14 do fim da fc3: 4 de latência sem requantização e 10 gravações de *logit*); a requantização em quatro etapas registradas (soma em 33 bits, produto em duas metades do M0, recombinação com arredondamento e deslocamento/ReLU/saturação) e a árvore registrada de argmax na fc3 (10 → 5 → 3 → 2 → 1, em paralelo às gravações) mantêm o mesmo total de verificações; controle de `rd1_off` conferido à parte nas 400.400 leituras densas (offset sem X/Z e igual ao termo, 0 erros de controle); com falha injetada no viés da fc3 (extensão de zero), 454 erros (400 de *logit* e 54 de classe) e `vvp` 1 | `make sim-rede` e `make sim-rede-bug` ([detalhes](docs/caminho_dados.md)) |
| Acelerador completo no Quartus (M2.5, 19/12) | verificado na compilação de referência de 19/12: núcleo a 100 MHz por PLL, código 0, folga de setup ≥ 0 nos quatro modelos (mínima de 1,255 ns) e de hold (mínima de 0,100 ns), Fmax de 114,35 MHz no modelo lento a 85 °C; 81/112 DSP, 3.085 ALMs, 4.029 registradores, 165 blocos M10K, sem latch. Versão a 50 MHz, sem PLL: Fmax de 65,87 MHz, código 0. T_HW estimado por simulação: 36.432 ciclos ÷ 100 MHz = 364,32 µs por imagem (não é medida na placa) | `bash quartus/compilar.sh acelerador` ([relatório](docs/temporizacao.md), [log](quartus/relatorios/)) |

Detalhes nos documentos:
- [docs/especificacao_numeros.md](docs/especificacao_numeros.md): MACs, memória, ciclos e banda por camada;
- [docs/memoria_parametros.md](docs/memoria_parametros.md): organização da memória de parâmetros, comandos e logs (M2.3, passo 1);
- [docs/buffers_ativacao.md](docs/buffers_ativacao.md): organização das ativações e ordem das saídas adotada (M2.3, passo 2);
- [docs/controlador_conv.md](docs/controlador_conv.md): interface, ciclos e verificação do controlador (M2.3, passo 3);
- [docs/caminho_dados.md](docs/caminho_dados.md): requantização, caminho de dados das convoluções e das camadas densas (conv1, conv2, fc1, fc2 e fc3), *logits*, argmax, ciclos e verificação do pool1, do pool2, da fc1, da fc2, dos *logits* e das classes (M2.4, passos 1 a 4);
- [docs/sintese_mac.md](docs/sintese_mac.md): recursos e Fmax copiados dos relatórios do Quartus;
- [docs/placa_de10_standard.md](docs/placa_de10_standard.md): o que o manual da placa registra sobre MSEL, gravação, relógios, pinos de teste, pontes HPS-FPGA e console serial.

## Resultados

### Modelo (LeNet-5 · MNIST · teste completo com 10.000 imagens)

| Métrica | Valor |
|---|---|
| Acurácia INT8 (inferência só com inteiros) | **99,05%** (9.905 de 10.000), reproduzida ([log](sw/logs/acuracia_int8_10000.log)) |
| ΔA = A_FP32 − A_INT8 | **≤ 0,95 p.p.** por limite (A_FP32 ≤ 100% e A_INT8 = 99,05%), abaixo do critério de ≤ 1 p.p. |
| ΔA nas dez repetições do treino em FP32 | −0,02 a +0,01 p.p. ([model/treino_fp32/README.md](model/treino_fp32/README.md)) |
| Memória de parâmetros | 241,0 KiB → 61,0 KiB (3,95× menor) |
| Parâmetros | 61.706 |

O ΔA da rede do circuito não pode ser subtraído diretamente porque os pesos FP32 originais se perderam: o critério f é atendido pelo limite de 100% de acurácia em FP32 contra os 99,05% reproduzidos em INT8, e as dez repetições do treino FP32 (sementes 0 a 9) dão ΔA entre −0,02 e +0,01 p.p., todas relatadas em [model/treino_fp32/README.md](model/treino_fp32/README.md).

Registro de 06/11/2026 (não reproduzido; o script `model/train_quant_lenet5.py` e os pesos FP32 `lenet5_fp32.pt` se perderam): FP32 99,06%, INT8 99,05%, ΔA = +0,01 p.p., predições iguais entre FP32 e INT8 em 99,97%, treino de 86 s e evolução por época 97,47 → 98,48 → 98,44 → 98,83 → 99,06%, guardada em `model/out/results.json`.

### Unidade MAC INT8 (Icarus Verilog 12)

| Fase do testbench | Verificações | Erros (RTL correto) | Erros (RTL com falha injetada) |
|---|---:|---:|---:|
| 1. Reset | 2 | 0 | 0 |
| 2. Casos de canto | 19 | 0 | 15 |
| 3. Aleatório (20.000 ciclos) | 20.000 | 0 | 19.271 |
| 4. Estouro do acumulador | 420.000 | 0 | 419.999 |
| 5. Dados reais da fc3 (vs. Python) | 850 | 0 | 832 |
| **Resultado** | | **TEST PASSED** | **TEST FAILED** (código de saída 1) |

Na fase 5, os 10 acumuladores da camada fc3 calculados pela MAC para a imagem de teste nº 0 (um "7") são **iguais bit a bit** aos calculados pelo modelo INT8 em Python. Logs: [sim/logs/sim_ok.log](sim/logs/sim_ok.log) e [sim/logs/sim_bug.log](sim/logs/sim_bug.log).

**Falha injetada** (`-DINJECT_BUG`): o operando `b` é estendido com zero em vez de sinal, o clássico erro de sinal em RTL. Logo no primeiro produto da fase 2 (ciclo 2 do log), −128 × −128 dá −16.384 em vez de +16.384, e o erro se propaga pelo acumulador. Na fase 5 o maior acumulador passaria a ser o do neurônio 6 em vez do 7, ou seja, a rede classificaria errado.

### Desempenho estimado e síntese

- **Ciclos por inferência** com 16 MACs a 50 MHz, sem esperas de memória:
  - mapeamento base (grupos que não atravessam canal, 1 peso por ciclo): **28.154 ciclos = 563,08 µs**;
  - limite inferior (grupos que atravessam canal, até 2 pesos por ciclo): 26.354 ciclos = 527,08 µs.

  Fonte: [docs/especificacao_numeros.md](docs/especificacao_numeros.md).
- **Ordem adotada (grupos alinhados à linha, hipótese 2)** e caminho de dados verificado em simulação: 36.404 ciclos de leitura (32.400 + 3.200 + 720 + 84) = 728,08 µs; a rede completa com a fc3 mede **36.432 ciclos por imagem** (mínimo = máximo nas 100 imagens), 36.404 de leitura mais 13 do fim da conv2, 1 de transição e 14 do fim da fc3 (4 de latência e 10 gravações de *logit*). Fonte: [docs/buffers_ativacao.md](docs/buffers_ativacao.md) e [docs/caminho_dados.md](docs/caminho_dados.md).
- **Síntese** no Cyclone V 5CSXFC6D6F31C6: 16 MACs ocupam `16 / 112` blocos DSP e `676 / 41.910` ALMs, com Fmax de `104,77 MHz` (folga de `10,455 ns` a 50 MHz), na compilação de 05/12/2026; o valor de 06/11/2026 (677 ALMs, 954 registradores, Fmax de 98,26 MHz, folga de 9,823 ns) fica como registro histórico. Fonte: [docs/sintese_mac.md](docs/sintese_mac.md).
- **Rede completa em RTL**: `make sim-rede` confere bit a bit 1.000 *logits* e 100 classes nas 100 imagens (1.500 verificações, 0 erros, log em [sim/logs/rede_ok.log](sim/logs/rede_ok.log)); `make sim-rede-bug` reprova com 454 erros (`vvp` retorna 1; o `make` retorna 0 ao reconhecer a reprovação esperada) ([log](sim/logs/rede_bug.log)). Fonte: [docs/caminho_dados.md](docs/caminho_dados.md).
- **Referência em C**: igual bit a bit ao modelo Python nas 100 imagens de teste. A latência medida no PC está em [sw/logs/sw_pc.log](sw/logs/sw_pc.log), mas não é a T_SW: a linha de base é medida no ARM da placa, 4.366,47 µs (média das 120 repetições de 4 execuções, [docs/medicao_tsw.md](docs/medicao_tsw.md)).

## Decisões de projeto

- **LeNet-5 com ReLU e max-pooling** (em vez de tanh e average-pooling): no hardware viram comparadores, sem divisor nem tabela de consulta.
- **PTQ INT8 implementada à mão, no estilo de Jacob et al. (2018)**: pesos e ativações simétricos por tensor (zero-point = 0), bias int32 com escala `s_in·s_w` e requantização só com inteiros: `y = clamp((acc·M0 + 2^(R−1)) >> R, 0, 127)`, com M0 de 31 bits. Esse formato casa com uma MAC INT8 × INT8 com sinal; o `torch.ao.quantization` usa uint8 com zero-point, que não casaria.
- A inferência INT8 em Python gravou os vetores esperados de `mem/` (logits e classe das 100 imagens) e a referência em C é conferida bit a bit contra eles; a rede completa em RTL compara os 1.000 *logits* e as 100 classes com esses vetores (`make sim-rede`).
- **fc3 sem requantização**: o produto escalar de 84 entradas, com o viés somado em int32, é gravado no banco de *logits* do `act_buf` (10 palavras de 32 bits); a classe prevista é o argmax com desempate pelo primeiro máximo, igual a `argmax10` de `sw/lenet5_int8.c`.
- **MAC**: um ciclo de latência, produto de 16 bits estendido com sinal para 32 bits, `clr` inicia uma nova soma e `en` segura o valor. Estouro dá volta módulo 2³². Na LeNet, |acc| ≤ 400·127·127 = 6.451.600, bem abaixo de 2³¹ = 2.147.483.648. Na síntese, o multiplicador ocupou 1 bloco DSP e o acumulador ficou em lógica ([docs/sintese_mac.md](docs/sintese_mac.md)).

## O código em números

Contagem de 19/12/2026, sobre os arquivos versionados.

<table>
<tr>
<td align="center"><h3>3.322</h3>linhas de<br><b>hardware</b><br><sub>SystemVerilog sintetizável</sub></td>
<td align="center"><h3>3.827</h3>linhas de<br><b>verificação</b><br><sub>11 bancos de teste</sub></td>
<td align="center"><h3>670</h3>linhas de<br><b>C</b><br><sub>referência no ARM</sub></td>
<td align="center"><h3>≈ 12.100</h3>linhas<br><b>no total</b><br><sub>≈ 8.900 sem comentários</sub></td>
</tr>
</table>

| Parte | Linhas | Sem comentários e linhas em branco | Peso |
|---|---:|---:|---|
| Hardware (`rtl/*.sv`) | 3.322 | 2.037 | `████████░░░░░░░░░░░░░░░░░░░░░░` 27% |
| Bancos de teste (`tb/`) | 3.827 | 2.921 | `██████████░░░░░░░░░░░░░░░░░░░░` 32% |
| Python (`model/`, `scripts/`) | 2.488 | 2.049 | `██████░░░░░░░░░░░░░░░░░░░░░░░░` 20% |
| Scripts (`bash`, `Makefile`, `awk`) | 1.568 | 1.151 | `████░░░░░░░░░░░░░░░░░░░░░░░░░░` 13% |
| C (`sw/`) | 670 | 552 | `██░░░░░░░░░░░░░░░░░░░░░░░░░░░░` 6% |
| Projeto do Quartus (`.qsf`, `.qpf`, `.sdc`) | 257 | 175 | `█░░░░░░░░░░░░░░░░░░░░░░░░░░░░░` 2% |
| **Total** | **12.132** | **8.885** | |

Para cada linha de hardware há cerca de 1,2 linha de banco de teste.

### Os módulos de hardware

| Módulo | Linhas | Sem comentários | Papel |
|---|---:|---:|---|
| [`conv_datapath.sv`](rtl/conv_datapath.sv) | 1.384 | 942 | caminho de dados das convoluções e das camadas densas, com requantização, *pooling* 2 × 2, *logits* e argmax, em *pipeline* para 100 MHz |
| [`act_buf.sv`](rtl/act_buf.sv) | 503 | 310 | memória das ativações INT8 e dos *logits*, em 16 bancos de M10K |
| [`top_de10.sv`](rtl/top_de10.sv) | 423 | 216 | topo da DE10-Standard: 100 imagens no chip, classe no display, contador de ciclos e reinício pela trava da PLL |
| [`ctrl_conv.sv`](rtl/ctrl_conv.sv) | 305 | 187 | controlador das convoluções, na ordem alinhada à linha |
| [`ctrl_dense.sv`](rtl/ctrl_dense.sv) | 234 | 136 | controlador da fc1, da fc2 e da fc3 |
| [`param_mem.sv`](rtl/param_mem.sv) | 187 | 112 | memória somente de leitura dos pesos e vieses |
| [`requant.sv`](rtl/requant.sv) | 183 | 87 | requantização INT8 em quatro etapas registradas, com ReLU e saturação |
| [`mac_int8.sv`](rtl/mac_int8.sv) | 59 | 29 | unidade MAC INT8, replicada 16 vezes |
| [`clk_core.sv`](rtl/clk_core.sv) | 44 | 18 | relógio do núcleo: PLL de 50 para 100 MHz (na simulação, passa o `CLOCK_50`) |

Fora da contagem: os pesos, vieses e imagens em `.mem` (`mem/` e `rtl/init/`), que são dados, não código, e os logs e relatórios.

<details>
<summary>Como refazer a contagem</summary>

```bash
conta() { git ls-files -- "$@" | xargs -r cat | wc -l; }
echo "hardware: $(conta 'rtl/*.sv')"
echo "testes:   $(conta 'tb/*.sv')"
echo "C:        $(conta '*.c' '*.h')"
echo "Python:   $(conta '*.py')"
echo "scripts:  $(conta '*.sh' '*.awk' 'Makefile' '*/Makefile')"
echo "Quartus:  $(conta '*.qsf' '*.qpf' '*.sdc')"
```

</details>

## Estrutura

```
model/out/results.json        resultados do treino e da quantização de 06/11/2026
                              lenet5_fp32.pt e train_log.txt foram perdidos
model/treino_fp32/            repetição do treino FP32 (dez sementes) e conferências
mem/                          <camada>_w.mem (int8), <camada>_b.mem (int32), quant_params.json,
                              test_images.mem, test_labels.mem (100 imagens),
                              test_pred_int8.mem, test_logits_int8.mem,
                              tb_fc3_x.mem, tb_fc3_acc.mem (vetores do testbench)
rtl/mac_int8.sv               unidade MAC INT8, acumulador de 32 bits
rtl/param_mem.sv              ROM de parâmetros (pesos INT8 e vieses INT32, M2.3 passo 1)
rtl/act_buf.sv                buffers de ativação INT8 e logits (M2.3 passo 2)
rtl/ctrl_conv.sv              controlador das convoluções, ordem alinhada à linha (M2.3 passo 3)
rtl/requant.sv                requantização INT8 (M0 como entrada, SHIFT = 40)
rtl/conv_datapath.sv          caminho de dados conv1 + conv2 + fc1 + fc2 + fc3, logits e pred_class (M2.4)
rtl/ctrl_dense.sv             controlador das camadas densas fc1, fc2 e fc3 (M2.4, passo 4)
rtl/init/                     bancos .mem derivados de mem/ por scripts/gerar_init_param.py
tb/tb_mac_int8.sv             testbench autoverificável (modelo de referência a cada ciclo)
tb/tb_param_mem.sv            testbench da ROM, lê mem/ e confere todos os endereços
tb/tb_act_buf.sv              testbench dos buffers, carrega as 100 imagens e confere as duas portas
tb/tb_ctrl_conv.sv            testbench do controlador, compara os 32.400 ciclos com o rastro
tb/tb_conv1.sv                testbench do caminho de dados no recorte da conv1 (pool1)
tb/tb_conv2.sv                testbench do caminho conv1 → pool1 → conv2 → pool2 (pool2)
tb/tb_fc12.sv                 testbench do caminho completo conv1 → conv2 → fc1 → fc2 (recorte FC3_EN = 0)
tb/tb_rede.sv                 testbench da rede completa, com os 1.000 logits e as 100 classes
Makefile                      alvos sim, sim-param, sim-act, sim-array, sim-ctrl, sim-requant, sim-conv1, sim-conv2, sim-fc12 e sim-rede (com -bug)
sim/run_sim.sh                compila e simula a MAC no Icarus (--bug para a falha injetada)
sim/run_param_sim.sh          compila e simula a ROM de parâmetros (--bug idem)
sim/run_act_sim.sh            compila e simula os buffers de ativação (--bug idem)
sim/run_ctrl_sim.sh           compila e simula o controlador das convoluções (--bug idem)
sim/run_conv1_sim.sh          compila e simula o caminho de dados da conv1 (--bug idem)
sim/run_conv2_sim.sh          compila e simula o caminho de dados conv1 + conv2 (--bug idem)
sim/run_fc12_sim.sh           compila e simula o caminho completo conv1 → conv2 → fc1 → fc2 (--bug idem)
sim/run_rede_sim.sh           compila e simula a rede completa conv1 → conv2 → fc1 → fc2 → fc3 (--bug idem)
sim/vetores/ctrl_conv_h2.mem  rastro da hipótese 2, gerado por scripts/cronograma_saidas.py
sim/vetores/pool1_ref.mem     pool1 das 100 imagens, exportado pela referência em C
sim/vetores/pool2_ref.mem     pool2 das 100 imagens, exportado pela referência em C
sim/vetores/fc1_ref.mem       fc1 das 100 imagens (12.000 valores), exportada pela referência em C
sim/vetores/fc2_ref.mem       fc2 das 100 imagens (8.400 valores), exportada pela referência em C
sim/logs/                     sim_*.log, param_mem_*.log, act_buf_*.log, ctrl_conv_*.log, conv*_*.log, fc12_*.log e rede_*.log
docs/especificacao_numeros.md MACs, memória, ciclos e banda por camada (M2.1)
docs/caminho_dados.md         caminho de dados conv1, conv2, fc1, fc2 e fc3, logits, argmax, ciclos e verificação (M2.4)
docs/memoria_parametros.md    organização e verificação da ROM de parâmetros (M2.3)
docs/buffers_ativacao.md      organização, endereçamento e estimativa de M10K das ativações (M2.3)
docs/controlador_conv.md      interface, ordem adotada e verificação do controlador (M2.3)
docs/logs/contagem_ciclos_linux.log  conferência da especificação no Linux
docs/sintese_mac.md           recursos e Fmax da MAC no Quartus (prévia da M2.5)
docs/placa_de10_standard.md   MSEL, gravação, relógios, pinos e console serial da DE10-Standard
scripts/contagem_ciclos.py    gera e confere os números de especificacao_numeros.md
quartus/mac_int8.*            projeto Quartus da MAC isolada (5CSXFC6D6F31C6, 50 MHz)
quartus/estimativa/           16 MACs com entradas registradas, só para estimativa de recursos
quartus/compilar.sh           compila os dois projetos numa cópia em pasta ASCII
sw/lenet5_int8.c              referência em C da inferência INT8 (validação e medição da TSW)
sw/freq_arm.c                 frequência do Cortex-A9 pela cadeia de somas dependentes
sw/Makefile                   alvos pc, validar-pc, arm e freq-arm
sw/medir_arm.sh               medição no Linux da placa
sw/README.md                  como compilar no PC e para o ARM da placa
sw/logs/sw_pc.log             validação e latência no PC em 06/11/2026
sw/logs/sw_pc_linux.log       validação e latência no PC Linux em 11/12/2026
sw/logs/sw_pc_linux_2026-12-02.log  validação e latência no PC Linux em 02/12/2026
sw/logs/sw_arm_exec1..4.log   medições de T_SW no ARM da placa em 11/12/2026
sw/logs/sw_arm_servico_exec1..4.log  logs do serviço systemd de cada execução
sw/logs/hps_clock.log         árvore de relógios, cpuinfo e medição de frequência do HPS
sw/logs/tsw_arm_resumo.log    resumo combinado das 4 execuções de T_SW
scripts/combina_tsw.py        confere os logs do ARM e grava o resumo de T_SW
docs/medicao_tsw.md           procedimento, critério e resultado de T_SW no Cortex-A9
```

Formato `.mem`: `$readmemh`, um valor por linha, em hexadecimal com complemento de dois. Pesos de convolução na ordem `[out][in][kh][kw]` e pesos FC na ordem `[out][in]`. As escalas, M0 e shift de cada camada estão em `mem/quant_params.json`.

As pastas geradas pelo Quartus (`db/`, `incremental_db/`, `output_files/`) e os binários de `sw/` não são versionados.

## Como reproduzir

Na raiz do repositório (`~/dev/TCC`), execute os comandos abaixo no PC Linux.

```bash
# 1. Simular a MAC
make sim       # TEST PASSED, vvp retorna 0
make sim-bug   # TEST FAILED, vvp retorna 1 e o alvo confirma a falha esperada

# 2. Gerar os bancos da memória de parâmetros e simulá-la
make init          # rtl/init/ a partir de mem/ (mem/ não é alterado)
make sim-param     # TEST PASSED, 61.706 verificações, vvp retorna 0
make sim-param-bug # TEST FAILED, vvp retorna 1 e o alvo confirma a falha esperada

# 2b. Simular o caminho de dados das convoluções
make vetores-pool1 # grava sim/vetores/pool1_ref.mem pela referência em C
make vetores-pool2 # grava sim/vetores/pool2_ref.mem pela referência em C
make sim-conv1     # TEST PASSED, 118.000 verificações, vvp retorna 0
make sim-conv2     # TEST PASSED, 40.400 verificações, vvp retorna 0
make sim-conv1-bug # TEST FAILED, 36.744 erros, vvp retorna 1
make sim-conv2-bug # TEST FAILED, 17.189 erros, vvp retorna 1

# 2c. Simular o caminho de dados completo até a fc2 (recorte FC3_EN = 0)
make vetores-fc1   # grava sim/vetores/fc1_ref.mem pela referência em C
make vetores-fc2   # grava sim/vetores/fc2_ref.mem pela referência em C
make sim-fc12      # TEST PASSED, 20.800 verificações (20.400 valores), vvp retorna 0
make sim-fc12-bug  # TEST FAILED, erros > 0 nas densas, pool2 correto, vvp retorna 1

# 2d. Simular a rede completa (conv1, conv2, fc1, fc2, fc3, 1.000 logits e 100 classes)
make sim-rede      # TEST PASSED, 1.500 verificações (1.100 valores), 0 erros, vvp retorna 0
make sim-rede-bug  # TEST FAILED, 454 erros (400 logits + 54 classes), vvp retorna 1 e o alvo confirma a falha esperada

# 3. Recalcular a estimativa de ciclos e conferir a especificação
python3 scripts/contagem_ciclos.py --verificar docs/especificacao_numeros.md

# 4. Compilar e validar a referência em C no PC
make -C sw validar-pc

# 5. Compilar a mesma referência para o ARM Cortex-A9
make -C sw arm
```

Em 02/12/2026, as simulações da MAC e a validação em C no PC foram reproduzidas no Linux. Na mesma data, a compilação cruzada gerou o executável para o ARM. A conferência do modelo analítico de ciclos foi reproduzida em 03/12/2026. Em 03/12/2026 também foi executada a simulação da memória de parâmetros: 61.706 verificações e 0 erros, mais a falha injetada com 2.527 erros e código 1. Em 17/12/2026 foram reexecutadas as simulações do caminho de dados no Linux, incluindo a rede completa: `make sim-rede` (1.500 verificações, 0 erros, vvp 0) e `make sim-rede-bug` (454 erros, vvp 1), com as contagens dos bancos anteriores em `sim/logs/`. [Simulação da MAC](docs/simulacao_mac.md), [verificação da referência em C](docs/referencia_sw.md), [log da contagem de ciclos](docs/logs/contagem_ciclos_linux.log), [memória de parâmetros](docs/memoria_parametros.md) e [caminho de dados](docs/caminho_dados.md).

**Síntese no Quartus.** Os resultados de 06/11/2026 ficam registrados como históricos (a reproduzir). O teste de fumaça no Linux com o Quartus Prime Lite 25.1 e suporte ao Cyclone V foi executado em 04/12/2026 (1 MAC) e a estimativa de 16 MACs em 05/12/2026, com as saídas em `quartus/relatorios/`; a síntese do acelerador completo (M2.5) não foi executada. O procedimento completo indica como salvar a saída dos dois projetos. [Como reproduzir a síntese](docs/sintese_mac.md#como-reproduzir).

```bash
# 6. Na raiz do repositório, com quartus_sh no PATH
bash quartus/compilar.sh
```

**Medição de TSW na placa.** Executada em 11/12/2026 com a imagem console oficial da Terasic no microSD, 4 execuções de 30 repetições. [Procedimento, tabela e critério](docs/medicao_tsw.md); [comandos de cópia e coleta do log](sw/README.md#compilar-para-o-cortex-a9-e-medir-t_sw-na-placa). Para recombinar os logs, `python3 scripts/combina_tsw.py` grava `sw/logs/tsw_arm_resumo.log`.

```bash
# 7. No terminal da placa, no diretório que contém mem/ e o binário ARM
bash ./medir_arm.sh
```

## Próximos passos (Plano de Trabalho)

- M2.3: concluída em simulação: memória de parâmetros, buffers de ativação e controlador das convoluções; síntese não executada.
- M2.4: concluída em simulação (passos 1 a 4): conv1, conv2, fc1, fc2 e fc3 no caminho de dados, com pool1, pool2, fc1, fc2, os 1.000 *logits* e as 100 classes bit a bit nas 100 imagens; síntese não executada.
- M2.5: síntese do acelerador completo no Quartus Prime e atribuição de pinos da DE10-Standard.
- M3.2 e M5.2: medir a T_HW pelo contador de ciclos no acelerador e calcular o speedup com a T_SW já medida no ARM Cortex-A9.
