# Topo da placa DE10-Standard (`rtl/top_de10.sv`)

O topo `rtl/top_de10.sv` (meta M2.5, passo 1, parte 1) coloca o caminho de dados completo da LeNet-5 (`rtl/conv_datapath.sv` no modo padrão, `CONV1_ONLY = 0`, `DENSE_EN = 1`, `FC3_EN = 1`) dentro da placa, com as 100 imagens de teste guardadas no chip, a escolha da imagem pelas chaves, o reinício e o início por botões, a classe prevista nos displays de 7 segmentos e um contador de ciclos da inferência. A parte 2, o projeto do Quartus com os pinos, a PLL do relógio do núcleo e o `.sdc`, está em `quartus/acelerador/`: o `.qsf` tem os 67 pinos copiados do manual (`docs/pinos_de10.md`) e o alvo `quartus/compilar.sh acelerador` monta a pasta temporária ASCII e gera o resumo de recursos e temporização, com os comandos em `quartus/acelerador/README.md`.

## Arquivos

| Arquivo | Papel |
|---|---|
| `rtl/top_de10.sv` | Topo sintetizável da placa |
| `rtl/clk_core.sv` | Relógio do núcleo: PLL na síntese, `CLOCK_50` direto na simulação |
| `tb/tb_top_de10.sv` | Banco autoverificável das 100 imagens, da classe, do contador e dos displays |
| `sim/run_top_sim.sh` | Compila e simula no Icarus, com `--bug` para a falha injetada, e grava o log |
| `sim/logs/top_de10_ok.log` | Log da simulação correta |
| `sim/logs/top_de10_bug.log` | Log da simulação com a falha injetada no topo |

## Portas

| Porta | Direção | Descrição |
|---|---|---|
| `CLOCK_50` | entrada | Relógio de 50 MHz da placa (`PIN_AF14` na atribuição da parte 2), referência da PLL |
| `KEY[3:0]` | entrada | Botões ativos em nível baixo: `KEY[0]` reinicia, `KEY[1]` inicia a inferência, `KEY[3:2]` não usados |
| `SW[9:0]` | entrada | Chaves: `SW[6:0]` escolhem a imagem (0 a 99), `SW[9:7]` não usados |
| `HEX0` a `HEX5` | saída `[6:0]` | Displays de 7 segmentos de ânodo comum, segmento aceso com nível baixo |
| `LEDR[9:0]` | saída | `LEDR[0]` índice inválido, `LEDR[1]` ocupado, `LEDR[2]` pronto, `LEDR[9:3]` em 0 |

O caminho de dados mantém as decisões de arquitetura do projeto (16 MACs, *output-stationary*, INT8, sem HPS). As cinco entradas de conferência do `conv_datapath` (`chk_en`, `chk_map`, `chk_off`, `lg_chk_en` e `lg_chk_addr`) ficam presas em 0 no topo, porque o resultado observado na placa é a classe prevista e o contador de ciclos. As duas saídas de conferência (`chk_data` e `lg_chk_data`) são ligadas a sinais internos do topo e não têm uso: `chk_data` acompanha `ab_rd1` nas camadas densas, mesmo com `chk_en = 0` (porta `rd1` compartilhada em `rtl/conv_datapath.sv`).

## Relógio e reinício

O topo e o caminho de dados usam o relógio do núcleo, de **100 MHz**, gerado pela PLL (`altera_pll`) a partir do `CLOCK_50`. `rtl/clk_core.sv` é o invólucro: na síntese instancia o IP gerado por `quartus/gerar_pll.sh` (a frequência é definida só nesse script) e, no Icarus, deixa o `CLOCK_50` passar direto com `locked = 1`, porque os bancos contam ciclos, que não dependem da frequência.

O reinício do núcleo entra sem esperar o relógio quando `KEY[0]` é pressionado ou quando a PLL perde a trava (`rst_async_n = KEY[0] & locked`) e é liberado em sincronia com o relógio do núcleo, na segunda borda depois de as duas condições voltarem (dois flip-flops). O banco do topo força `locked = 0` no meio de uma inferência e confere o reinício imediato, a liberação na segunda borda e a inferência seguinte.

## Botões

Os quatro botões da DE10-Standard passam pelo circuito de *debounce* com gatilho Schmitt e geram nível baixo quando pressionados (TERASIC, 2018, seção 3.6.1).

- `KEY[0]` é o reinício do topo e do caminho de dados, pelo sincronizador descrito acima. Ele zera o estado, o contador de ciclos, a classe e o LED de índice inválido.
- `KEY[1]` inicia a inferência. O sinal passa por dois flip-flops de sincronização no relógio do núcleo e a borda de descida (pressionar) é detectada uma única vez (`key1_fall = key1_prev & ~key1_sync[1]`). O topo só aceita início quando a borda sincronizada `key1_fall` coincide com o estado ocioso (`S_IDLE`). Um toque físico cuja borda sincronizada chega durante a cópia ou a inferência é ignorado; se a borda sincronizada só chega depois que o topo voltou a `S_IDLE` (por exemplo, um toque já no fim da inferência), ela inicia outra cópia. Em todos os casos vale um único `start` por toque: manter o botão pressionado durante toda a inferência não gera novo início depois do `done`, e soltar também não gera início espúrio.

## Chaves e imagens

As 100 imagens de `mem/test_images.mem` (78.400 bytes, ordem `[img][lin][col]`, 8 bits com sinal em complemento de dois) ficam numa memória no chip (`img_mem`) inicializada por `$readmemh`. O caminho do arquivo é o parâmetro `IMG_FILE`, sem tipo, com padrão `"mem/test_images.mem"`: a forma declarada com o tipo `string` foi recusada pelo Quartus Prime 25.1 Lite no `$readmemh` (erro 10686, `IMG_FILE has an aggregate value`), na primeira compilação, de 18/12/2026. A forma sem tipo foi aceita pelo Icarus nas simulações e pelo Quartus na segunda compilação, de 18/12/2026: o erro 10686 não apareceu, `top_de10` foi elaborado (`Info (12127)`, linha 51 de `quartus/relatorios/2026-12-18-quartus-acelerador-2.txt`) e a análise e síntese terminou com `Quartus Prime Analysis & Synthesis was successful. 0 errors, 51 warnings` (linha 417 do mesmo log). A terceira compilação, de 18/12/2026, das 17:02 às 17:04, também elaborou `top_de10` (linha 51 de `quartus/relatorios/2026-12-18-quartus-acelerador-3.txt`) e falhou durante a elaboração de `act_buf`. A quarta compilação, de 18/12/2026, das 17:33 às 17:47, elaborou `top_de10` (linha 51 de `quartus/relatorios/2026-12-18-quartus-acelerador-4.txt`) e concluiu todas as etapas com `0 errors, 55 warnings` e código 0. O registro das quatro compilações está em `quartus/acelerador/README.md`, com os logs em `quartus/relatorios/2026-12-18-quartus-acelerador.txt`, `quartus/relatorios/2026-12-18-quartus-acelerador-2.txt`, `quartus/relatorios/2026-12-18-quartus-acelerador-3.txt` e `quartus/relatorios/2026-12-18-quartus-acelerador-4.txt` e os relatórios da quarta em `quartus/relatorios/2026-12-18-quartus-acelerador-4-map.rpt`, `-4-fit.rpt` e `-4-sta.rpt`. O alvo `quartus/compilar.sh acelerador` copia `mem/test_images.mem` e `rtl/` (inclusive `rtl/init/`, com os pesos derivados de `mem/`) para dentro da pasta temporária do projeto. Assim, o caminho relativo `mem/test_images.mem` e os caminhos de `rtl/init/` usados por `rtl/param_mem.sv` apontam para os arquivos copiados a partir da pasta de compilação, sem mudar o RTL.

A leitura de `img_mem` ficou num `always_ff` próprio, sem reset, com um único endereço escolhido antes da borda de subida (`img_raddr`): em repouso, `SW[6:0] * IMG_N` para índice válido de 0 a 99 (e 0 fora disso); na cópia, `base_r + idx_r`. É a correção da segunda compilação, em que o Quartus informou `Info (276007): RAM logic "img_mem" is uninferred due to asynchronous read logic` (linha 89 do log da segunda compilação): a leitura estava no mesmo `always_ff` com reset assíncrono e dois endereços, e a memória ficava em lógica. Na mesma compilação, a linha 90 traz `Critical Warning (127005): Memory depth (131072) in the design file differs from memory depth (78400) in the Memory Initialization File`, que registra a diferença entre as duas profundidades. Na quarta compilação, das 17:33 às 17:47, a `img_mem` foi inferida em 80 blocos M10K, com profundidade de 78.400 palavras e 627.200 bits (linhas 1725 e 4851 do relatório `-4-fit.rpt`), com `WIDTHAD_A = 17` e `NUMWORDS_A = 78400` (linhas 88 e 89 do log da quarta compilação), e nem o `Info (276007)` nem o `Critical Warning (127005)` reapareceram. Os 17 bits de endereço permitem 131.072 endereços sem obrigar a implementação de todas essas palavras; os logs não isolam a causa do aviso 127005. A síntese concluiu com 150 blocos M10K no dispositivo (80 da `img_mem`, 69 das três ROMs de `param_mem` e 1 de `altshift_taps`), mas a temporização não atende a 50 MHz: Fmax de 28,88 MHz e folga de setup de -14,627 ns no modelo lento.

Ao receber um toque válido em `KEY[1]`, o topo escolhe a imagem pelas chaves `SW[6:0]`, lê os 784 bytes da memória de forma síncrona (um byte por ciclo, com registro da saída para permitir a inferência de blocos M10K) e grava cada byte no `act_buf` pela porta `img_we`/`img_addr`/`img_data` do caminho de dados. A cópia gasta 784 ciclos e acontece com o caminho de dados ocioso. Só depois vem o pulso `start`.

O índice de `SW[6:0]` vai de 0 a 99. Para índice de 100 a 127 o comportamento é definido: a inferência não inicia, o toque em `KEY[1]` acende `LEDR[0]`, o estado continua pronto e os displays e o contador preservam o resultado da última inferência. `LEDR[0]` apaga no próximo início válido ou no reinício. Acender o LED depende da borda do botão, e não apenas do valor das chaves.

## Contador de ciclos

O contador `ciclos` tem 32 bits. A definição é a mesma do `tb/tb_rede.sv`, que mede 36.432 ciclos por imagem:

- zera na borda de subida do relógio do núcleo em que o caminho de dados aceita o pulso `start` (`start = 1` com `run = 0`, a borda que leva `run` a 1);
- soma 1 em cada borda de subida seguinte em que `done` ainda vale 0, inclusive na borda que produz `done = 1` (o `done` sobe logo após a borda da última gravação de *logit*);
- a borda seguinte, que já amostra `done = 1`, encerra a contagem sem somar.

É o intervalo entre o aceite do `start` e o ciclo em que `done` sobe, como em `docs/caminho_dados.md`. Os 36.432 ciclos são 36.404 de leitura das cinco camadas mais 13 do fim da conv2 (8 de latência, com o endereço do `act_buf`, a memória, os operandos, a MAC e as quatro etapas da requantização, e 5 de escoamento do pool2), 1 da transição para a fc1 e 14 do fim da fc3 (4 de latência e 10 de gravação dos *logits*). A cópia dos 784 bytes da imagem para o `act_buf` é anterior ao pulso `start` e não entra na contagem. O valor 36.432 = 0x8E50 cabe nos 16 bits baixos exibidos nos displays; o registro interno continua com 32 bits.

Com o núcleo a 100 MHz (relógio de ensaio, com a porta de temporização fechada em `docs/temporizacao.md`), o tempo estimado por simulação é T_HW = 36.432 ÷ 100 MHz = **364,32 µs**, ao lado de 36.427 ÷ 50 MHz = 728,54 µs da compilação de referência a 50 MHz. Não é uma medição na placa e não inclui a cópia da imagem.

## Displays de 7 segmentos

Os displays são de ânodo comum: o segmento acende com nível baixo na saída da FPGA (TERASIC, 2018, seção 3.6.2). O mapa dos bits é o da figura 3-18 do manual: `HEXx[0]` é o segmento a (topo), `[1]` b (topo direito), `[2]` c (baixo direito), `[3]` d (baixo), `[4]` e (baixo esquerdo), `[5]` f (topo esquerdo) e `[6]` g (centro). O decodificador cobre os dezesseis dígitos hexadecimais.

| Display | Conteúdo |
|---|---|
| `HEX5` | Classe prevista, de 0 a 9 |
| `HEX4` | Apagado (separador entre a classe e o contador) |
| `HEX3` | Contador, dígito hexadecimal mais significativo de `ciclos[15:0]` |
| `HEX2` | Contador, `ciclos[11:8]` |
| `HEX1` | Contador, `ciclos[7:4]` |
| `HEX0` | Contador, `ciclos[3:0]` |

Para 36.432 = 0x8E50 os padrões ativos em nível baixo são: 8 em `HEX3` = `0000000`, E em `HEX2` = `0000110`, 5 em `HEX1` = `0010010` e 0 em `HEX0` = `1000000`. Antes da primeira inferência os displays mostram classe 0 e contador 0000, porque o registro da classe e o contador são zerados no reinício. A classe registrada no `done` é a do maior *logit* (argmax com desempate pelo primeiro máximo), igual ao `pred_class` do caminho de dados.

## LEDs

| LED | Significado |
|---|---|
| `LEDR[0]` | Índice de imagem inválido (100 a 127); aceso até o próximo início válido ou o reinício |
| `LEDR[1]` | Ocupado: cópia da imagem ou inferência em andamento |
| `LEDR[2]` | Pronto: topo ocioso, aceita início |
| `LEDR[9:3]` | Sempre 0 |

## Verificação em simulação

O banco `tb/tb_top_de10.sv` roda as 100 imagens de `mem/test_images.mem`: seleciona a imagem pelas chaves, aperta `KEY[1]` (pulsos com níveis limpos), espera `LEDR[1]` subir e `LEDR[2]` voltar, e confere por imagem:

- a classe interna e o padrão de `HEX5` contra `mem/test_pred_int8.mem`;
- o contador interno igual a 36.432 e os quatro displays do contador (`HEX3` a `HEX0`) mais `HEX4` apagado;
- `LEDR[0] = 0`, `LEDR[1] = 0` e `LEDR[2] = 1`, mais a subida de `LEDR[1]` no início.

São 12 verificações por imagem (1.200 nas 100 imagens). Fora das imagens, o banco verifica: o estado depois do reinício (7 verificações); a imagem 0 com `KEY[1]` segurado durante toda a inferência, sem novo início enquanto pressionado e nem ao soltar (2); os índices inválidos 100 e 127, que não iniciam, acendem `LEDR[0]` e preservam displays e contador (22); e uma última execução válida da imagem 99 depois dos inválidos, que apaga `LEDR[0]` (12). Por fim, o banco força o `locked` da PLL em 0 no meio de uma inferência e confere o reinício imediato, a liberação só na segunda borda depois de o `locked` voltar e a inferência seguinte da imagem 0 igual à referência (25 verificações). Total: 1.268 verificações.

Os logs literais estão em `sim/logs/top_de10_ok.log` e `sim/logs/top_de10_bug.log`. Trecho do log correto:

```
Topo da DE10-Standard com as 100 imagens no chip:
  imagem pelas chaves SW[6:0] (0 a 99), inicio por KEY[1]
  contador esperado por imagem: 36432 = 0x8E50
  HEX3 esperado = 0000000 (8), HEX2 = 0000110 (E), HEX1 = 0010010 (5), HEX0 = 1000000 (0)

indice invalido (SW[6:0] = 100 e 127): nao inicia, LEDR[0] = 1,
  displays e contador preservados; inicio valido apaga LEDR[0]
botao segurado (imagem 0): um unico inicio por toque
PLL sem trava (locked = 0) no meio da inferencia: reinicio imediato,
  liberacao na segunda borda e inferencia seguinte igual a referencia
Verificacoes: 1268 | Erros: 0
 *** TEST PASSED ***
Código de saída do vvp: 0
```

A falha injetada de propósito no próprio topo (`-DINJECT_BUG` só em `rtl/top_de10.sv`) apaga sempre o segmento g do decodificador de 7 segmentos. A classe, o contador e os LEDs ficam corretos, mas os padrões de `HEX5` e de `HEX3` a `HEX0` divergem nos dígitos que usam o segmento central (no contador, 8, E e 5 usam o g e o 0 não), e o banco reprova com `vvp` 1:

```
DIVERGENCIA: img 0: HEX3 = 1000000, esperado 0000000
DIVERGENCIA: img 0: HEX2 = 1000110, esperado 0000110
DIVERGENCIA: img 0: HEX1 = 1010010, esperado 0010010
DIVERGENCIA: img 1: HEX5 = 1100100, esperado 0100100 (classe 2)
...
Verificacoes: 1268 | Erros: 378
 *** TEST FAILED (378 erros) ***
Código de saída do vvp: 1
```

Os 378 erros são todos de padrão de segmento: 312 dos três displays do contador que usam o segmento g (`HEX3`, `HEX2` e `HEX1`) nas 102 inferências e nos dois testes de índice inválido, mais 66 do display da classe. A classe interna, o contador e os LEDs continuam corretos em todas as imagens; o segmento g aparece apagado (bit 6 em 1) nos dígitos que deveriam acendê-lo.

Tempo simulado: 75.957.440 ns (75,96 ms, cerca de 3.797.872 ciclos de 20 ns, o período de `CLOCK_50` no banco, para as 102 inferências, a inferência interrompida pelo `locked`, as cópias e os tempos de espera). O `make sim-top` leva vários minutos nesta máquina. Na simulação `rtl/clk_core.sv` deixa `CLOCK_50` passar direto, sem a PLL; este tempo não é o tempo de execução na placa.

## Como reproduzir

Da raiz do repositório:

```
make sim-top
make sim-top-bug
```

O alvo `sim-top` sai com código 0 e o log tem `Verificacoes: 1268 | Erros: 0` e `*** TEST PASSED ***`. O alvo `sim-top-bug` sai com código 0 no `make` somente quando o `vvp` sai com 1 e o log traz `*** TEST FAILED (N erros) ***` com N maior que zero; os logs ficam em `sim/logs/`. A simulação também pode ser rodada à mão:

```
./sim/run_top_sim.sh
./sim/run_top_sim.sh --bug
```

## Relação com as comportas do texto

A simulação do topo acrescenta evidência de implementação do topo da placa com contador de ciclos em simulação. A comporta do Cap. 4 de implementação e verificação funcional já estava aberta com a rede completa (M2.4). Os relatórios do Quartus do acelerador completo existem para recursos e temporização, inclusive a violação da meta de 50 MHz (Fmax de 28,88 MHz e folga de setup de -14,627 ns na quarta compilação, registrados em `quartus/acelerador/README.md`), e há um ensaio funcional registrado na placa em 18/12/2026 (imagem 0 correta, com o contador da versão anterior, registrado em `docs/ensaios_placa/2026-12-18-ensaio-acelerador.md`); o ensaio isolado não valida 50 MHz nem fornece T_HW. A compilação de referência de 19/12/2026 fechou os 50 MHz com o RTL de então, e o RTL atual, com a PLL, fechou os 100 MHz num ensaio (`docs/temporizacao.md`); a compilação de referência a 100 MHz, com o log em `entrada/`, e o ensaio desse RTL na placa ainda faltam.

## Projeto do Quartus e compilação

O projeto ficou em `quartus/acelerador/` (`.qpf`, `.qsf` e `.sdc`), com os 67 pinos das portas do topo copiados do manual da DE10-Standard, tabelas 3-5 a 3-9: a tabela com pino, padrão de I/O, tabela e página de cada pino, a conferência das duas extrações do manual e o script `scripts/conferir_pinos_de10.py` estão em `docs/pinos_de10.md`. O `.sdc` tem o relógio de 20,000 ns em `CLOCK_50`, os relógios da PLL (`derive_pll_clocks`), a incerteza calculada pela ferramenta (`derive_clock_uncertainty`) e falsos caminhos justificados para botões, chaves, LEDs e displays.

O alvo `quartus/compilar.sh acelerador` copia `rtl/` (inclusive `rtl/init/`) e `mem/test_images.mem` para a pasta temporária ASCII do projeto, compila e devolve a saída para `quartus/acelerador/output_files/`, com o resumo de recursos (DSP, ALMs, registradores, blocos M10K, bits de memória e pinos) e de temporização (frequência da PLL, Fmax e folga de setup no modelo lento). A chamada sem argumentos continua compilando apenas `mac_int8` e o arranjo de 16 MACs. Os comandos numerados para colar no terminal estão em `quartus/acelerador/README.md`, com a saída gravada em `entrada/AAAA-MM-DD-quartus-acelerador-6.txt` para a próxima compilação.

A primeira compilação no Quartus do acelerador completo foi executada duas vezes em 18/12/2026 e parou no erro 10686 (`IMG_FILE has an aggregate value`) antes da elaboração, com o log em `quartus/relatorios/2026-12-18-quartus-acelerador.txt`. Com o parâmetro sem tipo, a segunda compilação, no mesmo dia, elaborou `top_de10` e terminou a análise e síntese com `0 errors, 51 warnings`, mas o Fitter parou no erro de capacidade `Error (170011): Design contains 139178 blocks of type combinational node. However, the device contains only 83820 blocks.`; o `act_buf` tinha 119.820 ALUTs e 0 bits de memória em bloco, e `img_mem` não foi inferida como RAM. A terceira compilação, das 17:02 às 17:04, elaborou `top_de10` e falhou durante a elaboração de `act_buf` (`Warning (10240)`, `Error (10166)` e `Error (12152)`, 2 erros e 26 avisos, código 3), por um latch em `bank_ctl`, e não chegou ao Fitter; o log está em `quartus/relatorios/2026-12-18-quartus-acelerador-3.txt`. A quarta compilação, das 17:33 às 17:47, concluiu análise e síntese, Fitter e temporização com 0 erros e 55 avisos e código 0: o `act_buf` ficou em lógica, com 0 M10K, 0 bits em bloco, 10.899 ALUTs e 20.763 registradores no Fitter (10.897 ALUTs e 20.762 registradores no mapa), a `img_mem` foi inferida em 80 blocos M10K com profundidade de 78.400 palavras, e o dispositivo usou 150 dos 553 blocos M10K (27,12%), 1.167.709 bits de memória em bloco, 96 DSP, 15.802 ALMs, 22.805 registradores e 67 pinos; os avisos 276007 e 127005 não reapareceram. O erro de capacidade ficou resolvido, mas a temporização não atende a 50 MHz: `Critical Warning (332148)`, Fmax de 28,88 MHz e folga de setup de -14,627 ns no modelo lento de 1.100 mV e 85 °C; o código 0 não comprova operação a 50 MHz. O registro das quatro compilações, com a causa e a correção, está em `quartus/acelerador/README.md`, e os relatórios da quarta em `quartus/relatorios/2026-12-18-quartus-acelerador-4-map.rpt`, `-4-fit.rpt` e `-4-sta.rpt`. A análise de potência pelo Power Analyzer não foi executada. O script lê `acelerador.fit.summary` e `acelerador.sta.rpt` e não executa a análise de potência. A quinta compilação, de 19/12/2026, fechou a temporização a 50 MHz (`docs/temporizacao.md`); a referência a 100 MHz é rodar `bash quartus/compilar.sh acelerador` e guardar a saída em `entrada/AAAA-MM-DD-quartus-acelerador-6.txt`. A posição física do jumper JP3 na placa também fica para conferir (posição de fábrica: 2,5 V, tabela 3-13, p. 28); o `.qsf` usa `2.5 V` nas chaves por causa dessa posição.
