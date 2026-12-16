# Referência em software (C) da inferência INT8

A referência em C executa a inferência da LeNet-5 só com inteiros, com a mesma aritmética do modelo de referência em Python. Os pesos são INT8, os vieses e o acumulador são INT32. A requantização usa `y = clamp((acc*M0 + 2^(shift-1)) >> shift, 0, 127)`, com produto em 64 bits e M0/shift lidos de `mem/quant_params.json`. O agrupamento por máximo usa janelas de 2 × 2. A camada fc3 produz dez pontuações inteiras (*logits*) por imagem. [Código da referência](lenet5_int8.c)

1. **Correção funcional.** Compara bit a bit os logits das 100 imagens de `mem/test_images.mem` com `mem/test_logits_int8.mem` e as predições com `mem/test_pred_int8.mem`. Imprime `APROVADO` ou `REPROVADO`.
2. **Latência em software.** Após o aquecimento, o programa cronometra 30 repetições do conjunto com `clock_gettime(CLOCK_MONOTONIC)`. Em cada repetição divide o tempo do lote por 100 para obter a latência por imagem. Imprime a média, o desvio-padrão amostral, o mínimo e o máximo dessas 30 latências.

## Estado

| Ambiente | Verificação | Evidência |
|---|---|---|
| PC, Windows, 06/11/2026 | APROVADO. Zero divergências em 1.000 logits e nas 100 predições. Média de 374,70 µs e desvio-padrão de 48,37 µs. | [Log de 06/11](logs/sw_pc.log) |
| PC, Linux, 02/12/2026 | APROVADO. Zero divergências em 1.000 logits e nas 100 predições. Média de 292,25 µs e desvio-padrão de 4,18 µs. | [Log de 02/12](logs/sw_pc_linux_2026-12-02.log) |
| PC, Linux, 11/12/2026 | Validação reproduzida. Zero divergências em 1.000 logits e nas 100 predições. Código de saída 0. Média de 282,51 µs e desvio-padrão de 6,95 µs. | [Log de 11/12](logs/sw_pc_linux.log) |
| Compilação cruzada, 02/12/2026 | Executável ARM de 32 bits, EABI5, com convenção *hard-float* confirmada no cabeçalho ELF. | [Verificação do binário](../docs/referencia_sw.md) |
| Execução na DE10-Standard, 11/12/2026 | Quatro execuções aprovadas. Zero divergências em 1.000 logits e nas 100 predições, checksum 13454, código de saída 0. T_SW de 4.366,47 µs (média das 120 repetições), desvio combinado de 336,39 µs. | [Logs e resumo](logs/tsw_arm_resumo.log), [detalhes](../docs/medicao_tsw.md) |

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

A placa é alcançada por dois caminhos. O primeiro usa o cartão microSD e o console serial, que é o que o manual da DE10-Standard documenta para a imagem "Linux Console BSP" (TERASIC, 2018, seções 9.1 e 9.2). O segundo usa SSH e vale quando a placa estiver com rede configurada; o manual não descreve SSH para essa imagem. O bloco de comandos do console é o caminho sem rede e é o que deve ser usado na primeira medição.

Os passos que exigem privilégio de administrador aparecem com `sudo` explícito. Os demais rodam com o usuário comum. A montagem do cartão e a inclusão do usuário no grupo da porta serial são ações do dono da máquina.

### 1. Compilar e conferir o executável

Na raiz do repositório. A última linha de `file` deve conter `ARM, EABI5` e `statically linked`.

```bash
cd ~/dev/TCC
make -C sw arm
file sw/lenet5_int8_arm
LC_ALL=C arm-linux-gnueabihf-readelf -h sw/lenet5_int8_arm | grep 'Flags:'
```

### 2. Copiar os arquivos para o cartão microSD

O manual grava a imagem com o Win32 Disk Imager, no Windows, e não traz o procedimento equivalente para Linux (TERASIC, 2018, seção 9.1). A gravação da imagem fica fora deste roteiro, que começa com o cartão já gravado. A cópia abaixo usa o próprio cartão: não precisa de rede nem de SSH. Como a imagem é gravada no PC de qualquer forma, os arquivos entram na mesma sessão de montagem.

Identifique o dispositivo do cartão. A coluna `FSTYPE` mostra o sistema de arquivos de cada partição e a coluna `SIZE` confirma o cartão. O manual não declara o sistema de arquivos da imagem, então a partição e o tipo vêm do que o `lsblk` mostrar para este cartão.

```bash
cd ~/dev/TCC
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT
```

Nos comandos seguintes, `part` recebe a partição que contém a raiz Linux e `ponto` recebe o diretório de montagem, por exemplo `/dev/sdb2` e `/mnt/cartao`. O tamanho e o `FSTYPE` localizam o cartão, mas não distinguem a raiz da partição de boot: uma imagem de cartão costuma ter mais de uma partição. Por isso a partição escolhida é conferida pela presença da raiz antes de qualquer cópia. O bloco abaixo monta em somente leitura, exige os diretórios `etc` e `bin` e devolve erro se eles não estiverem lá.

```bash
cd ~/dev/TCC
part=/dev/sdb2
ponto=/mnt/cartao
(
  set -e
  if mountpoint -q "$ponto"; then
    echo "usando a montagem existente em $ponto"
  else
    sudo mkdir -p "$ponto"
    sudo mount -o ro "$part" "$ponto"
    trap 'sudo umount "$ponto"' EXIT
  fi
  test -d "$ponto/etc" && test -d "$ponto/bin" ||
    { echo "ERRO: $part não contém a raiz Linux (sem /etc e /bin)"; exit 1; }
  echo "raiz Linux confirmada em $part"
)
```

Corrija `part` e repita até a mensagem final aparecer. Só então rode a cópia, que também para no primeiro passo que falhar e desmonta apenas a montagem que ela mesma fez:

```bash
(
  set -e
  if mountpoint -q "$ponto"; then
    echo "usando a montagem existente em $ponto"
  else
    sudo mkdir -p "$ponto"
    sudo mount "$part" "$ponto"
    trap 'sudo umount "$ponto"' EXIT
  fi
  test -d "$ponto/etc" || { echo "ERRO: $ponto não é a raiz Linux"; exit 1; }
  sudo mkdir -p "$ponto/tcc-medicao"
  sudo cp sw/lenet5_int8_arm sw/medir_arm.sh "$ponto/tcc-medicao/"
  sudo cp -r mem "$ponto/tcc-medicao/"
  sudo chmod 755 "$ponto/tcc-medicao/medir_arm.sh" "$ponto/tcc-medicao/lenet5_int8_arm"
  sync
  ls -l "$ponto/tcc-medicao/"
)
```

O `ls -l` é a conferência antes de desmontar: devem aparecer `lenet5_int8_arm`, `medir_arm.sh` e o diretório `mem`, e os dois arquivos devem ficar com permissão de execução para o dono. Se o `FSTYPE` for de um sistema de arquivos que não guarda o bit de execução, como `vfat`, o `chmod` não tem efeito e o executável precisa ganhar a permissão depois, já na placa, no diretório copiado para `/tmp` (passo 4).

O diretório `tcc-medicao` fica na raiz da partição Linux, então na placa ele aparece como `/tcc-medicao`. A raiz não depende do diretório pessoal do usuário da imagem: os exemplos do capítulo 6 do manual usam `/home/root`, mas a tabela 9-1 não fixa um diretório de trabalho.

A transferência dos arquivos pelo próprio console serial não é necessária e não está documentada. A imagem precisa ser gravada no cartão no PC de qualquer forma, então a mesma montagem serve para os dois `cp`. Um envio por zmodem exigiria um receptor (`rz`) na imagem, que o manual não menciona; se for preciso conferir, o comando abaixo roda na placa e imprime os aplicativos do BusyBox.

```sh
busybox --list | grep -x -e rx -e rz
```

Se a área de trabalho já tiver montado o cartão, o bloco reconhece a montagem pelo `MOUNTPOINT` do `lsblk` e trabalha nela sem montar de novo. Nesse caso a cópia ainda pode exigir `sudo`, porque o dono dos arquivos no cartão é o root.

### Arquivos do serviço de inicialização no cartão

Os três arquivos de `sw/placa/` são os preservados do cartão de 11/12/2026, sem alteração de conteúdo. A cópia de `rodar-na-inicializacao.sh` corresponde à versão compatível com a 4ª execução; o conteúdo exato do script nas execuções 1 a 3 não está comprovado, e os logs de serviço dessas execuções mostram apenas o serviço esperando 60 s, executando `medir_arm.sh` e copiando o resultado para `sw_arm-N.log`, sem coleta de relógio:

- `sw/placa/tcc-medicao.service`: unidade systemd (`Type=oneshot`, `RemainAfterExit=yes`, `WantedBy=multi-user.target`) que dispara a medição uma vez por inicialização, instalada desde a preparação inicial do cartão. No cartão vai para `/etc/systemd/system/tcc-medicao.service`, com o link para `multi-user.target.wants/` para ser habilitada. Executa `/bin/sh /tcc-medicao/rodar-na-inicializacao.sh`.
- `sw/placa/rodar-na-inicializacao.sh`: script chamado pelo serviço, copiado para `/tcc-medicao/rodar-na-inicializacao.sh`. Espera 60 s depois da inicialização, grava o próprio registro em `execucao-N.log`, guarda o `sw_arm.log` anterior e executa `sh ./medir_arm.sh`; copia o resultado para `sw_arm-N.log`, chama `coletar-clock.sh` e sinaliza o fim pelo LED do HPS (aceso fixo se o código de saída foi 0; piscando rápido se não foi). O roteiro atual chama a coleta incondicionalmente e imprime `# clock coletado` mesmo se o script de coleta estiver ausente; a cópia preservada corresponde à 4ª execução, em que `coletar-clock.sh` e `freq_arm` já tinham sido acrescentados ao cartão.
- `sw/placa/coletar-clock.sh`: script chamado por `rodar-na-inicializacao.sh`, copiado para `/tcc-medicao/coletar-clock.sh`. Grava `clock-N.log` com `clk_summary`, `cpufreq`, `dmesg` filtrado, `/proc/cpuinfo` e a saída de `freq_arm`. Foi acrescentado ao cartão, junto com o binário `freq_arm` (compilado de `sw/freq_arm.c` e copiado para `/tcc-medicao/freq_arm`), antes da 4ª execução. Na preparação inicial, descrita no passo 2, esses dois arquivos não foram copiados. Só o log de serviço da execução 4 (`sw/logs/sw_arm_servico_exec4.log`) contém `# clock coletado`, e a coleta gerou o `clock-1.log`, copiado para `sw/logs/hps_clock.log`.

Para a coleta direta funcionar, é preciso também o binário `freq_arm` em `/tcc-medicao/freq_arm`; sem ele, o `coletar-clock.sh` registra o erro de execução nessa seção do `clock-N.log`. O `sw/freq_arm` não existe no repositório nem na cópia descrita no passo 2; a fonte é `sw/freq_arm.c`.

A cópia desses três arquivos para o cartão acompanha a dos demais: `tcc-medicao.service` para `/etc/systemd/system/`, com o link em `/etc/systemd/system/multi-user.target.wants/`, e os dois scripts para `/tcc-medicao/`, com permissão de execução. O `coletar-clock.sh` e o `freq_arm` entram só quando for feita a coleta de frequência.

### 3. Abrir o console serial

O console da HPS sai pela USB mini-B (J4), ligada ao conversor FT232R da placa, com 115200 baud, 8 bits de dados, sem paridade, 1 bit de parada e sem controle de fluxo (TERASIC, 2018, seções 3.7.3 e 9.2). O login é `root`, sem senha.

Conecte o cabo USB mini-B e confira o nome da porta no PC. O conversor FT232R cria um dispositivo `ttyUSB` (aqui `ttyUSB0` como exemplo).

```bash
ls -l /dev/ttyUSB*
```

O acesso à porta exige o grupo `dialout`. Verifique e, se a linha não aparecer, inclua o usuário no grupo e encerre a sessão para valer.

```bash
id -nG | tr ' ' '\n' | grep -x dialout
sudo usermod -aG dialout "$USER"
```

Nesta máquina não há `screen` nem `picocom` instalados. Instale um dos dois, com `sudo` explícito, antes de abrir o console.

```bash
sudo apt install picocom
```

Abra o console com `picocom` (para sair, `Ctrl-A` e depois `Ctrl-X`):

```bash
picocom -b 115200 /dev/ttyUSB0
```

A alternativa com `screen` é o comando `screen /dev/ttyUSB0 115200`; para sair, `Ctrl-A` e depois `K`. Ligue a placa com o cartão inserido. A mensagem de inicialização do kernel aparece no terminal e termina no convite de login; digite `root` e pressione Enter.

### 4. Executar a medição na placa

No console da placa, entre no diretório copiado e rode o script com `sh`. O script é compatível com POSIX `sh` e roda em BusyBox. Ele lê a identificação do Linux e do processador, a frequência informada antes da execução (quando o arquivo existe), a saída da referência e o código de retorno, e grava tudo em `sw_arm.log` ao lado de si mesmo. A variável `dir` guarda o diretório usado e é reaproveitada no passo 5.

```sh
dir=/tcc-medicao
cd "$dir"
sh ./medir_arm.sh
```

Se a partição estiver montada como somente leitura, ou se o sistema de arquivos do cartão não guardar o bit de execução, copie o diretório para `/tmp` e rode de lá. O log é gravado no mesmo diretório do script, ou seja, em `/tmp/tcc-medicao`.

```sh
cp -r /tcc-medicao /tmp/
dir=/tmp/tcc-medicao
cd "$dir"
chmod 755 lenet5_int8_arm medir_arm.sh
sh ./medir_arm.sh
```

### 5. Conferir e trazer o `sw_arm.log` para `sw/logs/`

As quatro execuções de 11/12/2026 estão em `sw/logs/sw_arm_exec1.log` a `sw/logs/sw_arm_exec4.log`. Para uma execução nova, use o próximo número livre, aqui `sw/logs/sw_arm_exec5.log`, e ajuste o número nos comandos abaixo.

O log fica em `$dir/sw_arm.log`, com o `$dir` do passo 4: `/tcc-medicao` quando a medição rodou direto do cartão, `/tmp/tcc-medicao` quando o diretório foi copiado para `/tmp`. Cada uma das duas formas de recuperação compara a origem com a cópia pela soma de verificação e pelo tamanho, para um arquivo de execução anterior não passar pela execução nova.

**Pelo console.** Serve nos dois casos, inclusive quando o `/tmp` da placa vai ser perdido no desligamento. No console, imprima a soma de verificação, o tamanho em bytes e o número de linhas e anote os três valores; a saída de `cksum` é `CRC` e número de bytes:

```sh
cd "$dir"
cksum sw_arm.log
wc -c sw_arm.log
wc -l sw_arm.log
```

Depois imprima o arquivo inteiro num comando separado, para a captura começar na primeira linha do log:

```sh
cat sw_arm.log
```

Selecione no terminal do PC da primeira à última linha do arquivo e cole em `sw/logs/sw_arm_exec5.log`. Confira a cópia ainda com a placa ligada:

```bash
cd ~/dev/TCC
wc -c sw/logs/sw_arm_exec5.log
wc -l sw/logs/sw_arm_exec5.log
cksum < sw/logs/sw_arm_exec5.log
head -3 sw/logs/sw_arm_exec5.log
```

O CRC e o número de bytes da cópia têm de coincidir com os anotados no console, e o número de linhas também. Se o `wc -l` da cópia for menor, a seleção perdeu o fim; se o `wc -c` ou o `cksum` não bater com o console, alguma linha se perdeu no início ou no meio, e o `head -3` mostra se a primeira linha do log está lá. Nesse caso imprima de novo e cole outra vez, com a placa ainda ligada.

A última linha do log tem de ser `# codigo de saida: 0` e o bloco de latência tem de trazer média, desvio-padrão, mínimo e máximo. Só depois de a conferência fechar desligue a placa com `poweroff`.

**Pelo cartão.** Quando o passo 4 rodou em `/tcc-medicao` e a partição pode ser montada no PC, o arquivo vem pela montagem. Desligue a placa e retire o cartão:

```sh
poweroff
```

Espere a mensagem de desligamento e o fim da alimentação. No PC, reinsira o cartão e repita o `lsblk`: o nome do dispositivo pode mudar de uma inserção para outra, então `part` recebe o nome que ele mostrar agora e `ponto` o diretório de montagem. A partição é a mesma identificada no passo 2, a raiz Linux, e não necessariamente a de mesmo número:

```bash
cd ~/dev/TCC
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT
part=/dev/sdb2
ponto=/mnt/cartao
(
  set -e
  montei=0
  cleanup() {
    rm -f sw/logs/.sw_arm_exec5.log.novo
    if [ "$montei" = 1 ]; then sudo umount "$ponto"; fi
    return 0
  }
  trap cleanup EXIT
  if mountpoint -q "$ponto"; then
    echo "usando a montagem existente em $ponto"
  else
    sudo mkdir -p "$ponto"
    sudo mount "$part" "$ponto"
    montei=1
  fi
  test -d "$ponto/etc" || { echo "ERRO: $part não é a raiz Linux"; exit 1; }
  test -f "$ponto/tcc-medicao/sw_arm.log" ||
    { echo "ERRO: $ponto/tcc-medicao/sw_arm.log não existe"; exit 1; }
  cp "$ponto/tcc-medicao/sw_arm.log" sw/logs/.sw_arm_exec5.log.novo
  origem=$(cksum < "$ponto/tcc-medicao/sw_arm.log")
  copia=$(cksum < sw/logs/.sw_arm_exec5.log.novo)
  test "$origem" = "$copia" || { echo "ERRO: a cópia difere da origem"; exit 1; }
  mv -f sw/logs/.sw_arm_exec5.log.novo sw/logs/sw_arm_exec5.log
  echo "copia conferida: $copia"
  head -3 sw/logs/sw_arm_exec5.log
  tail -5 sw/logs/sw_arm_exec5.log
)
```

O bloco só substitui `sw/logs/sw_arm_exec5.log` depois de conferir que a cópia tem a mesma soma de verificação e o mesmo tamanho da origem. O `head -3` mostra a primeira linha do log, para uma cópia vinda de outro arquivo não passar. Se a montagem, a leitura ou a conferência falharem, o arquivo anterior fica intacto, o temporário é apagado, a desmontagem roda apenas quando o bloco montou a partição, e o código de saída é o do passo que falhou. Registre a mensagem literal quando o bloco parar.

Para registrar T_SW, confira no log a arquitetura `arm`, o resultado `APROVADO`, zero divergências em 1.000 logits e nas 100 predições, 30 repetições, checksum 13454 e código de saída 0. A média e o desvio-padrão por inferência vêm desse mesmo log. Depois de reunir as quatro execuções, `python3 scripts/combina_tsw.py` confere os logs em `sw/logs/sw_arm_exec1.log` a `sw_arm_exec4.log` e grava o resumo em `sw/logs/tsw_arm_resumo.log`; o critério está em [docs/medicao_tsw.md](../docs/medicao_tsw.md).

### Alternativa por SSH, quando a placa tiver rede

Com a DE10-Standard inicializada pelo cartão SD Linux e com endereço de rede, o mesmo procedimento pode ser feito sem montar o cartão. O manual não documenta SSH para a imagem "Linux Console BSP", então este caminho depende de a placa estar com rede e com o serviço ativo. Digite o usuário e o endereço reais quando solicitado.

1. Compile e confira o executável, como no passo 1.

2. Ainda na raiz, crie um diretório novo na pasta pessoal da placa e copie os arquivos para ele.

   ```bash
   cd ~/dev/TCC
   read -rp 'Usuário e endereço da placa (usuario@ip): ' placa
   pasta=$(ssh "$placa" 'cd ~ && mktemp -d tcc-medicao.XXXXXX') &&
     scp -r sw/lenet5_int8_arm sw/medir_arm.sh mem "${placa}:${pasta}/"
   ```

3. Execute a medição no diretório criado na placa.

   ```bash
   ssh "$placa" "cd ~/$pasta && sh ./medir_arm.sh"
   ```

4. No PC, recupere o log, inclusive se o programa na placa tiver falhado. O bloco substitui e exibe `sw/logs/sw_arm_exec5.log` somente após a cópia completa. Se a transferência falhar, a medição anterior fica preservada e o bloco devolve o código do `scp`. Registre a mensagem de erro literal na tarefa.

   ```bash
   (
     cd ~/dev/TCC || exit 1
     temporario=$(mktemp sw/logs/.sw_arm_exec5.log.XXXXXX) || exit 1
     trap 'rm -f -- "$temporario"' EXIT
     scp "${placa}:${pasta}/sw_arm.log" "$temporario" &&
       mv -fT -- "$temporario" sw/logs/sw_arm_exec5.log &&
       cat sw/logs/sw_arm_exec5.log
   )
   ```

