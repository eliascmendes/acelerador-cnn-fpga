# Referência em software (C) da inferência INT8

A referência em C executa a inferência da LeNet-5 só com inteiros, com a mesma aritmética do modelo de referência em Python. Os pesos são INT8, os vieses e o acumulador são INT32. A requantização usa `y = clamp((acc*M0 + 2^(shift-1)) >> shift, 0, 127)`, com produto em 64 bits e M0/shift lidos de `mem/quant_params.json`. O agrupamento por máximo usa janelas de 2 × 2. A camada fc3 produz dez pontuações inteiras (*logits*) por imagem. [Código da referência](lenet5_int8.c)

1. **Correção funcional.** Compara bit a bit os logits das 100 imagens de `mem/test_images.mem` com `mem/test_logits_int8.mem` e as predições com `mem/test_pred_int8.mem`. Imprime `APROVADO` ou `REPROVADO`.
2. **Latência em software.** Após o aquecimento, o programa cronometra 30 repetições do conjunto com `clock_gettime(CLOCK_MONOTONIC)`. Em cada repetição divide o tempo do lote por 100 para obter a latência por imagem. Imprime a média, o desvio-padrão amostral, o mínimo e o máximo dessas 30 latências.

## Estado

| Ambiente | Verificação | Evidência |
|---|---|---|
| PC, Windows, 06/11/2026 | APROVADO. Zero divergências em 1.000 logits e nas 100 predições. Média de 374,70 µs e desvio-padrão de 48,37 µs. | [Log de 06/11](logs/sw_pc.log) |
| PC, Linux, 02/12/2026 | Validação reproduzida. Zero divergências em 1.000 logits e nas 100 predições. Código de saída 0. | [Log do Linux com os tempos desta execução](logs/sw_pc_linux.log) |
| Compilação cruzada, 02/12/2026 | Executável ARM de 32 bits, EABI5, com convenção *hard-float* confirmada no cabeçalho ELF. | [Verificação do binário](../docs/referencia_sw.md) |
| Execução na DE10-Standard | **Não executado.** T_SW a medir no ARM Cortex-A9. | Aguardando `entrada/sw_arm.log`. |

Os tempos obtidos no PC servem apenas para conferência. O cálculo do ganho de desempenho exige T_SW medido no processador da placa e T_HW medido no acelerador.

## Compilar e validar no PC Linux

Execute na raiz do repositório.

```bash
cd ~/dev/TCC
make -C sw validar-pc
```

O alvo `pc` compila com `gcc -O2 -std=c11 -Wall -Wextra` e vincula a biblioteca matemática com `-lm`. O alvo `validar-pc` também executa `sw/lenet5_int8 mem 30` na raiz e salva a saída em `sw/logs/sw_pc_linux.log`. Os argumentos são o diretório dos dados e o número de repetições. O programa devolve 0 para APROVADO, 1 para REPROVADO e 2 em erro de leitura ou alocação. Para remover os dois executáveis, use `make -C sw clean`.

## Compilar para o Cortex-A9 e medir T_SW na placa

O alvo `arm` usa `arm-linux-gnueabihf-gcc` com as mesmas opções do PC e acrescenta `-mcpu=cortex-a9 -mfpu=vfpv3-d16 -mfloat-abi=hard -static`. A primeira opção seleciona o processador. As duas seguintes selecionam a unidade de ponto flutuante e o uso de seus registradores na passagem de argumentos. A ligação estática inclui as bibliotecas no executável, o que dispensa um carregador dinâmico e uma versão correspondente da biblioteca C no cartão SD.

Com a DE10-Standard inicializada pelo cartão SD Linux, com Bash e acesso por SSH, execute os blocos em ordem **no mesmo terminal do PC**. Digite o usuário e o endereço reais da placa quando solicitado.

1. Na raiz do repositório, compile e confira o executável. A última linha deve conter `Version5 EABI, hard-float ABI`.

   ```bash
   cd ~/dev/TCC
   make -C sw arm
   file sw/lenet5_int8_arm
   LC_ALL=C arm-linux-gnueabihf-readelf -h sw/lenet5_int8_arm | grep 'Flags:'
   ```

2. Ainda na raiz, crie um diretório novo na pasta pessoal da placa e copie os arquivos para ele.

   ```bash
   read -rp 'Usuário e endereço da placa (usuario@ip): ' placa
   pasta=$(ssh "$placa" 'cd ~ && mktemp -d tcc-medicao.XXXXXX') &&
     scp -r sw/lenet5_int8_arm sw/medir_arm.sh mem "${placa}:${pasta}/"
   ```

3. Execute a medição no diretório criado na placa. O script registra a identificação do Linux e do processador, a frequência informada antes da execução (quando disponível), a saída da referência e o código de retorno.

   ```bash
   ssh "$placa" "cd ~/$pasta && bash ./medir_arm.sh"
   ```

4. No PC, recupere o log, inclusive se o programa na placa tiver falhado. O bloco substitui e exibe `entrada/sw_arm.log` somente após a cópia completa. Se a transferência falhar, a medição anterior fica preservada e o bloco devolve o código do `scp`. Registre a mensagem de erro literal na tarefa.

   ```bash
   (
     cd ~/dev/TCC || exit 1
     temporario=$(mktemp entrada/.sw_arm.log.XXXXXX) || exit 1
     trap 'rm -f -- "$temporario"' EXIT
     scp "${placa}:${pasta}/sw_arm.log" "$temporario" &&
       mv -fT -- "$temporario" entrada/sw_arm.log &&
       cat entrada/sw_arm.log
   )
   ```

Para registrar T_SW, confira no log a arquitetura `arm`, o resultado `APROVADO`, zero divergências em 1.000 logits e nas 100 predições, 30 repetições e código de saída 0. A média e o desvio-padrão por inferência vêm desse mesmo log.
