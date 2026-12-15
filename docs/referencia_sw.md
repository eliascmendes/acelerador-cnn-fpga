# Verificação da referência em C no Linux

Em 02/12/2026, `make -C sw validar-pc` comparou as saídas da referência em C com os vetores exportados pelo modelo em Python. As 100 imagens têm dez pontuações finais cada, num total de 100 × 10 = 1.000 logits. Todos coincidiram bit a bit e as 100 classes previstas coincidiram. O executável retornou 0. [Log da validação no PC, 02/12/2026](../sw/logs/sw_pc_linux_2026-12-02.log)

O ensaio foi repetido em 11/12/2026, com o mesmo resultado funcional e os tempos do novo log (média de 282,51 µs e desvio-padrão de 6,95 µs). [Log da validação no PC, 11/12/2026](../sw/logs/sw_pc_linux.log)

O alvo `make -C sw arm` compilou o mesmo fonte para a DE10-Standard com GCC 15.2.0. Na raiz do repositório, a inspeção do executável produziu as linhas abaixo. A primeira identifica o formato e a ligação estática. A segunda confirma a convenção de passagem de argumentos em registradores de ponto flutuante.

```text
$ file sw/lenet5_int8_arm
sw/lenet5_int8_arm: ELF 32-bit LSB executable, ARM, EABI5 version 1 (GNU/Linux), statically linked, BuildID[sha1]=9571dde066c26a1da0008cb637f6dfb15cbe75e6, for GNU/Linux 3.2.0, not stripped
$ LC_ALL=C arm-linux-gnueabihf-readelf -h sw/lenet5_int8_arm | grep 'Flags:'
  Flags:                             0x5000400, Version5 EABI, hard-float ABI
```

O capítulo 3 relata a reprodução da referência em C no Linux e a compilação cruzada. A execução na placa foi feita em 11/12/2026, em quatro execuções de 30 repetições, todas aprovadas (zero divergências em 1.000 logits e nas 100 predições, código de saída 0). O T_SW é a média das 120 repetições, 4.366,47 µs, com desvio-padrão combinado de 336,39 µs. [Medição de T_SW no Cortex-A9](medicao_tsw.md) e [resumo combinado](../sw/logs/tsw_arm_resumo.log). A seção de latência e ganho do capítulo 4 depende ainda da medição de T_HW pelo contador de ciclos do acelerador. O procedimento de cópia dos dados, das 30 repetições e de coleta do log está em [sw/README.md](../sw/README.md#compilar-para-o-cortex-a9-e-medir-t_sw-na-placa).

## Acurácia INT8 nas 10.000 imagens do MNIST

O conjunto de teste público do MNIST foi baixado para `data/` a partir de `https://storage.googleapis.com/cvdf-datasets/mnist/t10k-images-idx3-ubyte.gz` e `https://storage.googleapis.com/cvdf-datasets/mnist/t10k-labels-idx1-ubyte.gz`, com os `sha256sum` `8d422c7b0a1c1c79245a5bcf07fe86e33eeafee792b84584aec276f5a2dbc4e6` (imagens) e `f7ae60f92e00ec6debd23a6088c31dbd2371eca3ffa0defaefb259924204aec6` (rótulos). `data/` está no `.gitignore` e não entra no repositório.

`scripts/mnist_para_mem.py`, em Python 3 com a biblioteca padrão, converte as 10.000 imagens pela regra de `mem/quant_params.json`: o pixel `p` de 0 a 255 é levado a `x = p/255` e depois a `round(x × 127)`, em complemento de dois. Não há casos de arredondamento em empate, pois `2 × 127 × p` é par e `255 × (2k + 1)` é ímpar. O script grava `data/test_images_10000.mem` e `data/test_labels_10000.mem` no formato de `mem/test_*.mem` (um valor hexadecimal por linha, imagens na ordem `[img][linha][coluna]`, rótulos em hexadecimal) e confere, antes de gravar, que as 100 imagens e os 100 rótulos de `mem/` reaparecem iguais bit a bit. Eles correspondem aos índices 0 a 99 do conjunto de teste.

A referência em C ganhou a opção `--acuracia ARQ_IMAGENS ARQ_ROTULOS N`, que roda a inferência inteira em N imagens e compara a classe prevista com o rótulo, sem alterar a validação padrão. `make -C sw acuracia` compila, converte, confere e executa:

```text
$ make -C sw acuracia
acuracia INT8 no conjunto de imagens de teste:
  imagens: 10000
  acertos: 9905
  erros: 95
  acuracia: 99.05% (9905 de 10000)
```

Foram 9.905 acertos em 10.000 imagens, ou 99,05%. O valor coincide com os 99,05% registrados em `model/out/results.json` de 06/11. O ΔA não foi calculado, porque a A_FP32 não pode ser reproduzida sem os pesos FP32 (pendência 7). [Log da acurácia INT8](../sw/logs/acuracia_int8_10000.log)
