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

O capítulo 3 já pode relatar a reprodução da referência em C no Linux e a compilação cruzada. Execução na placa: **não executado**. A seção de latência e ganho do capítulo 4 depende da medição de T_SW no Cortex-A9 e da medição de T_HW pelo contador de ciclos do acelerador. O procedimento inclui a cópia dos dados, as 30 repetições e a devolução de `entrada/sw_arm.log`. [Procedimento de medição na placa](../sw/README.md#compilar-para-o-cortex-a9-e-medir-t_sw-na-placa)
