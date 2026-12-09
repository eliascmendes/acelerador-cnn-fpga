# Especificação numérica da LeNet-5 INT8 para o acelerador

Base para a meta **M2.1** (especificação da arquitetura) e para o dimensionamento dos buffers da **M2.3**.

Fontes: a definição do modelo em [model/train_quant_lenet5.py](../model/train_quant_lenet5.py) (classe `LeNet5`) e os formatos e parâmetros de quantização em [mem/quant_params.json](../mem/quant_params.json). **Todos os números deste documento saem de** [scripts/contagem_ciclos.py](../scripts/contagem_ciclos.py). O comando abaixo confere se cada número do documento aparece na saída do script:

```
python scripts/contagem_ciclos.py --verificar docs/especificacao_numeros.md
```

## Premissas

- **Formatos**: pesos e ativações em INT8 (1 B); vieses em INT32 (4 B); logits da fc3 em INT32 (4 B), sem requantização.
- **Paralelismo**: 16 unidades MAC (`rtl/mac_int8.sv`) a **50 MHz**, cada uma fazendo 1 MAC por ciclo.
- **Mapeamento *output-stationary***: cada MAC acumula uma saída inteira (um pixel de um canal, ou um neurônio) ao longo dos K termos do produto escalar. As 16 MACs calculam um grupo de 16 saídas ao mesmo tempo.
- **Mapeamento base (a): grupos que não atravessam canal.** Nas convoluções, as 16 saídas de um grupo são do mesmo canal, então as 16 MACs recebem **o mesmo peso** a cada ciclo (1 peso por ciclo) e 16 ativações diferentes. Ciclos de convolução = C × ⌈HW/16⌉ × K. Nas camadas FC, as 16 MACs recebem a mesma entrada e 16 pesos diferentes, com ciclos = ⌈N/16⌉ × K.
- **Limite inferior (b): grupos que atravessam canal.** Ciclos = ⌈N_total/16⌉ × K. Fica mais rápido na conv2, mas os grupos de fronteira misturam dois canais e exigem a leitura de **até 2 pesos por ciclo**. Fica registrado só como limite.
- **Limite ideal**: ⌈MACs/16⌉ por camada, ou seja, uso de 100 % das MACs.
- **Sem esperas de memória**: os operandos chegam todo ciclo. Também não conto a latência de 1 ciclo da MAC por grupo; esse custo aparece separado nos totais.
- **Max-pooling**: feito em pipeline junto com a requantização, sem ciclos de MAC. Custa 3 comparações por saída (janela 2×2).
- **Viés**: somado na requantização ou carregado no acumulador; não gasta ciclo de MAC.

## Tabela por camada (mapeamento base (a))

| Camada | Entrada (C×H×W) | Saída (C×H×W) | K (termos/saída) | MACs | Pesos INT8 (B) | Vieses INT32 (B) | Ativação de saída (B) | Ciclos (a) | Tempo (a) @ 50 MHz | Uso das MACs (a) |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| conv1 5×5, pad 2 | 1×28×28 | 6×28×28 | 25 | 117 600 | 150 | 24 | 4 704 | 7 350 | 147,00 µs | 100,00 % |
| pool1 2×2 | 6×28×28 | 6×14×14 | n/a | 0 | 0 | 0 | 1 176 | 0 | 0 | n/a |
| conv2 5×5 | 6×14×14 | 16×10×10 | 150 | 240 000 | 2 400 | 64 | 1 600 | 16 800 | 336,00 µs | 89,29 % |
| pool2 2×2 | 16×10×10 | 16×5×5 | n/a | 0 | 0 | 0 | 400 | 0 | 0 | n/a |
| fc1 | 400 | 120 | 400 | 48 000 | 48 000 | 480 | 120 | 3 200 | 64,00 µs | 93,75 % |
| fc2 | 120 | 84 | 120 | 10 080 | 10 080 | 336 | 84 | 720 | 14,40 µs | 87,50 % |
| fc3 | 84 | 10 | 84 | 840 | 840 | 40 | 40 (INT32) | 84 | 1,68 µs | 62,50 % |
| **Total** | | | | **416 520** | **61 470** | **944** | | **28 154** | **563,08 µs** | **92,46 %** |

A entrada da rede é a imagem 28×28 em INT8 (784 B). O padding de 2 da conv1 é feito no endereçamento, preenchendo com zeros, e não ocupa memória.

### Como os grupos se formam em (a)

| Camada | Saídas por canal (ou total) | Grupos por canal | Saídas no último grupo | Ciclos |
|---|---:|---:|---:|---|
| conv1 | 784 | 49 | 16 | 6 × 49 × 25 = 7 350 |
| conv2 | 100 | 7 | 4 | 16 × 7 × 150 = 16 800 |
| fc1 | 120 | 8 | 8 | 8 × 400 = 3 200 |
| fc2 | 84 | 6 | 4 | 6 × 120 = 720 |
| fc3 | 10 | 1 | 10 | 1 × 84 = 84 |

- O canal da conv1 tem 784 saídas, que é múltiplo de 16. Por isso os 49 grupos de cada canal são completos e a conv1 usa 100,00 % das MACs.
- O canal da conv2 tem 100 saídas, que **não** é múltiplo de 16. Cada canal ocupa 7 grupos, e o último tem só 4 saídas. Por isso a conv2 cai para 89,29 % e gasta 16 800 ciclos, contra 15 000 no limite ideal.
- Nas camadas FC, 120, 84 e 10 também não são múltiplos de 16, e o último grupo fica incompleto.

## Comparação dos mapeamentos

| Camada | Ciclos (a) | Ciclos (b) | Tempo (b) | Uso (b) | Ideal ⌈MACs/16⌉ |
|---|---:|---:|---:|---:|---:|
| conv1 | 7 350 | 7 350 | 147,00 µs | 100,00 % | 7 350 |
| conv2 | 16 800 | 15 000 | 300,00 µs | 100,00 % | 15 000 |
| fc1 | 3 200 | 3 200 | 64,00 µs | 93,75 % | 3 000 |
| fc2 | 720 | 720 | 14,40 µs | 87,50 % | 630 |
| fc3 | 84 | 84 | 1,68 µs | 62,50 % | 53 |
| **Total** | **28 154** | **26 354** | **527,08 µs** | **98,78 %** | **26 033** |

- A diferença entre (a) e (b) é de 1 800 ciclos (6,83 % sobre (b)), toda na conv2.
- Em (b), 12 de 100 grupos da conv2 misturam canais e precisam de 2 pesos distintos no mesmo ciclo. Na conv1, nenhum dos 294 grupos mistura canais.
- O limite ideal é de 26 033 ciclos (520,66 µs).

## Pooling fundido

Com o pooling fundido, cada grupo de 16 saídas reúne 4 janelas 2×2 completas:
- conv1: 196 janelas por canal, 49 grupos por canal, 6 × 49 × 25 = 7 350 ciclos;
- conv2: 25 janelas por canal, 7 grupos por canal, 16 × 7 × 150 = 16 800 ciclos.

Total: 28 154 ciclos, igual a (a). **Os ciclos não mudam.** A fusão não custa desempenho; ela só economiza memória de ativação (ver abaixo).

## Totais por inferência

| Métrica | (a) base, 1 peso por ciclo | (b) limite inferior, até 2 pesos por ciclo |
|---|---:|---:|
| **Ciclos** | **28 154** | 26 354 |
| **Latência @ 50 MHz** | **563,08 µs** | 527,08 µs |
| Uso médio das 16 MACs | 92,46 % | 98,78 % |
| Desempenho (1 MAC = 2 operações) | 1,48 GOPS | 1,58 GOPS |
| Vazão | 1 776 inferências/s | 1 897 inferências/s |
| Grupos de 16 saídas | 421 | 409 |
| Com +1 ciclo de latência da MAC por grupo | 28 575 ciclos = 571,50 µs | 26 763 ciclos = 535,26 µs |

O pico teórico é de 1,60 GOPS (16 MACs × 2 operações × 50 MHz).

Participação de cada camada nos ciclos de (a): conv1 26,11 %, conv2 59,67 %, fc1 11,37 %, fc2 2,56 %, fc3 0,30 %. As convoluções limitam a velocidade. As camadas FC limitam a memória: guardam 95,85 % dos pesos (58 920 de 61 470 B).

## Memória

| Item | Bytes | KiB |
|---|---:|---:|
| Pesos INT8 | 61 470 | 60,03 |
| Vieses INT32 | 944 | 0,92 |
| **Parâmetros (pesos + vieses)** | **62 414** | **60,95** |
| Todos os mapas de ativação (entrada 784, conv1 4 704, pool1 1 176, conv2 1 600, pool2 400, fc1 120, fc2 84 em INT8 e logits 40 em INT32) | 8 908 | 8,70 |
| **Total (parâmetros + todas as ativações)** | **71 322** | **69,65** |

Dimensionamento dos buffers de ativação (M2.3):

- **Sem fusão** conv + pool, o pico acontece no pool1: ele lê a saída da conv1 (4 704 B) e grava a sua (1 176 B), que precisam existir ao mesmo tempo. São **5 880 B (5,74 KiB)**. Para comparação, a conv1 em si precisa de 5 488 B e a conv2 de 2 776 B.
- **Com o pooling fundido**, os mapas de saída da conv1 e da conv2 nunca são gravados. O total de ativações cai para **2 604 B (2,54 KiB)**, e o pico vira conv1+pool1, com 784 + 1 176 = **1 960 B (1,91 KiB)**.

## Banda de memória exigida por ciclo

Condição para valer a premissa "sem esperas":

| Caso | Operandos por ciclo | Bits por ciclo |
|---|---|---:|
| (a) convolução | 1 peso + 16 ativações | 136 |
| (a) FC | 16 pesos + 1 ativação | 136 |
| (b) convolução, grupo de fronteira | 2 pesos + 16 ativações | 144 |

- Em (a), o banco que muda a cada MAC precisa ter 16 × 8 = 128 bits de largura: o de ativações nas convoluções e o de pesos nas FC. O outro operando é **um único valor de 8 bits**, entregue igual às 16 MACs.
- Em (b), os grupos de fronteira da conv2 precisariam de uma segunda porta de leitura de pesos ou de um ciclo extra. Por isso (b) fica só como limite inferior.

## Operações fora das MACs

- Requantização (multiplicação 32×31 bits, shift e clamp): 1 por saída, ou seja, 4 704 + 1 600 + 120 + 84 = 6 508. Em pipeline, ela trabalha enquanto as MACs calculam o próximo grupo.
- Comparações de max-pooling: 3 528 (pool1) + 1 200 (pool2) = 4 728.

## Parâmetros de quantização (de `mem/quant_params.json`)

| Camada | s_w | s_out | M = s_in·s_w/s_out | M0 | shift |
|---|---:|---:|---:|---:|---:|
| conv1 | 0,0039008 | 0,0205811 | 0,0014924 | 1 640 912 633 | 40 |
| conv2 | 0,0031740 | 0,0542555 | 0,0012040 | 1 323 818 692 | 40 |
| fc1 | 0,0038368 | 0,1118688 | 0,0018608 | 2 045 994 442 | 40 |
| fc2 | 0,0029534 | 0,2006472 | 0,0016467 | 1 810 515 054 | 40 |
| fc3 | 0,0026202 | n/a (logits INT32) | n/a | n/a | n/a |

As quatro camadas requantizadas têm M entre 2⁻¹⁰ e 2⁻⁹, por isso o shift é o mesmo (40). Isso permite um shifter fixo no hardware, desde que esse fato seja conferido toda vez que o modelo for retreinado (o script faz essa checagem).
