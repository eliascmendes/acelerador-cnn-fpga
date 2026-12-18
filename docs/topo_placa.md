# Topo da placa DE10-Standard (`rtl/top_de10.sv`)

O topo `rtl/top_de10.sv` (meta M2.5, passo 1, parte 1) coloca o caminho de dados completo da LeNet-5 (`rtl/conv_datapath.sv` no modo padrão, `CONV1_ONLY = 0`, `DENSE_EN = 1`, `FC3_EN = 1`) dentro da placa, com as 100 imagens de teste guardadas no chip, a escolha da imagem pelas chaves, o reinício e o início por botões, a classe prevista nos displays de 7 segmentos e um contador de ciclos da inferência. A parte 2, o projeto do Quartus com os pinos e o `.sdc` de 50 MHz, está em `quartus/acelerador/`: o `.qsf` tem os 67 pinos copiados do manual (`docs/pinos_de10.md`) e o alvo `quartus/compilar.sh acelerador` monta a pasta temporária ASCII e gera o resumo de recursos e temporização, com os comandos em `quartus/acelerador/README.md`.

## Arquivos

| Arquivo | Papel |
|---|---|
| `rtl/top_de10.sv` | Topo sintetizável da placa |
| `tb/tb_top_de10.sv` | Banco autoverificável das 100 imagens, da classe, do contador e dos displays |
| `sim/run_top_sim.sh` | Compila e simula no Icarus, com `--bug` para a falha injetada, e grava o log |
| `sim/logs/top_de10_ok.log` | Log da simulação correta |
| `sim/logs/top_de10_bug.log` | Log da simulação com a falha injetada no topo |

## Portas

| Porta | Direção | Descrição |
|---|---|---|
| `CLOCK_50` | entrada | Relógio de 50 MHz da placa (`PIN_AF14` na atribuição da parte 2) |
| `KEY[3:0]` | entrada | Botões ativos em nível baixo: `KEY[0]` reinicia, `KEY[1]` inicia a inferência, `KEY[3:2]` não usados |
| `SW[9:0]` | entrada | Chaves: `SW[6:0]` escolhem a imagem (0 a 99), `SW[9:7]` não usados |
| `HEX0` a `HEX5` | saída `[6:0]` | Displays de 7 segmentos de ânodo comum, segmento aceso com nível baixo |
| `LEDR[9:0]` | saída | `LEDR[0]` índice inválido, `LEDR[1]` ocupado, `LEDR[2]` pronto, `LEDR[9:3]` em 0 |

O caminho de dados mantém as decisões de arquitetura do projeto (16 MACs, *output-stationary*, 50 MHz, INT8, sem HPS). As cinco entradas de conferência do `conv_datapath` (`chk_en`, `chk_map`, `chk_off`, `lg_chk_en` e `lg_chk_addr`) ficam presas em 0 no topo, porque o resultado observado na placa é a classe prevista e o contador de ciclos. As duas saídas de conferência (`chk_data` e `lg_chk_data`) são ligadas a sinais internos do topo e não têm uso: `chk_data` acompanha `ab_rd1` nas camadas densas, mesmo com `chk_en = 0` (`rtl/conv_datapath.sv:430-432,455`).

## Botões

Os quatro botões da DE10-Standard passam pelo circuito de *debounce* com gatilho Schmitt e geram nível baixo quando pressionados (TERASIC, 2018, seção 3.6.1).

- `KEY[0]` é o reinício: ligado diretamente ao `rst_n` ativo em nível baixo do topo e do caminho de dados. Ele zera o estado, o contador de ciclos, a classe e o LED de índice inválido.
- `KEY[1]` inicia a inferência. O sinal passa por dois flip-flops de sincronização no relógio de 50 MHz e a borda de descida (pressionar) é detectada uma única vez (`key1_fall = key1_prev & ~key1_sync[1]`). O topo só aceita início quando a borda sincronizada `key1_fall` coincide com o estado ocioso (`S_IDLE`). Um toque físico cuja borda sincronizada chega durante a cópia ou a inferência é ignorado; se a borda sincronizada só chega depois que o topo voltou a `S_IDLE` (por exemplo, um toque já no fim da inferência), ela inicia outra cópia. Em todos os casos vale um único `start` por toque: manter o botão pressionado durante toda a inferência não gera novo início depois do `done`, e soltar também não gera início espúrio.

## Chaves e imagens

As 100 imagens de `mem/test_images.mem` (78.400 bytes, ordem `[img][lin][col]`, 8 bits com sinal em complemento de dois) ficam numa memória no chip (`img_mem`) inicializada por `$readmemh`. O caminho do arquivo é o parâmetro `IMG_FILE`, com padrão `"mem/test_images.mem"`. O alvo `quartus/compilar.sh acelerador` copia `mem/test_images.mem` e `rtl/` (inclusive `rtl/init/`, com os pesos derivados de `mem/`) para dentro da pasta temporária do projeto. Assim, o caminho relativo `mem/test_images.mem` e os caminhos de `rtl/init/` usados por `rtl/param_mem.sv` apontam para os arquivos copiados a partir da pasta de compilação, sem mudar o RTL.

Ao receber um toque válido em `KEY[1]`, o topo escolhe a imagem pelas chaves `SW[6:0]`, lê os 784 bytes da memória de forma síncrona (um byte por ciclo, com registro da saída para permitir a inferência de blocos M10K) e grava cada byte no `act_buf` pela porta `img_we`/`img_addr`/`img_data` do caminho de dados. A cópia gasta 784 ciclos e acontece com o caminho de dados ocioso. Só depois vem o pulso `start`.

O índice de `SW[6:0]` vai de 0 a 99. Para índice de 100 a 127 o comportamento é definido: a inferência não inicia, o toque em `KEY[1]` acende `LEDR[0]`, o estado continua pronto e os displays e o contador preservam o resultado da última inferência. `LEDR[0]` apaga no próximo início válido ou no reinício. Acender o LED depende da borda do botão, e não apenas do valor das chaves.

## Contador de ciclos

O contador `ciclos` tem 32 bits. A definição é a mesma do `tb/tb_rede.sv`, que mediu 36.425 ciclos por imagem:

- zera na borda de subida de `CLOCK_50` em que o caminho de dados aceita o pulso `start` (`start = 1` com `run = 0`, a borda que leva `run` a 1);
- soma 1 em cada borda de subida seguinte em que `done` ainda vale 0, inclusive na borda que produz `done = 1` (o `done` sobe logo após a borda da última gravação de *logit*);
- a borda seguinte, que já amostra `done = 1`, encerra a contagem sem somar.

É o intervalo entre o aceite do `start` e o ciclo em que `done` sobe, como em `docs/caminho_dados.md`. Os 36.425 ciclos são 36.404 de leitura das cinco camadas mais 8 do fim da conv2, 1 da transição para a fc1 e 12 do fim da fc3 (2 de latência e 10 de gravação dos *logits*). A cópia dos 784 bytes da imagem para o `act_buf` é anterior ao pulso `start` e não entra na contagem. O valor 36.425 = 0x8E49 cabe nos 16 bits baixos exibidos nos displays; o registro interno continua com 32 bits.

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

Para 36.425 = 0x8E49 os padrões ativos em nível baixo são: 8 em `HEX3` = `0000000`, E em `HEX2` = `0000110`, 4 em `HEX1` = `0011001` e 9 em `HEX0` = `0010000`. Antes da primeira inferência os displays mostram classe 0 e contador 0000, porque o registro da classe e o contador são zerados no reinício. A classe registrada no `done` é a do maior *logit* (argmax com desempate pelo primeiro máximo), igual ao `pred_class` do caminho de dados.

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
- o contador interno igual a 36.425 e os quatro displays do contador (`HEX3` a `HEX0`) mais `HEX4` apagado;
- `LEDR[0] = 0`, `LEDR[1] = 0` e `LEDR[2] = 1`, mais a subida de `LEDR[1]` no início.

São 12 verificações por imagem (1.200 nas 100 imagens). Fora das imagens, o banco verifica: o estado depois do reinício (7 verificações); a imagem 0 com `KEY[1]` segurado durante toda a inferência, sem novo início enquanto pressionado e nem ao soltar (2); os índices inválidos 100 e 127, que não iniciam, acendem `LEDR[0]` e preservam displays e contador (22); e uma última execução válida da imagem 99 depois dos inválidos, que apaga `LEDR[0]` (12). Total: 1.243 verificações.

Os logs literais estão em `sim/logs/top_de10_ok.log` e `sim/logs/top_de10_bug.log`. Trecho do log correto:

```
Topo da DE10-Standard com as 100 imagens no chip:
  imagem pelas chaves SW[6:0] (0 a 99), inicio por KEY[1]
  contador esperado por imagem: 36425 = 0x8E49
  HEX3 esperado = 0000000 (8), HEX2 = 0000110 (E), HEX1 = 0011001 (4), HEX0 = 0010000 (9)

indice invalido (SW[6:0] = 100 e 127): nao inicia, LEDR[0] = 1,
  displays e contador preservados; inicio valido apaga LEDR[0]
botao segurado (imagem 0): um unico inicio por toque
Verificacoes: 1243 | Erros: 0
 *** TEST PASSED ***
Código de saída do vvp: 0
```

A falha injetada de propósito no próprio topo (`-DINJECT_BUG` só em `rtl/top_de10.sv`) apaga sempre o segmento g do decodificador de 7 segmentos. A classe, o contador e os LEDs ficam corretos, mas os padrões de `HEX5` e de `HEX3` a `HEX0` divergem nos dígitos que usam o segmento central (no contador, 8, E, 4 e 9 usam o g), e o banco reprova com `vvp` 1:

```
DIVERGENCIA: img 0: HEX3 = 1000000, esperado 0000000
DIVERGENCIA: img 0: HEX2 = 1000110, esperado 0000110
DIVERGENCIA: img 0: HEX1 = 1011001, esperado 0011001
DIVERGENCIA: img 0: HEX0 = 1010000, esperado 0010000
DIVERGENCIA: img 1: HEX5 = 1100100, esperado 0100100 (classe 2)
...
Verificacoes: 1243 | Erros: 478
 *** TEST FAILED (478 erros) ***
Código de saída do vvp: 1
```

Os 478 erros são todos de padrão de segmento: 412 dos quatro displays do contador nas 101 inferências e nos dois testes de índice inválido, mais 66 do display da classe. A classe interna, o contador e os LEDs continuam corretos em todas as imagens; o segmento g aparece apagado (bit 6 em 1) nos dígitos que deveriam acendê-lo.

Tempo de simulação do tempo simulado: 75.178.120 ns (75,18 ms, cerca de 3.758.906 ciclos de 20 ns no total, para as 101 inferências mais as cópias e os tempos de espera); nesta máquina o `make sim-top` gastou cerca de 8 min 12 s de tempo de execução. A memória das imagens e o caminho de dados são os mesmos na placa; este tempo em simulação não é o tempo de execução na placa.

## Como reproduzir

Da raiz do repositório:

```
make sim-top
make sim-top-bug
```

O alvo `sim-top` sai com código 0 e o log tem `Verificacoes: 1243 | Erros: 0` e `*** TEST PASSED ***`. O alvo `sim-top-bug` sai com código 0 no `make` somente quando o `vvp` sai com 1 e o log traz `*** TEST FAILED (N erros) ***` com N maior que zero; os logs ficam em `sim/logs/`. A simulação também pode ser rodada à mão:

```
./sim/run_top_sim.sh
./sim/run_top_sim.sh --bug
```

## Relação com as comportas do texto

A simulação do topo acrescenta evidência de implementação do topo da placa com contador de ciclos em simulação. A comporta do Cap. 4 de implementação e verificação funcional já estava aberta com a rede completa (M2.4). A comporta de recursos e temporização continua fechada: depende do projeto do Quartus com os pinos (parte 2) e dos relatórios de síntese e temporização que eu compilar e colar de volta. Nada deste topo foi sintetizado nem executado na placa; esses resultados seguem como não executados.

## Projeto do Quartus e compilação

O projeto ficou em `quartus/acelerador/` (`.qpf`, `.qsf` e `.sdc`), com os 67 pinos das portas do topo copiados do manual da DE10-Standard, tabelas 3-5 a 3-9: a tabela com pino, padrão de I/O, tabela e página de cada pino, a conferência das duas extrações do manual e o script `scripts/conferir_pinos_de10.py` estão em `docs/pinos_de10.md`. O `.sdc` tem o relógio `clk` de 20,000 ns em `CLOCK_50`, incerteza de 200 ps no setup e 100 ps no hold, e falsos caminhos justificados para botões, chaves, LEDs e displays.

O alvo `quartus/compilar.sh acelerador` copia `rtl/` (inclusive `rtl/init/`) e `mem/test_images.mem` para a pasta temporária ASCII do projeto, compila e devolve a saída para `quartus/acelerador/output_files/`, com o resumo de recursos (DSP, ALMs, registradores, blocos M10K, bits de memória e pinos) e de temporização (Fmax e folga de setup no modelo lento a 50 MHz). A chamada sem argumentos continua compilando apenas `mac_int8` e o arranjo de 16 MACs. Os comandos numerados para colar no terminal estão em `quartus/acelerador/README.md`, com a saída gravada em `entrada/AAAA-MM-DD-quartus-acelerador.txt`.

A compilação no Quartus do acelerador completo, que gera os relatórios de recursos e de temporização, e a análise de potência pelo Power Analyzer ainda não foram executadas: a compilação fica dependente de rodar `bash quartus/compilar.sh acelerador` na máquina com Quartus e colar a saída em `entrada/`. O script lê `acelerador.fit.summary` e `acelerador.sta.rpt` e não executa a análise de potência. A posição física do jumper JP3 na placa também fica para conferir (posição de fábrica: 2,5 V, tabela 3-13, p. 28); o `.qsf` usa `2.5 V` nas chaves por causa dessa posição.
