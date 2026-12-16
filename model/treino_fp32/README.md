# Repetição do treino em FP32

Os pesos FP32 de 06/11/2026 (`model/out/lenet5_fp32.pt`) e o script de treino `model/train_quant_lenet5.py` se perderam junto com o restante do repositório. Em 15/12/2026 o treino foi refeito nesta pasta, fora do repositório de trabalho, sem ler para gravar nem alterar `mem/` (17 de 17 hashes conferidos no fim). `mem/` continua sendo a fonte da verdade numérica e não muda.

Os scripts, os logs e o `replicas.json` ficam como foram executados, sem edição. O `README.md` é o documento permanente desta pasta.

## Arquivos

- `treino.py`: definição da LeNet-5 e laço de treino (FP32, PyTorch).
- `quant.py`: quantização pós-treinamento INT8 simétrica por tensor e inferência de valores inteiros simulada em PyTorch, como descrita em `mem/quant_params.json`. As convoluções e camadas densas operam em tensores `double` com valores inteiros e a requantização usa `int64`; a execução inteira em aritmética inteira é a da referência em C, `sw/lenet5_int8.c`.
- `compara.py`: leitura apenas para leitura de `mem/` e comparação de pesos e correlação.
- `replicas.py`: execução das dez sementes e dos seis ensaios de threads; grava os pesos em `modelos/` e `replicas.json` e imprime as linhas de resultado na saída padrão. `replicas.log` só é sobrescrito se a saída padrão for gravada sobre ele.
- `inicial.py`, `inicial.log`: correlação dos pesos iniciais (sem treino) com os pesos de `mem/`.
- `grade.sh`, `fino.py`, `grade.log`: grade de 77 combinações de threads e de biblioteca matemática em busca da perda da época 1 de 06/11/2026.
- `valida.py`, `valida.log`: conferência da inferência INT8 de `quant.py` com os pesos de `mem/`.
- `replicas.json`, `replicas.log`: resultado das 10 sementes (8 threads configuradas) e dos 6 ensaios da semente 0 com 1, 2, 4, 6, 12 e 16 threads.
- `modelos/s0_t8.pt` a `s9_t8.pt`: pesos FP32 das dez sementes, em `torch.save` (`state_dict`), e `modelos/SHA256SUMS`.
- `conferencia.log`: saída de `scripts/conferir_treino_fp32.py` (hashes, acurácias, ΔA, contas e conferências).
- `conferencia_fp32.log`: saída de `scripts/conferir_fp32_sem_torch.py` (inferência FP32 independente nas 10.000 imagens).

## Configuração

- PyTorch 2.15.0+cpu, NumPy 2.5.5, Python 3.14, Linux, Ryzen 7 5800H.
- MNIST público. A rede FP32 recebe o pixel dividido por 255 (`pixel / 255`), em 28 × 28. A rede do circuito recebe a entrada já quantizada: em `quant.py`, `q = round((pixel / 255) × 127)`, com escala de entrada `S_in = 1/127`, e a conv1 acrescenta 2 pixels de zeros em cada borda.
- `torch.set_num_threads(t)` configura o número de threads do PyTorch; não comprova quantos núcleos físicos foram usados.
- Configuração registrada em `model/out/results.json`: semente 0, 5 épocas, lote 64, taxa de aprendizado 0,001, 1.000 imagens de calibração.
- Os scripts leem o conjunto de dados por caminhos relativos `data/` (`train-images-idx3-ubyte.gz`, `train-labels-idx1-ubyte.gz`, `t10k-images-idx3-ubyte.gz`, `t10k-labels-idx1-ubyte.gz`) e são executados da raiz da pasta com o interpretador de `.venv/` (em `grade.sh`, `.venv/bin/python`). O conjunto de treino não está versionado.

## O que é registrado em `model/out/results.json`

O arquivo não foi alterado nesta repetição. Registra o treino de 06/11/2026: `acc_fp32` 99,06%, `acc_int8` 99,05%, `delta_pp` 0,01 p.p., `criterio_delta_max_pp` 1,0, `criterio_atendido` verdadeiro, `concordancia_pct` 99,97%, `n_params` 61.706, `bytes_fp32` 246.824, `bytes_int8` 62.414, `train_seconds` 86,04, `history` com perda e acurácia de teste das cinco épocas (perda da época 1 igual a 0,28479399446149667 e acurácia de teste 97,47%), `config` (semente, épocas, lote, taxa, calibração) e `torch_version` 2.15.0+cpu.

## O que foi deduzido e o que é escolha não confirmada

- **Deduzido por comparação com `mem/`:** otimizador Adam; `DataLoader` com `shuffle=True` e gerador próprio (`torch.Generator`) com a mesma semente; camadas criadas na ordem conv1, conv2, fc1, fc2, fc3.
- **Escolha não confirmada:** usar as 1.000 primeiras imagens de treino como conjunto de calibração da PTQ. O número de imagens (1.000) vem de `model/out/results.json`; a escolha das primeiras imagens é desta repetição e não há registro de como o treino de 06/11 as escolhia.

## Resultados das dez sementes

Plano fixado antes de rodar: sementes 0 a 9, 8 threads configuradas, todas relatadas. Em cada uma, a rede FP32 é comparada com a sua própria versão INT8.

| Semente | FP32 (%) | INT8 (%) | ΔA (p.p.) |
|---|--:|--:|--:|
| 0 | 99,01 | 99,01 | 0,00 |
| 1 | 98,88 | 98,87 | +0,01 |
| 2 | 98,68 | 98,68 | 0,00 |
| 3 | 98,79 | 98,79 | 0,00 |
| 4 | 98,69 | 98,71 | −0,02 |
| 5 | 98,35 | 98,35 | 0,00 |
| 6 | 98,74 | 98,75 | −0,01 |
| 7 | 99,06 | 99,06 | 0,00 |
| 8 | 98,98 | 98,98 | 0,00 |
| 9 | 98,95 | 98,94 | +0,01 |

Fonte: `replicas.json` e `replicas.log`.

Nas dez sementes, a acurácia FP32 ficou entre 98,35% e 99,06%, com média de 98,81%; a INT8, entre 98,35% e 99,06%, com média de 98,81%; e ΔA de −0,02 a +0,01 p.p., com média de −0,001 p.p. A semente 0 com 1, 2, 4, 6, 12 e 16 threads (fora das dez) deu FP32 entre 98,85% e 99,02%, com média de 98,95%; INT8 entre 98,87% e 99,04%, com média de 98,95%; e ΔA de −0,02 a +0,02 p.p., com média de −0,003 p.p.:

| Threads | FP32 (%) | INT8 (%) | ΔA (p.p.) |
|---|--:|--:|--:|
| 1 | 99,02 | 99,04 | −0,02 |
| 2 | 98,85 | 98,87 | −0,02 |
| 4 | 98,92 | 98,92 | 0,00 |
| 6 | 98,99 | 99,00 | −0,01 |
| 12 | 98,95 | 98,94 | +0,01 |
| 16 | 98,95 | 98,93 | +0,02 |

Fonte: `replicas.json` e `replicas.log`.

## Conferências registradas

- `modelos/SHA256SUMS`: 10 de 10 hashes OK com `sha256sum -c modelos/SHA256SUMS` executado em `model/treino_fp32/`.
- `inicial.log`: os pesos iniciais da semente 0 têm correlação de 0,406 a 0,833 com os pesos de `mem/`; nas outras 7 sementes testadas (1 a 5, 42 e 1234), o maior módulo é 0,099, ou seja, no máximo 0,10 em módulo.
- `replicas.log`: a semente 0 treinada tem correlação de 0,9412 a 0,9995 com `mem/`, conforme a camada. Os pesos INT8 não são idênticos aos de `mem/` (117 de 150 valores diferentes na conv1, 2.042 de 2.400 na conv2, 41.836 de 48.000 na fc1, 9.528 de 10.080 na fc2 e 831 de 840 na fc3).
- `grade.log`: 77 combinações de threads e de biblioteca matemática; nenhuma reproduz exatamente a perda da época 1 de 06/11/2026 (0,28479399446149667). A menor distância absoluta é 5,97 × 10⁻⁶ (0,28479996508161226 em `cbwr=COMPATIBLE`, `thr=4`). Hipótese, não isolada: arredondamento diferente entre o Windows do treino original e o Linux.
- `valida.log`: a inferência INT8 de `quant.py`, com os pesos de `mem/`, dá 9.905 acertos em 10.000 e 0 de 1.000 logits divergentes.
- A acurácia FP32 das dez sementes foi recalculada sem PyTorch por `scripts/conferir_fp32_sem_torch.py`: os dez valores conferem exatamente com `replicas.json` (`conferencia_fp32.log`). A acurácia INT8 das repetições não foi recalculada em separado porque depende da calibração com imagens de treino, que não estão em `data/`; ela vem só do registro da execução em `replicas.json`.

## Aviso sobre executar de novo

Rodar `replicas.py` de novo sobrescreve `replicas.json` e os arquivos de `modelos/`. O script imprime o resultado na saída padrão, e `replicas.log` só é sobrescrito se a saída padrão for gravada sobre ele. Se for necessário repetir, preservar primeiro esta pasta ou rodar em cópia separada.

## Como usar no texto

1. Rede do circuito (`mem/`): A_INT8 = 99,05% e A_FP32 não passa de 100%, logo ΔA ≤ 100 − 99,05 = 0,95 p.p., abaixo do limite de 1 p.p.; o critério f é atendido.
2. Método: a faixa das dez repetições (ΔA de −0,02 a +0,01 p.p.) entra como apoio, não como A_FP32 da rede do circuito.
3. Não subtrair a A_INT8 da rede do circuito da A_FP32 de uma repetição: são redes diferentes. A semente 7 também dá 99,06%, por coincidência; não é a rede original.
4. Os 99,06% de 06/11/2026 só aparecem como registro não reproduzido.
5. Limitações: os pesos FP32 originais não foram preservados; o resultado vale só para esta rede e para o MNIST; a escolha das 1.000 primeiras imagens de calibração não é confirmada.
