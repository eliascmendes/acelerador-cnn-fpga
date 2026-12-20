# Controlador das convoluções (M2.3, passo 3)

O controlador gera, ciclo a ciclo, a sequência de leitura dos pesos e das ativações da conv1 e da conv2 na ordem adotada em 09/12/2026: **hipótese 2, grupos de 16 saídas alinhados à linha**. Ele não calcula nada: entrega os endereços e as habilitações das duas memórias já implementadas e os sinais de controle das 16 MACs. O módulo é `rtl/ctrl_conv.sv`, o banco de testes é `tb/tb_ctrl_conv.sv` e a verificação roda no Icarus Verilog 12 com `make sim-ctrl` e `make sim-ctrl-bug`.

O passo 3 cobre apenas o controle das convoluções. O caminho de dados, a requantização, o *pooling* e o controle das camadas densas são a M2.4, descritos em `docs/caminho_dados.md` (passos 1 a 4).

## Ordem adotada e contagem de ciclos

Cada grupo de 16 saídas fica dentro de uma linha do mapa de saída, com ⌈largura/16⌉ grupos por linha e as pistas que sobram desabilitadas. Nenhum grupo atravessa linha, então cada termo do kernel custa exatamente um ciclo de leitura.

| Camada | Grupos por linha | Grupos | Termos por grupo | Ciclos |
|---|---|---:|---:|---:|
| conv1 | ⌈28/16⌉ = 2 | 6 × 28 × 2 = 336 | 25 | 336 × 25 = 8.400 |
| conv2 | ⌈10/16⌉ = 1 | 16 × 10 × 1 = 160 | 150 | 160 × 150 = 24.000 |
| **Total** | | 496 | | **32.400** |

A 50 MHz (período de 20 ns), 32.400 ciclos são 648,00 µs. Este número é o das convoluções na ordem adotada: somado aos 4.004 ciclos das camadas densas, ele fecha os 36.404 ciclos (728,08 µs) que `docs/buffers_ativacao.md` registra como estimativa analítica da ordem, ao lado dos 28.154 ciclos do modelo base, que continuam como número de referência. É estimativa analítica, sem esperas de memória e sem síntese.

A conta das pistas confere com o mesmo documento: na conv1, o primeiro grupo de cada linha tem 16 saídas válidas (máscara `ffff`) e o segundo tem 12 (`0fff`); na conv2, o grupo único de cada linha tem 10 saídas válidas (`03ff`). São 336 grupos na conv1 (6 × 28 × 2) e 160 na conv2 (16 × 10 × 1), 496 no total. Cada grupo recebe um pulso de início (`mac_clr`) no primeiro termo e mantém `mac_en` em 1 nos 25 ou 150 termos.

## Interface

| Sinal | Largura | Direção | Significado |
|---|---:|---|---|
| `start` | 1 | entrada | pulso de 1 ciclo que inicia a sequência (ignorado com `busy = 1`) |
| `busy` | 1 | saída | 1 durante os 32.400 ciclos de leitura |
| `done` | 1 | saída | pulso de 1 ciclo no ciclo imediatamente seguinte ao último pedido, com `busy` já em 0 |
| `layer` | 3 | saída | código de camada de `param_mem`: 0 conv1, 1 conv2 |
| `addr_w` | 12 | saída | endereço do peso **relativo à camada** |
| `re_w` | 1 | saída | leitura de peso habilitada |
| `rd16_en` | 1 | saída | leitura de 16 ativações habilitada |
| `rd16_map` | 3 | saída | mapa de `act_buf`: 0 IMG, 1 POOL1 |
| `rd16_row` | 7 | saída | linha global da porta de 16 |
| `rd16_col` | 7 | saída | coluna inicial da faixa de 16 |
| `lane_mask` | 16 | saída | pista i ativa = a MAC i acumula uma saída válida |
| `mac_clr` | 1 | saída | inicia uma nova soma (primeiro termo do grupo) |
| `mac_en` | 1 | saída | acumula neste ciclo |

Nada da interface de `param_mem` ou de `act_buf` precisou mudar. O endereço relativo é o que `param_mem` já espera, com a base de cada camada somada dentro do módulo; a porta de 16 do `act_buf` já recebe mapa, linha e coluna nos formatos usados aqui.

### Endereço do peso

A ordem interna do filtro é `[in][kh][kw]`, a mesma de `mem/conv1_w.mem` e `mem/conv2_w.mem`, e o termo do produto escalar percorre exatamente essa ordem. O endereço relativo, porém, não é o índice do termo: cada canal de saída tem o seu próprio filtro, e o filtro do canal `c` começa em `c × K`, com K = 25 na conv1 e 150 na conv2, conforme a ordem `[out][in][kh][kw]` de `mem/` e a organização de `docs/memoria_parametros.md`. Assim, `addr_w = canal de saída × K + termo`, de 0 a 149 na conv1 e de 0 a 2.399 na conv2. No banco `conv_w` de `param_mem` o endereço absoluto é esse valor (conv1, base 0) ou 150 mais esse valor (conv2, base 150, somada dentro da ROM). O peso é único para as 16 MACs, porque as 16 saídas do grupo são do mesmo canal.

O testbench confere esse endereço por dois caminhos: contra o campo `addr_w` do rastro e contra uma referência independente que deriva o canal de saída e o termo apenas do índice do ciclo (1.400 ciclos por canal na conv1 e 1.500 na conv2). Ao fim, exige também, a partir das saídas observadas (`layer`, `addr_w` e `re_w`), que todos os 150 e todos os 2.400 endereços tenham sido pedidos, o que só acontece se a troca de filtro estiver correta.

### Leitura em `act_buf`

A porta de 16 serve 16 posições consecutivas de uma linha e a pista i lê a posição coluna + i. Com o termo t do kernel, o canal de entrada é ⌊t/25⌋, o deslocamento vertical é ky = ⌊(t mod 25)/5⌋ e o horizontal é kx = (t mod 5). Então:

- coluna inicial = borda esquerda do grupo + kx (0 ou 16 na conv1, 0 na conv2);
- linha global = canal de entrada × altura do mapa + linha de saída + ky, com altura 32 na conv1 (a visão com o preenchimento, que é feito pelo próprio `act_buf`) e 14 na conv2 (mapa `pool1`).

O RTL não divide `t` nem multiplica o canal pelo número de termos: o canal de entrada, `ky`, `kx` e o primeiro endereço do canal de saída são contadores que avançam junto com `t`, o que tira os divisores do caminho crítico (ver `docs/temporizacao.md`).

Na conv1, com o preenchimento por endereçamento do `act_buf`, a linha 0 da visão 32 × 32 é toda zero e não precisa de tratamento no controlador. Na conv2 há duas contas diferentes que não podem ser confundidas. A primeira é a da máscara: o grupo tem 10 saídas e a porta tem 16 pistas, então 6 pistas (16 − 10) ficam inativas em todo grupo, qualquer que seja o deslocamento horizontal. A segunda é a dos bytes válidos que a porta devolve: a linha do `pool1` tem 14 posições, e uma leitura que começa na coluna `kx` entrega 14 − `kx` posições válidas. Dessas, 10 são saídas do grupo; as 14 − `kx` − 10 = 4 − `kx` restantes são bytes válidos fora da linha de saída, que variam com o deslocamento horizontal: 4 com `kx = 0` até 0 com `kx = 4`. A máscara de 10 pistas descarta os dois casos, tanto as 6 pistas sem saída quanto os bytes válidos excedentes.

Essa leitura não muda o número de ciclos: continua sendo uma leitura por termo, e é o que `scripts/cronograma_saidas.py` conta.

## Alinhamento com a latência das memórias

O `param_mem` responde um ciclo depois do pedido e o `act_buf`, dois (o primeiro registra o endereço dos bancos e o segundo lê o bloco M10K), como `docs/memoria_parametros.md` e `docs/buffers_ativacao.md` descrevem. No ciclo do pedido, o controlador emite:

- o pedido: `layer`, `addr_w`, `re_w`, `rd16_map`, `rd16_row`, `rd16_col`, `rd16_en`;
- o comando das MACs: `lane_mask`, `mac_clr`, `mac_en`.

O que a simulação deste banco demonstra é a sequência dos 32.400 pedidos e a posição do pulso de fim. **`mac_clr`, `mac_en` e `lane_mask` são emitidos no ciclo do pedido**, e o ciclo do pulso não é um pedido. O alinhamento do lado dos dados é do caminho de dados (`rtl/conv_datapath.sv`, descrito em `docs/caminho_dados.md`), que atrasa o comando junto com os dados do pedido n:

| Ciclo | Caminho de dados |
|---|---|
| n+1 | o `param_mem` devolve o peso e o viés; o estágio `s0` leva o comando |
| n+2 | o `act_buf` devolve as 16 ativações; o peso e o viés ficam registrados; o estágio `s1` leva o comando |
| n+3 | os operandos das 16 MACs são registrados, com o comando do mesmo pedido |
| n+4 | as MACs acumularam o termo n |

Com um pedido por ciclo, esse atraso não exige ciclo de enchimento por grupo, que é a condição para que o controlador aqui verificado funcione sem mudança.

O pulso `done` ocupa exatamente um ciclo e sai no ciclo imediatamente seguinte ao último pedido, com `busy` já em 0; não há ciclo intermediário com os dois sinais em zero. O banco confere essa posição, a duração de um ciclo, a volta de `busy` a zero e as duas leituras desabilitadas no próprio pulso. A última acumulação da conv2 acontece três ciclos depois desse pulso e fica fora dos 32.400 ciclos de pedidos: o fim da inferência é marcado pelo caminho de dados, depois da requantização e do escoamento do *pooling*.

## Rastro de referência

`scripts/cronograma_saidas.py --exportar-h2 <arquivo>`, ou `make vetores-ctrl`, grava `sim/vetores/ctrl_conv_h2.mem`: uma palavra de 48 bits em 12 dígitos hexadecimais por ciclo, primeiro a conv1 (8.400 linhas) e depois a conv2 (24.000), com o cabeçalho documentando o formato.

| Bits | Campo |
|---|---|
| 47:45 | camada (0 conv1, 1 conv2) |
| 44:33 | `addr_w` relativo à camada |
| 32:30 | `rd16_map` (0 IMG, 1 POOL1) |
| 29:23 | `rd16_row` |
| 22:16 | `rd16_col` |
| 15:0 | máscara das pistas |

O arquivo fica fora de `mem/`, que não é alterado. A geração é a função `rastro_h2()` do script: ela usa a mesma `grupos_linha()` que monta os grupos do cronograma, mas percorre os grupos e os termos em laço próprio para escrever a camada, o canal de saída, a linha, a coluna e a máscara de cada ciclo; não chama `agenda()`, que é a função que produz o log. As duas contas compartilham a montagem dos grupos e o número total de ciclos, que o script confere contra 8.400 + 24.000 antes de gravar. Com a opção `--exportar-h2`, o script grava o arquivo e termina, sem imprimir o cronograma na saída padrão: a mensagem de criação vai para a saída de erro e `make cronograma` continua gerando `docs/logs/cronograma_saidas.log` idêntico ao anterior, conferido com `git diff --exit-code docs/logs/cronograma_saidas.log`.

## Verificação

```bash
make vetores-ctrl   # grava sim/vetores/ctrl_conv_h2.mem (32.400 linhas + cabeçalho)
make sim-ctrl       # RTL correto: TEST PASSED, 421.230 verificações, 0 erros, vvp retorna 0
make sim-ctrl-bug   # falha injetada: TEST FAILED, 4.200 erros, vvp retorna 1
make cronograma     # log idêntico ao anterior (git diff --exit-code sem saída)
```

Log do RTL correto, `sim/logs/ctrl_conv_ok.log`:

```text
 campo        | verificacoes | erros
 camada       |        32400 |     0
 addr_w       |        32400 |     0
 addr_ind     |        32400 |     0
 rd16_map     |        32400 |     0
 rd16_row     |        32400 |     0
 rd16_col     |        32400 |     0
 lane_mask    |        32400 |     0
 mac_clr      |        32400 |     0
 mac_en       |        32400 |     0
 re_w         |        32400 |     0
 rd16_en      |        32400 |     0
 busy         |        32400 |     0
 done         |        32400 |     0
 ciclos/fim   |           14 |     0
 repouso/cob. |           16 |     0
--------------------------------------------------------------
 ciclos emitidos: 32400 (conv1 8400 + conv2 24000)
Verificacoes: 421230 | Erros: 0
 *** TEST PASSED ***
Código de saída do vvp: 0
```

O total de 421.230 é 13 comparações em cada um dos 32.400 ciclos (421.200), mais 14 conferências de fecho e 16 de repouso e cobertura. As 13 comparações cobrem 12 saídas observadas: camada, `addr_w`, mapa, linha, coluna, máscara, `mac_clr`, `mac_en`, `re_w`, `rd16_en`, `busy` e `done`; o endereço do peso é conferido duas vezes, contra o rastro e contra a referência independente `addr_ind`. A amostragem é feita ciclo a ciclo desde o pulso de `start`, com o índice do ciclo como referência: uma queda de `busy` não impede a conferência dos demais campos nem trava o índice. Cada coluna do resumo imprime o número efetivamente comparado, não uma constante. As 14 de fecho são a posição do pulso (depois dos 32.400 pedidos), `busy` em 0 no pulso, as duas leituras e os comandos das MACs desabilitados no pulso, `done` e `busy` em 0 nos dois ciclos seguintes (quatro conferências), a volta a zero dos sinais de leitura e comando, o número total de ciclos e a subida de `done` dentro do limite de espera. As 16 restantes são 7 sinais em repouso, conferidos duas vezes antes do `start`, e a cobertura dos 150 e dos 2.400 pesos. O total de erros que decide o código de saída é a soma de todas as categorias, inclusive ciclos, fim, repouso e cobertura.

Log da falha injetada, `sim/logs/ctrl_conv_bug.log`, com `-DINJECT_BUG` deslocando em 1 a coluna do segundo grupo de cada linha da conv1:

```text
DIVERGENCIA ciclo 25 campo rd16_col: esperado 000000100fff, obtido 000000110fff
DIVERGENCIA ciclo 26 campo rd16_col: esperado 000200110fff, obtido 000200120fff
...
 rd16_col     |        32400 |  4200
--------------------------------------------------------------
 ciclos emitidos: 32400 (conv1 8400 + conv2 24000)
Verificacoes: 421230 | Erros: 4200
 *** TEST FAILED (4200 erros) ***
FATAL: tb/tb_ctrl_conv.sv:492: testbench detectou divergencia entre o controlador e o rastro
Código de saída do vvp: 1
```

Os 4.200 erros são 6 canais × 28 linhas × 1 grupo deslocado × 25 termos, isto é, todo o segundo grupo de cada linha da conv1, e ficam todos no campo `rd16_col`. Nenhum outro campo muda, o que mostra que a falha é de endereçamento e não do sequenciamento.

### Ensaios de reprovação do próprio banco

Cinco cópias locais do RTL, em `sim/build` e não versionadas, foram alteradas uma de cada vez para provar que o banco não aprova uma saída errada. Saídas literais do `vvp`:

```text
# done = X em uma amostra com busy = 1
DIVERGENCIA ciclo 5 campo done: esperado 0, obtido x
Verificacoes: 421230 | Erros: 1
 *** TEST FAILED (1 erros) ***

# re_w e rd16_en em 1 apenas no ciclo do pulso done
DIVERGENCIA: re_w = 1 no ciclo do pulso done
DIVERGENCIA: rd16_en = 1 no ciclo do pulso done
Verificacoes: 421230 | Erros: 2
 *** TEST FAILED (2 erros) ***

# addr_w fixo em 0: endereço e cobertura
DIVERGENCIA ciclo 1 campo addr_w: esperado 00020001ffff, obtido 00000001ffff
DIVERGENCIA ciclo 1 campo addr_ind: esperado 00020001ffff, obtido 00000001ffff
DIVERGENCIA: conv1 sem pedir todos os 150 pesos (149 ausentes)
DIVERGENCIA: conv2 sem pedir todos os 2400 pesos (2399 ausentes)
Verificacoes: 421230 | Erros: 64670
 *** TEST FAILED (64670 erros) ***

# busy fixo em 0
DIVERGENCIA ciclo 0 campo busy: esperado 000000000001, obtido 000000000000
DIVERGENCIA: conv1 sem pedir todos os 150 pesos (150 ausentes)
DIVERGENCIA: conv2 sem pedir todos os 2400 pesos (2400 ausentes)
Verificacoes: 421230 | Erros: 162498
 *** TEST FAILED (162498 erros) ***

# done fixo em 1 desde o reset
DIVERGENCIA: done subiu depois de 0 pedidos, esperado 32400
DIVERGENCIA: re_w = 1 no ciclo do pulso done
DIVERGENCIA: 0 ciclos emitidos, esperado 32400 (8400 + 24000)
Verificacoes: 30 | Erros: 17
 *** TEST FAILED (17 erros) ***
```

O `vvp` devolveu 1 nos cinco casos. O primeiro cobre o valor conhecido de `done` durante a leitura (a comparação com `!==` reprova `X` e `Z`); o segundo, as habilitações de leitura no próprio pulso; o terceiro, o endereço do peso e a cobertura medida nas saídas observadas, que fica incompleta com o endereço fixo; o quarto, a continuidade de `busy` e a cobertura; o quinto, a posição e a contagem do fim. O script que gera e roda os cinco ensaios é `sim/build/ensaios_ctrl.py`, fora do versionamento.

Sobre a posição do fim, medida com o estímulo do próprio banco e amostragem na borda de descida: o último pedido aparece em um ciclo e o pulso `done` exatamente um ciclo (20 ns) depois, independentemente da origem do tempo da simulação. O banco confere essa posição relativa e a duração de um ciclo, e não instantes absolutos.

## O que fica de fora

- Caminho de dados, requantização, *pooling* fundido e argmax (M2.4).
- Controle das camadas densas fc1, fc2 e fc3 (M2.4), que não usam a porta de 16.
- Os 4.004 ciclos das camadas densas: entram na estimativa de 36.404 ciclos, mas não nesta sequência.
- Síntese, Fmax, ocupação em M10K e medição de latência: não houve Quartus nesta etapa.
- Esperas reais de memória: a conta supõe uma leitura por ciclo, como o modelo de ciclos.

## O que isto permite descrever no TCC

- Capítulo 3, seção de arquitetura do acelerador: a ordem das saídas adotada e o controlador que a gera, com a contagem de 8.400 + 24.000 = 32.400 ciclos, agora descritos como **implementados e verificados em simulação**.
- Capítulo 4, seção de implementação e verificação funcional: a parte do controle das convoluções, com as 12 saídas conferidas nos 32.400 ciclos em 13 comparações (o endereço do peso é conferido contra o rastro e contra a referência independente) e a cobertura dos 2.550 endereços medida nas saídas observadas. Na etapa deste documento a comporta ainda estava fechada, porque exigia também o caminho de dados e a equivalência bit a bit nas 100 imagens (M2.4); com a rede completa e a equivalência nas 100 imagens documentadas em `docs/caminho_dados.md`, a seção está liberada.
