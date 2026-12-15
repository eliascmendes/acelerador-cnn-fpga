# DE10-Standard: o que o manual registra e o que interessa ao projeto

Notas de leitura do *DE10-Standard User Manual* (TERASIC, 2018), revisão de 20/03/2018, 134 páginas. O PDF fica fora do repositório, em `~/Downloads/DE10-Standard_User_manual.pdf`. Este arquivo reúne só o que o manual afirma, com a seção de origem, e serve de base para a atribuição de pinos da síntese, para os testes de placa e para a medição de T_SW no processador.

## 1. Dispositivo

O manual identifica a placa como DE10-Standard, com o dispositivo Intel Cyclone V SE `5CSXFC6D6F31C6N`, que reúne a FPGA e um HPS com ARM Cortex-A9 (TERASIC, 2018, seções 2.1 e 2.2). A figura 3-4 do manual, que mostra a detecção do dispositivo no programador, usa o nome `5CSXFC6D6`. Os projetos do repositório declaram o mesmo dispositivo sem o `N`: `quartus/mac_int8.qsf` e `quartus/estimativa/mac_array16.qsf` trazem `set_global_assignment -name DEVICE 5CSXFC6D6F31C6`. O sufixo `N` designa a embalagem sem chumbo (Pb-free) na nomenclatura do fabricante, informação de catálogo que o manual não discute; o dispositivo escolhido no Quartus é `5CSXFC6D6F31C6`.

## 2. Chaves MSEL (SW10) e modo de configuração

As chaves MSEL[4:0] ficam no DIP switch SW10 da placa e escolhem de onde a FPGA é configurada ao ligar (TERASIC, 2018, seção 3.1). A tabela 3-1 associa cada posição física do SW10 a um pino MSEL: SW10.1 é MSEL0, SW10.2 é MSEL1, SW10.3 é MSEL2, SW10.4 é MSEL3 e SW10.5 é MSEL4. A chave ligada (`ON`) grava `0` e a desligada (`OFF`) grava `1`. A coluna de padrão de fábrica da tabela 3-1 dá, na ordem física de SW10.1 a SW10.5, `1 0 0 1 0`, e a figura 3-1 mostra essa posição como o modo AS, que é o padrão da placa.

A tabela 3-2 e a seção 8.1 usam a notação MSEL[4:0], com MSEL4 como bit mais significativo:

| MSEL[4:0] | Esquema | Descrição |
|---|---|---|
| 10010 | AS | FPGA configurada a partir da EPCS (padrão de fábrica) |
| 01010 | FPPx32 | FPGA configurada pelo software do HPS, a partir do Linux |

Duas observações de leitura. A primeira é que a tabela 3-1 trabalha na ordem física das chaves, enquanto a tabela 3-2 trabalha na ordem MSEL[4:0]. Lida nessa segunda ordem, a sequência física `1 0 0 1 0` do padrão AS fica `01001`, porque MSEL4 é SW10.5 (`0`), MSEL3 é SW10.4 (`1`), MSEL2 é SW10.3 (`0`), MSEL1 é SW10.2 (`0`) e MSEL0 é SW10.1 (`1`). A tabela 3-2 e a seção 8.1 imprimem `10010` para o mesmo modo, de modo que a notação MSEL[4:0] não corresponde, termo a termo, à ordem física da tabela 3-1. O manual não comenta a divergência; a posição física a usar é a que a figura 3-1 mostra, e não uma posição deduzida da tabela 3-2.

A segunda é que, para reconfigurar a FPGA a partir de um programa que roda no Linux, a seção 3.1 e a tabela 3-2 pedem o esquema FPPx32, MSEL[4:0] = `01010`, antes do início da programação. Para a medição no console, a tabela 9-1 traz `Ignore` no campo MSEL[4:0]: a imagem "Linux Console BSP" inicializa com qualquer posição das chaves.

## 3. Gravação da FPGA: JTAG e AS

O manual descreve dois métodos de programação (TERASIC, 2018, seção 3.2).

- **JTAG**: o fluxo de configuração é enviado direto para a FPGA e permanece enquanto houver alimentação; desligar a placa apaga a configuração. O cabo é o USB-Blaster II da própria placa e a cadeia JTAG contém a FPGA e o HPS.
- **AS (*Active Serial*)**: o fluxo é gravado na memória de configuração serial EPCS128, que mantém o conteúdo sem alimentação; ao ligar, a FPGA é configurada a partir dela.

O capítulo 8 do manual trata da gravação permanente: conversão do arquivo `.sof` em `.jic` (8.2), gravação do `.jic` na EPCS (8.3) e apagamento da EPCS (8.4), com MSEL[4:0] em `10010` no início do procedimento, na notação do manual.

## 4. Relógios

A seção 3.5 do manual e a tabela 3-5 dão a atribuição dos relógios de entrada:

| Sinal | Pino | Descrição | Padrão de I/O |
|---|---|---|---|
| `CLOCK_50` | PIN_AF14 | entrada de relógio de 50 MHz | 3,3 V |
| `CLOCK2_50` | PIN_AA16 | entrada de relógio de 50 MHz | 3,3 V |
| `CLOCK3_50` | PIN_Y26 | entrada de relógio de 50 MHz | 3,3 V |
| `CLOCK4_50` | PIN_K14 | entrada de relógio de 50 MHz | 3,3 V |
| `HPS_CLOCK1_25` | PIN_D25 | entrada de relógio de 25 MHz | 3,3 V |
| `HPS_CLOCK2_25` | PIN_F25 | entrada de relógio de 25 MHz | 3,3 V |

Fonte: TERASIC (2018), tabela 3-5.

O acelerador é projetado para 50 MHz, então `CLOCK_50` em `PIN_AF14` é a atribuição natural da síntese. Os outros três relógios de 50 MHz existem como alternativa de roteamento e de uso simultâneo, caso a atribuição de pinos precise mudar.

## 5. Pinos de teste

O manual lista todos os pinos dos periféricos de usuário nas tabelas 3-6 (chaves), 3-7 (botões), 3-8 (LEDs) e 3-9 (displays de sete segmentos). O primeiro elemento de cada grupo, que basta para os testes do acelerador:

| Sinal | Pino | Descrição | Padrão de I/O |
|---|---|---|---|
| `LEDR[0]` | PIN_AA24 | LED de usuário | 3,3 V |
| `KEY[0]` | PIN_AJ4 | botão de usuário | 3,3 V |
| `SW[0]` | PIN_AB30 | chave deslizante | depende de JP3 |
| `HEX0[0]` | PIN_W17 | segmento 0 do display 0 | 3,3 V |

Fonte: TERASIC (2018), tabelas 3-6 a 3-9.

Dois detalhes do manual importam ao uso desses pinos. Os quatro botões de usuário ligados à FPGA passam por um circuito de *debounce* com gatilho Schmitt e geram nível baixo quando pressionados, por isso podem servir como entrada de reset (TERASIC, 2018, seção 3.6.1). Os displays de sete segmentos são de ânodo comum: o segmento acende com nível baixo na saída da FPGA (seção 3.6.2).

## 6. Ligação entre HPS e FPGA: pontes AXI e GHRD

A HPS e a lógica da FPGA se comunicam por pontes AXI. O sistema é montado no Qsys com o componente HPS, e o HPS acessa os componentes cujas portas escravas mapeadas em memória estão ligadas à sua porta mestre AXI (TERASIC, 2018, seção 7.3). O manual nomeia três pontes:

- FPGA-to-HPS, que permite a um mestre implementado na FPGA acessar os escravos da HPS;
- HPS-to-FPGA, comandada pelo comutador principal de nível 3 (L3) da interconexão interna da HPS;
- Lightweight HPS-to-FPGA, comandada pelo comutador de periféricos escravos de L3 da mesma interconexão.

Os dois comutadores L3 são internos à interconexão da HPS, e não chaves da placa (TERASIC, 2018, seção 7.3).

O projeto de referência GHRD (*Golden Hardware Reference Design*) fica em `Demonstration/SoC_FPGA/DE10_Standard_GHRD` no CD da placa e já contém o HPS no Qsys, quatro botões, dez chaves, dez LEDs, 64 KiB de memória interna, pontes JTAG-Avalon e captura de interrupções (TERASIC, 2018, seção 7.4). Segundo a mesma seção, a visão da MPU sobre os periféricos implementados na FPGA começa no endereço base `0xFF20_0000` da ponte *lightweight*, com o deslocamento definido no Qsys.

O HPS permanece, neste trabalho, apenas como referência em software: a medição de T_SW roda no Cortex-A9, e o acelerador é verificado na FPGA. A integração das duas partes por uma porta escrava Avalon-MM na ponte *lightweight*, acessada do Linux com `mmap` sobre o driver `/dev/mem`, é o caminho que o manual descreve na seção 7.6 e fica registrada como extensão, sem entrar no escopo atual.

## 7. Linux console e console serial

A imagem "Linux Console BSP" é a que expõe o Linux apenas pelo terminal, sem área de trabalho (TERASIC, 2018, seção 9.2). A tabela 9-1 do manual dá os dados que interessam à medição:

| Item | Valor no manual |
|---|---|
| Arquivo da imagem | `DE10-Standard_Linux_Console.zip`, em http://de10-standard.terasic.com/cd |
| Cartão microSD | 4 GB no mínimo |
| MSEL[4:0] | `Ignore` |
| Conta | usuário `root`, sem senha |
| UART | 115200 baud, 8 bits de dados, sem paridade, 1 bit de parada, sem controle de fluxo |
| Kernel | fonte em github.com/terasic/linux-socfpga, ramo `socfpga-4.5` |

A gravação do cartão é feita com um utilitário de gravação de imagem no PC, o Win32 Disk Imager no texto do manual (seção 9.1), que não traz o procedimento equivalente no Linux. O roteiro de `sw/README.md` parte de um cartão já gravado: monta a partição Linux no PC e copia os arquivos de medição. Foi com essa imagem que o T_SW foi medido no Cortex-A9 em 11/12/2026, em quatro execuções de 30 repetições; o procedimento, as tabelas e as limitações estão em [medicao_tsw.md](medicao_tsw.md). A frequência do processador nessa imagem é 925 MHz, confirmada pela árvore de relógios do kernel (`mpuclk = 925.000.000 Hz`) e por medição direta com `sw/freq_arm.c` (923,4 a 924,0 MHz).

O console da HPS sai por uma ponte UART-USB interna, com o circuito FT232R e conector USB mini-B; a interface não tem sinais de controle de fluxo de hardware (TERASIC, 2018, seção 3.7.3). As instruções do capítulo 9 mandam conectar o PC à porta UART da placa pelo cabo USB (conector J4). O manual não cita SSH para essa imagem. Ele cita rede em outros trechos: a seção 6.6 descreve a configuração de um dongle Wi-Fi USB, a seção 6.7 descreve uma demonstração de consulta de hora pela Internet em que a placa se liga à rede pela porta Ethernet RJ45 ou pelo dongle Wi-Fi, e a tabela 9-1 lista o driver do dongle Wi-Fi entre os recursos do BSP. Nenhum desses trechos trata de acesso remoto por SSH, nem descreve a rede da imagem "Linux Console BSP"; por isso o roteiro de T_SW tem um caminho sem rede em `sw/README.md`.

## 8. O que o manual não traz

- Consumo ou potência da placa: não há medição de energia no manual. A energia continua dependendo de instrumento externo ou das estimativas de ferramenta.
- Acesso por SSH na imagem console. O manual descreve rede Wi-Fi (seção 6.6) e uma demonstração com Ethernet pela porta RJ45 (seção 6.7), mas não o serviço SSH nem a configuração de rede da imagem "Linux Console BSP".
- A gravação da imagem do cartão em Linux e o particionamento do cartão microSD gerado pela imagem.

## Referência

TERASIC. **DE10-Standard user manual**. Rev. 20 mar. 2018. 134 p. Disponível em: https://ftp.intel.com/Public/Pub/fpgaup/pub/Intel_Material/Boards/DE10-Standard/DE10_Standard_User_Manual.pdf. Acesso em: 6 nov. 2026.
