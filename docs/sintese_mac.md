# Síntese da unidade MAC INT8 no Quartus Prime

Estimativa de recursos e de frequência da MAC ([rtl/mac_int8.sv](../rtl/mac_int8.sv)) para a DE10-Standard. É uma prévia da meta **M2.5**: a síntese do acelerador completo ainda não existe. O arranjo de 16 MACs tem dois registros: um histórico, de 06/11/2026, sem os relatórios originais, e um de 05/12/2026, com a saída literal do console versionada. As duas colunas de 16 MACs estão nas tabelas de resultados.

Os valores abaixo vêm de três origens, separadas por data:

- **06/11/2026 (histórico, a reproduzir):** valores transcritos do registro do projeto (Seção 6.4) e das versões anteriores deste documento. Os relatórios originais foram perdidos (Seção 5-B). A execução de 04/12 reproduziu as 34 ALMs e os 32 registradores do 1 MAC, mas a Fmax daquela data e todos os números de 16 MACs continuam sem confirmação em arquivo do repositório.
- **04/12/2026 e 05/12/2026 (console versionado):** `quartus/relatorios/2026-12-04-quartus-teste-fumaca.txt` e `quartus/relatorios/2026-12-05-quartus-16macs.txt`, que guardam a saída literal de `quartus/compilar.sh` e o resumo final de cada execução.
- **05/12/2026 (relatórios locais, não versionados):** `quartus/output_files/` (1 MAC) e `quartus/estimativa/output_files/` (16 MACs), sobrescritos a cada compilação. Os arquivos ali são da execução de 05/12 (o `mac_array16.fit.summary` é de 05/12/2026, 08:03:03) e trazem detalhes que o console não imprime, como a divisão por entidade, o modo do bloco DSP e as ALUTs combinacionais.

O console de 05/12 imprime, ao fim de cada projeto, uma coluna "Referência de 06/11/2026" que repete os valores históricos; ela não é uma segunda medição de 06/11. Para gerar as pastas de novo, use o comando da seção "Como reproduzir".

## Ferramenta e dispositivo

| Item | Valor (relatório `*.fit.summary`) |
|---|---|
| Versão do Quartus | `25.1std.0 Build 1129 10/21/2025 SC Lite Edition` |
| Família | `Cyclone V` |
| Dispositivo | `5CSXFC6D6F31C6`. É o nome do dispositivo da placa (5CSXFC6D6F31C6N) no Quartus. |
| Restrição de relógio | 50 MHz, `create_clock -period 20.000` ([quartus/mac_int8.sdc](../quartus/mac_int8.sdc)) |
| Fluxo | `quartus_sh --flow compile`: síntese, fitter, assembler e análise temporal |

**Recursos totais do dispositivo**, segundo os mesmos relatórios:

| Recurso | Total |
|---|---|
| Blocos DSP | `112` (`Total DSP Blocks : 1 / 112`) |
| Blocos de memória M10K | `553` (linha `M10K blocks ; 0 / 553` da tabela de uso de recursos em `mac_int8.fit.rpt`; `Total RAM Blocks : 0 / 553` no `fit.summary`) |
| Bits de memória em bloco | `5.662.720` |
| ALMs | `41.910` |
| Pinos de usuário | `499` |

## Resultados

| Métrica | 1 MAC, 06/11/2026 (histórico) | 16 MACs, 06/11/2026 (`mac_array16_top`, histórico, só para estimativa) | 16 MACs, 05/12/2026 (`mac_array16_top`, só para estimativa) |
|---|---|---|---|
| Blocos DSP | `1 / 112 ( < 1 % )` | `16 / 112 ( 14 % )` | `16 / 112 ( 14 % )` |
| Modo do DSP | `Independent 9x9`, `Fixed Point Signed Multiplier` | `Independent 9x9` em 16 blocos | `Independent 9x9` em 16 blocos (relatório local de 05/12) |
| ALMs | `34 / 41.910 ( < 1 % )` | `677 / 41.910 ( 2 % )` | `676 / 41.910 ( 2 % )` |
| Registradores | `32` | `954` | `787` |
| ALUTs combinacionais | `67` | `1187` | `1187` (relatório local de 05/12) |
| Blocos M10K | `0 / 553` | `0 / 553` | `0 / 553` (relatório local de 05/12) |
| Pinos | `52 / 499 ( 10 % )` | `56 / 499 ( 11 % )` | `56 / 499 ( 11 % )` |
| **Fmax, modelo Slow 1100mV 85C** | **`267,45 MHz`** | **`98,26 MHz`** | **`104,77 MHz`** |
| Fmax, modelo Slow 1100mV 0C | `261,3 MHz` | `96,48 MHz` | `102,63 MHz` (calculada da folga de `10,256` ns) |
| Folga de setup a 50 MHz (85C) | `16,261` ns | `9,823` ns | `10,455` ns |
| Pior caminho de setup | `acc[3]~reg0` até `acc[24]~reg0` | `mac_int8:g_mac[11].u_mac\|Mult0~264` até `mac_int8:g_mac[11].u_mac\|acc[22]~DUPLICATE` | não registrado em nenhum arquivo da execução de 05/12 |

As duas colunas de 06/11/2026 são o registro histórico: os relatórios originais foram perdidos, e os valores ficaram neste documento e na Seção 6.4. A Fmax de 1 MAC e todos os números de 16 MACs daquela data seguem **a reproduzir**; as ALMs e os registradores do 1 MAC foram reproduzidos em 04/12. O console de 05/12 repete esses valores na coluna "Referência de 06/11/2026", o que não os confirma de novo.

Na coluna de 05/12/2026, os valores de DSP, ALMs, registradores, Fmax e folga estão nas linhas finais de `quartus/relatorios/2026-12-05-quartus-16macs.txt`, junto do código de saída `0`. O modo do bloco DSP, as ALUTs combinacionais e os blocos M10K não aparecem nesse console: vêm dos relatórios locais de 05/12 (`mac_array16.fit.rpt` e `mac_array16.fit.summary`), que não são versionados. O pior caminho de 06/11 saiu de `quartus_sta <revisão> --do_report_timing`; a execução de 05/12 não rodou esse relatório e não registra os extremos do caminho.

### Diferenças de 05/12/2026 em relação a 06/11/2026 (16 MACs)

| Métrica | 06/11/2026 (histórico) | 05/12/2026 | Diferença (05/12 − 06/11) |
|---|---|---|---|
| Blocos DSP | `16` | `16` | 0 |
| ALMs | `677` | `676` | 677 − 676 = 1 ALM a menos |
| Registradores | `954` | `787` | 954 − 787 = **167 registradores a menos** |
| Fmax (Slow 1100mV 85C) | `98,26 MHz` | `104,77 MHz` | 104,77 − 98,26 = **6,51 MHz a mais** |
| Folga de setup a 50 MHz (85C) | `9,823` ns | `10,455` ns | 10,455 − 9,823 = **0,632 ns a mais** |

Conferência das contas de Fmax: 1 / (20 − 10,455) ns = 1 / 9,545 ns ≈ 104,77 MHz; 1 / (20 − 9,823) ns = 1 / 10,177 ns ≈ 98,26 MHz. As duas folgas são positivas a 50 MHz, então a meta de relógio é atendida nas duas execuções.

### Divisão dos recursos das 16 MACs

Dados da tabela "Fitter Resource Utilization by Entity". Entre parênteses fica o recurso da própria entidade, sem as subentidades. As duas execuções têm a mesma estrutura: um topo com a cadeia de entrada, o mux de saída e os seus registradores, mais 16 instâncias de `mac_int8`.

| Entidade | ALMs needed | ALUTs combinacionais | Registradores | DSP |
|---|---|---|---|---|
| **05/12/2026** (`mac_array16.fit.rpt`, local, não versionado) | | | | |
| `mac_array16_top` (total) | `675,5` | `1187` | `787` | `16` |
| `mac_array16_top` sozinho | `(161,8)` | `(161)` | `(275)` | 0 |
| Cada `mac_int8` | de `31,0` a `32,7` | de `64` a `66` | `32` | `1` |
| **06/11/2026 (histórico, a reproduzir)** | | | | |
| `mac_array16_top` (total) | `676,5` | `1187` | `954` | `16` |
| `mac_array16_top` sozinho | `(162,4)` | `(161)` | `(342)` | 0 |
| Cada `mac_int8` | de `31,7` a `32,5` | de `64` a `66` | de `34` a `43` | `1` |

A MAC isolada usa `33,5` ALMs needed, `67` ALUTs e `32` registradores (relatório local de 05/12). Dentro do arranjo, cada instância fica em cerca de 32 ALMs nas duas execuções. Na de 05/12/2026, as 16 instâncias somam 16 × 32 = 512 registradores, exatamente o estado descrito no RTL (16 acumuladores de 32 bits), e os outros 275 estão no topo: 512 + 275 = 787. Na de 06/11/2026, as instâncias somavam 612 registradores e o topo, 342: 612 + 342 = 954. A variação de 34 a 43 registradores por instância em 06/11 indica cópias do fitter; o pior caminho daquela execução termina em um registrador `~DUPLICATE`, o que mostra que pelo menos uma dessas cópias existia.

Na execução de 05/12/2026, o resumo do fitter também registra, sem abrir por entidade:

```text
Extra Info (176218): Packed 256 registers into blocks of type DSP block
Extra Info (176220): Created 240 register duplicates
```

Essas duas linhas descrevem apenas a execução de 05/12 e são o indício examinado na seção "Compilação de 05/12/2026" para a diferença de 167 registradores.

## Teste de fumaça de 04/12/2026

Executei `quartus/compilar.sh` em 04/12/2026 no Pop!_OS 26.04, com o Quartus Prime `25.1std.0 Build 1129` Lite. A saída literal está em `quartus/relatorios/2026-12-04-quartus-teste-fumaca.txt`. O teste tem duas partes: o `mac_int8` isolado, que compilou, e o arranjo de 16 MACs, que falhou por sintaxe e foi corrigido depois.

### 1 MAC isolado

| Métrica | 06/11/2026 (histórico, tabela acima) | 04/12/2026 | Situação |
|---|---|---|---|
| Blocos DSP | `1 / 112` | `1 / 112` | igual |
| ALMs | `34` | `34` | igual |
| Registradores | `32` | `32` | igual |
| **Fmax, modelo Slow 1100mV 85C** | **`267,45 MHz`** | **`227,53 MHz`** | **diverge** |
| Folga de setup a 50 MHz (85 °C) | `16,261` ns | `15,605` ns | **diverge** |

A compilação terminou com `Quartus Prime Full Compilation was successful. 0 errors, 9 warnings`. O console registra `Implemented 1 DSP elements` e `Worst-case setup slack is 15.605`. As ALMs e os registradores de 04/12 vêm do `mac_int8.fit.summary` daquela execução, que não é versionado; o relatório de 04/12 que ficou no repositório confirma a folga e o DSP, e o resumo do dia registra as ALMs e os registradores.

Conferência das contas:
- 1 / (20 − 15,605) ns = 1 / 4,395 ns ≈ 227,53 MHz;
- 1 / (20 − 16,261) ns = 1 / 3,739 ns ≈ 267,45 MHz.

**Divergência de Fmax: causa não determinada.** A versão do Quartus é a mesma (`25.1std.0 Build 1129`). Mudou o ambiente e o script de compilação: em 06/11 a compilação saiu de `quartus/compilar.ps1`, no Windows; em 04/12, de `quartus/compilar.sh`, no Linux. O relatório registra que o fitter fez uma compilação *Auto Fit*, com as otimizações de temporização e de roteabilidade puladas para reduzir o tempo, o que pode alterar o resultado, mas o relatório não separa essa causa das demais. As duas folgas atendem 50 MHz com margem: a pior delas, `15,605` ns, deixa o caminho crítico em 4,395 ns, bem abaixo dos 20 ns do relógio.

### 16 MACs: falha de 04/12/2026 e correção

A compilação do arranjo falhou em 04/12/2026 com:

```text
Error (10170): Verilog HDL syntax error at mac_array16_top.sv(40) near text: "for";  expecting "endmodule".
```

O código de saída de `compilar.sh` foi `3`. A linha 40 era `for (genvar i = 0; i < NUM_MACS; i++) begin : g_mac`. A mensagem do Quartus 25.1 Lite aponta o token `for`, não o `genvar`, e não permite separar qual construção o sintetizador recusava. A correção de 05/12/2026 fez duas mudanças no mesmo ponto: declarou o `genvar gi` fora do laço e tornou o bloco `generate ... endgenerate` explícito. O Icarus Verilog 12 aceitava a construção original, por isso o erro só apareceu no teste de fumaça.

O arquivo corrigido ficou com a instância usando `a_reg[gi]`, `b_reg[gi]` e `somas[gi]`. A cadeia de registradores de entrada, as 16 `mac_int8`, o mux de saída, os parâmetros e as portas não mudaram, então o que o projeto mede continua o mesmo.

A verificação no Icarus foi repetida e regravada em `quartus/estimativa/verificacao_icarus.log` (fontes literais em `sim/logs/mac_array16_ok.log` e `sim/logs/mac_array16_bug.log`):

- modo normal: `Verificacoes: 640 | Erros: 0`, `Código de saída do vvp: 0`;
- `-DINJECT_BUG`: `Verificacoes: 640 | Erros: 352`, `FATAL: ... Divergencia no arranjo de MACs`, `Código de saída do vvp: 1`.

**A compilação do arranjo corrigido foi executada em 05/12/2026 (`quartus/relatorios/2026-12-05-quartus-16macs.txt`, código de saída `0`) e está registrada na seção "Compilação de 05/12/2026".** Se o Quartus voltar a recusar o arquivo, a saída literal vai para `entrada/`, para diagnóstico.

## Compilação de 05/12/2026 (16 MACs)

Executei `quartus/compilar.sh` em 05/12/2026, às 08:01, no Pop!_OS 26.04, com o mesmo Quartus Prime `25.1std.0 Build 1129` Lite. O script compila os dois projetos; a saída literal dos dois está em `quartus/relatorios/2026-12-05-quartus-16macs.txt`, e o código de saída foi `0`. Para o arranjo, o console registra:

```text
Info (21062): Implemented 16 DSP elements
Info (332146): Worst-case setup slack is 10.455
Info (293000): Quartus Prime Full Compilation was successful. 0 errors, 9 warnings
Código de saída de compilar.sh: 0
```

O resumo final da execução traz `16` DSPs, `676` ALMs, `787` registradores, `104,77 MHz` de Fmax e `10,455` ns de folga no modelo Slow 1100mV 85C. Os valores estão na tabela de resultados e na tabela de diferenças, ao lado dos de 06/11/2026. O ensaio continua sendo uma estimativa de ferramenta do arranjo de 16 MACs, não do acelerador completo: os pinos não estão atribuídos e o arranjo não tem memórias nem controlador.

**Diferença de 167 registradores: causa não determinada.** As duas execuções usam a mesma versão do Quartus e o mesmo dispositivo. O RTL descreve 16 acumuladores de 32 bits, ou seja, 16 × 32 = 512 bits de estado, mas a contagem física de 954 e de 787 registradores não corresponde só a esse estado: o topo tem os registradores da cadeia de entrada e do mux, e o fitter pode criar cópias de registrador conforme a colocação. A comparação útil é por entidade, como mostra a seção "Divisão dos recursos das 16 MACs": em 05/12, 512 registradores nas 16 instâncias mais 275 no topo; em 06/11, 612 nas instâncias mais 342 no topo. A diferença de 954 − 787 = 167 se reparte em 612 − 512 = 100 registradores a mais nas instâncias e 342 − 275 = 67 a mais no topo, 100 + 67 = 167. A divisão localiza a diferença, mas não diz por que a execução de 06/11 tinha esses registradores a mais.

A saída de 05/12 registra, sem abrir por entidade:

```text
Extra Info (176218): Packed 256 registers into blocks of type DSP block
Extra Info (176220): Created 240 register duplicates
```

Essas linhas descrevem apenas a execução de 05/12. O relatório de 06/11/2026 foi perdido (Seção 5-B), e a coluna "Referência de 06/11/2026" do console repete o histórico sem as mensagens do fitter, então não há como comparar as duas execuções nessas duas linhas. Hipóteses, todas sem confirmação nos relatórios disponíveis:

- H1: a quantidade de cópias de registrador criadas pelo fitter foi maior em 06/11 do que em 05/12, e o empacotamento nos blocos DSP também mudou entre as execuções;
- H2: o projeto reconstituído de 05/12 não é idêntico ao original perdido de 06/11, ainda que a cadeia, as 16 MACs, o mux, os parâmetros e as portas tenham sido mantidos;
- H3: a diferença pode vir do fluxo de compilação e do ambiente (Windows com `compilar.ps1` em 06/11, Linux com `compilar.sh` em 05/12) e das decisões de colocação e roteamento do fitter.

**Diferença de Fmax e de folga: causa não determinada.** A Fmax subiu de `98,26 MHz` para `104,77 MHz`, e a folga de `9,823` ns para `10,455` ns (diferença de `0,632` ns). A saída de 05/12 registra que o fitter fez uma compilação *Auto Fit*, com as otimizações de temporização puladas:

```text
Info (171003): Fitter is performing an Auto Fit compilation, which may decrease Fitter effort to reduce compilation time
Info (170200): Optimizations that may affect the design's timing were skipped
```

O mesmo *Auto Fit* já aparecia em 04/12/2026, quando a Fmax do MAC isolado ficou abaixo da de 06/11, então essa linha sozinha não explica o aumento. A saída literal de 05/12 não registra os extremos do pior caminho, o que impede comparar o caminho crítico com o de 06/11. Hipóteses, sem confirmação: o empacotamento de 256 registradores nos blocos DSP pode ter encurtado o caminho entre a cadeia de entrada e o multiplicador; a colocação e o roteamento do fitter podem ter mudado; o projeto reconstituído pode diferir do original; e o fluxo no Linux pode diferir do do Windows. Nenhuma delas é demonstrada pelos arquivos disponíveis, porque a saída de 05/12 não traz os extremos do caminho e o relatório de 06/11 foi perdido. O que os números permitem afirmar é só o efeito: as duas execuções fecham 50 MHz com folga positiva, e a de 05/12 tem `0,632` ns mais margem.

A diferença de ALMs é de 1 (677 − 676 = 1), sem efeito de projeto: o arranjo ocupa `2 %` do dispositivo nas duas execuções, e os 16 DSPs são os mesmos.

## Interpretação

1. **A Fmax de 1 MAC (`267,45 MHz` em 06/11 e `227,53 MHz` em 04/12) só cobre o laço do acumulador.** Com `mac_int8` como top, as entradas `a` e `b` vêm direto dos pinos, sem registro. O analisador só calcula Fmax entre registradores do mesmo relógio. O pior caminho `acc[3]` até `acc[24]`, ou seja, o somador de 32 bits, é o do registro de 06/11/2026; o relatório de 04/12 que ficou no repositório confirma Fmax e folga, mas não identifica os extremos do pior caminho daquela execução. O multiplicador não entra nessa conta.
2. **A Fmax de 16 MACs (`98,26 MHz` em 06/11 e `104,77 MHz` em 05/12) é a mais realista para a MAC atual.** No `mac_array16_top`, as entradas são registradas, então o caminho entre registradores inclui o multiplicador e o somador de 32 bits. O registro de 06/11/2026 identifica esse caminho: começa na saída do multiplicador (`Mult0~264`) e termina no acumulador (`acc[22]`). Para 05/12/2026 não há essa identificação: o console registra a folga e a frequência, e nenhum arquivo da execução traz os extremos do pior caminho. A conclusão que a execução de 05/12 sustenta é só que o arranjo atende à restrição de 50 MHz no modelo Slow 1100mV 85C, com `10,455` ns de folga; a de 06/11 atende com `9,823` ns.
3. **Uso de DSP.** O Quartus colocou cada multiplicador em um bloco DSP no modo `Independent 9x9`, e 16 MACs ocupam `16 / 112` blocos (`14 %`). O relatório `DSP Block Details` da MAC isolada mostra:
   - `Dedicated Output Accumulator : no`: o acumulador de 32 bits ficou em lógica (ALMs), não no acumulador interno do DSP;
   - `Output Register : no` e `Data AX/AY Input Register : no`: o bloco não usa registradores internos.

   Usar o acumulador e os registradores internos do DSP pode reduzir ALMs e aumentar a Fmax. Isso **não foi testado**.
4. **Memória.** Nenhum bloco M10K foi usado (`0 / 553`), o que é esperado: a MAC não tem memória. Os buffers da M2.3 vão usar esses blocos.

## Avisos relevantes

Das 9 advertências, estas importam para a leitura dos números:
- `Warning (15714): Some pins have incomplete I/O assignments`: os pinos não foram atribuídos aos da placa. Isso é esperado num projeto de estimativa e não gera um bitstream útil para a DE10-Standard.
- `Warning (16406): 1 global input pin(s) will use non-dedicated clock routing`: como `clk` não está num pino de relógio dedicado, a rede de relógio é diferente da que se terá na placa. A Fmax final pode mudar quando os pinos forem atribuídos.
- `Warning (292013): Feature LogicLock is only available with a valid subscription license`: limitação da edição Lite, sem efeito neste projeto.

## Como reproduzir

**Teste de fumaça no Linux.** Os dois projetos foram executados no Quartus no Linux. O `mac_int8` isolado compilou em 04/12/2026 (seção "Teste de fumaça de 04/12/2026"): os recursos de 06/11/2026 (34 ALMs, 32 registradores e 1 DSP) foram reproduzidos, e a Fmax divergiu para 227,53 MHz, com a diferença registrada. O arranjo de 16 MACs falhou em 04/12 por sintaxe, foi corrigido e compilou em 05/12/2026 com código de saída `0` (seção "Compilação de 05/12/2026"). Os números de 16 MACs das tabelas são os das duas execuções: a coluna de 06/11/2026 é histórica, **a reproduzir**, e a de 05/12/2026 está no console versionado e nos relatórios locais daquela execução. O projeto de 16 MACs foi reconstituído com uma cadeia de entradas registradas e um multiplexador que seleciona o acumulador observado, por isso seus recursos e sua frequência podem diferir dos valores históricos de 06/11.

1. Abra um terminal Bash na máquina com Quartus Prime Lite 25.1 e suporte ao Cyclone V. Entre na raiz do repositório.

   ```bash
   cd "$HOME/dev/TCC"
   ```

2. Se `quartus_sh` estiver no `PATH`, siga para o passo 3. Caso contrário, ajuste o caminho abaixo para o diretório da instalação que contém `quartus_sh`.

   ```bash
   export QUARTUS_BIN="$HOME/altera_lite/25.1std/quartus/bin"
   ```

3. Compile os dois projetos e grave a saída literal, inclusive em caso de erro. O comando abaixo é o exato, depois da correção de 05/12/2026: ele roda `quartus/compilar.sh` para o `mac_int8` e para os 16 MACs e grava a saída em `entrada/AAAA-MM-DD-quartus-16macs.txt` (o nome usa a data da execução). Se repetir o ensaio no mesmo dia, o comando acrescenta a nova saída ao arquivo.

   ```bash
   cd "$HOME/dev/TCC"
   set -o pipefail
   log="entrada/$(date +%F)-quartus-16macs.txt"
   (
       date -Is
       if bash quartus/compilar.sh; then codigo=0; else codigo=$?; fi
       printf 'Código de saída de compilar.sh: %d\n' "$codigo"
       exit "$codigo"
   ) 2>&1 | tee -a "$log"
   ```

   O script compila em uma subpasta nova de `~/.cache/tcc_quartus_build`, fora do `/tmp`, e a pasta de cada execução fica preservada. Para o projeto isolado, os relatórios voltam para `quartus/output_files/`. Para o arranjo, voltam para `quartus/estimativa/output_files/`. Cada projeto usa o mesmo relógio de 20 ns. O resumo lê os recursos em `*.fit.summary` e a Fmax e a folga de *setup* de `clk` nas tabelas do modelo lento a 1.100 mV e 85 °C em `*.sta.rpt`. O código de saída é 0 só com todas as folgas de setup e de hold não negativas nos quatro modelos; folga negativa devolve 4 (regra no cabeçalho de `quartus/compilar.sh`).

4. Entregue o arquivo `entrada/AAAA-MM-DD-quartus-16macs.txt` gerado no passo 3, com a versão do Quartus, os avisos, o resumo dos dois projetos e o código de saída. As execuções de 04/12/2026 e de 05/12/2026 estão preservadas em `quartus/relatorios/` (`2026-12-04-quartus-teste-fumaca.txt` e `2026-12-05-quartus-16macs.txt`); o conteúdo é o mesmo tipo de saída. Se a execução falhar, entregue o arquivo com o erro literal (por exemplo, um novo `Error (10170)`). Preserve os relatórios para conferir eventuais diferenças em relação a 06/11/2026.