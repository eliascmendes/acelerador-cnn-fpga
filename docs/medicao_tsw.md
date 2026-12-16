# Medição de T_SW no ARM Cortex-A9 (M5.2)

A linha de base em software, T_SW, é o tempo médio de uma inferência da referência em C (`sw/lenet5_int8.c`) executada no ARM Cortex-A9 do HPS da DE10-Standard. A medição foi feita em 11/12/2026, no laboratório, com o cartão microSD preparado no PC. Os quatro logs de saída são [sw/logs/sw_arm_exec1.log](../sw/logs/sw_arm_exec1.log) a [sw/logs/sw_arm_exec4.log](../sw/logs/sw_arm_exec4.log), os logs do serviço que disparou cada execução são [sw/logs/sw_arm_servico_exec1.log](../sw/logs/sw_arm_servico_exec1.log) a [sw/logs/sw_arm_servico_exec4.log](../sw/logs/sw_arm_servico_exec4.log), o log do relógio e da frequência é [sw/logs/hps_clock.log](../sw/logs/hps_clock.log) e o resumo combinado é [sw/logs/tsw_arm_resumo.log](../sw/logs/tsw_arm_resumo.log).

## Procedimento executado

O cartão microSD de 8 GB recebeu a imagem oficial de console da Terasic, `DE10-Standard_Linux_Console.zip` (Linux 4.5.0, Angstrom com systemd). Antes de gravar, a partição Linux da imagem recebeu o diretório `/tcc-medicao` com o binário `sw/lenet5_int8_arm`, compilado em `make -C sw arm` com o GCC 15.2.0 e ligação estática, o script `sw/medir_arm.sh`, os 17 arquivos de `mem/` (conferidos byte a byte), o script [sw/placa/rodar-na-inicializacao.sh](../sw/placa/rodar-na-inicializacao.sh) e o serviço systemd de uma execução [sw/placa/tcc-medicao.service](../sw/placa/tcc-medicao.service), instalado em `/etc/systemd/system/` e habilitado. O serviço espera 60 s depois da inicialização, executa `sh ./medir_arm.sh`, copia o resultado para `sw_arm-N.log` e sinaliza o fim pelo LED do HPS, aceso fixo quando o código de saída é 0. Os logs de serviço das execuções 1 a 3 registram esse roteiro e não trazem coleta de relógio; o conteúdo exato do `rodar-na-inicializacao.sh` nessas três execuções não está comprovado. A cópia preservada em `sw/placa/` corresponde à versão compatível com a 4ª execução, descrita abaixo. Não havia cabo USB mini-B no laboratório, então o console serial não foi usado. O cartão voltou ao PC e o log da execução 1 foi copiado da partição montada só para leitura e conferido com `cmp`, `cksum` e tamanho contra o arquivo do cartão, conforme registrado nas notas de 11/12. Para as execuções 2, 3 e 4, o registro é a cópia da partição montada só para leitura, sem essa conferência anotada.

Antes da execução 4, o cartão recebeu mais dois arquivos: o script [sw/placa/coletar-clock.sh](../sw/placa/coletar-clock.sh), copiado para `/tcc-medicao/coletar-clock.sh`, e o binário `freq_arm`, compilado de `sw/freq_arm.c` e copiado para `/tcc-medicao/freq_arm`. A versão de `rodar-na-inicializacao.sh` preservada em `sw/placa/` executa `coletar-clock.sh` depois da medição e imprime `# clock coletado` incondicionalmente, mesmo que a coleta falhe ou o script esteja ausente; essa versão é compatível com a 4ª execução. Só o log do serviço da execução 4 tem a linha `# clock coletado`, e a coleta resultou no `clock-1.log`, copiado para `sw/logs/hps_clock.log`.

Em 15/12/2026, com o cartão montado só para leitura, comparei com `cmp` os logs das quatro execuções do cartão (`sw_arm-N.log` e `execucao-N.log`), o `clock-1.log` e os 17 arquivos de `mem/` contra as cópias do repositório, `sw/logs/sw_arm_execN.log`, `sw/logs/sw_arm_servico_execN.log`, `sw/logs/hps_clock.log` e `mem/`. Todos são idênticos.

Cada execução do `medir_arm.sh` registra a data, o `uname -a`, o resumo de `/proc/cpuinfo`, a frequência informada pelo `cpufreq` (indisponível nessa imagem), a saída do binário e o código de saída. O binário valida as 100 imagens de `mem/test_images.mem` contra o modelo de referência e, em seguida, cronometra 30 repetições do conjunto de 100 imagens com `clock_gettime(CLOCK_MONOTONIC)`. Em cada repetição, o tempo do lote é dividido por 100 para obter a latência por imagem; o programa imprime a média, o desvio-padrão amostral (`n − 1`), o mínimo e o máximo dessas 30 latências, além do checksum das predições.

O serviço de cada execução registra o uptime antes e depois da medição, a carga média do sistema e a lista de processos. O log do serviço da execução 4 tem ainda, depois da medição, a linha `# clock coletado` e a coleta do relógio do kernel e a execução do `freq_arm` em `clock-1.log`; os logs das execuções 1 a 3 não têm essa coleta.

Todos os quatro logs trazem a validação com `logits divergentes: 0 de 1000`, `predicoes divergentes: 0`, `acertos contra o rotulo verdadeiro: 100 de 100`, `resultado: APROVADO`, `checksum das predicoes: 13454` e `# codigo de saida: 0`. À execução do binário em `arm` corresponde o compilador 15.2.0 nos quatro logs.

## As quatro execuções

| Execução | Média (µs) | Desvio-padrão (µs) | Mínimo (µs) | Máximo (µs) | Medição iniciada (s depois de ligar) |
|---:|---:|---:|---:|---:|---:|
| 1 | 4.439,07 | 576,61 | 4.266,46 | 7.056,64 | 65,76 |
| 2 | 4.354,39 | 197,92 | 4.281,66 | 5.283,14 | 67,32 |
| 3 | 4.300,03 | 18,88 | 4.270,10 | 4.327,75 | 70,69 |
| 4 | 4.372,38 | 286,59 | 4.265,48 | 5.800,82 | 68,30 |

Fonte: os quatro logs de execução e os quatro logs de serviço em `sw/logs/`.

As quatro execuções usaram o mesmo cartão, o mesmo binário e o mesmo procedimento. A execução 4 não é diferente das anteriores no que toca à medição: a coleta de relógio e de frequência roda depois dela.

## Critério do T_SW

O T_SW é a média das 120 repetições das quatro execuções (4 × 30), com o desvio-padrão combinado das 120. Nenhuma execução foi descartada, porque nenhum critério de exclusão foi fixado antes de medir, e descartar depois de ver os números seria uma escolha a posteriori. A interferência do sistema nos primeiros segundos depois da inicialização faz parte da condição real de uso do Linux da placa e entra na dispersão. Cada execução aparece na tabela acima com média, desvio-padrão, mínimo e máximo; o mínimo (4.265,48 µs) é apenas um limite inferior, não o T_SW.

O script `scripts/combina_tsw.py` lê os quatro logs, confere as condições de aprovação de cada um e calcula o resultado combinado. Devolve código de saída 1 e não grava o resumo se alguma conferência falhar. O critério de aprovação de cada log é o mesmo descrito em `sw/README.md`: arquitetura `arm`, `APROVADO`, zero divergências em 1.000 logits e nas 100 predições, 30 repetições, checksum 13454 e código de saída 0, com cada campo comparado na linha inteira para que o prefixo de outro valor não passe. O resumo é gravado em `sw/logs/tsw_arm_resumo.log` com o comando no topo.

Cada execução tem o mesmo número de repetições, n = 30, de modo que a média das 120 é a média das quatro médias:

```text
M = (1/N) * soma n_i * m_i
s^2 = [soma (n_i - 1) * s_i^2 + soma n_i * (m_i - M)^2] / (N - 1)
```

em que `m_i` e `s_i` são a média e o desvio-padrão amostral (`n_i − 1`) da execução `i`, `n_i = 30`, `N = 120` e `M` é o T_SW. O primeiro termo do numerador soma as variâncias dentro de cada execução, com 29 graus de liberdade por grupo; o segundo soma a dispersão das médias das execuções em torno de `M`. Para os valores da tabela, sem arredondar os termos intermediários:

- soma `(n_i − 1) * s_i^2` = 29 × (576,61² + 197,92² + 18,88² + 286,59²) = 29 × 454.141,7010 = 13.170.109,3290 µs²;
- soma `n_i * (m_i − M)^2` = 30 × (5.271,12300625 + 145,86600625 + 4.413,94140625 + 34,95765625) = 30 × 9.865,888075 = 295.976,64225 µs² (a multiplicação com o valor já arredondado, 30 × 9.865,89 = 295.976,70 µs², difere por arredondamento e não entra no cálculo);
- `s^2` = (13.170.109,3290 + 295.976,64225) / 119 = 113.160,38631… µs²; `s` ≈ 336,39 µs.

O script reproduz os valores das contas acima e é a fonte do resultado.

### Resultado combinado

| Grandeza | Valor |
|---|---:|
| Execuções aprovadas | 4 de 4 |
| Repetições (N) | 120 |
| T_SW (média) | 4.366,47 µs |
| Desvio-padrão combinado (amostral, N − 1) | 336,39 µs |
| Mínimo global | 4.265,48 µs |
| Máximo global | 7.056,64 µs |
| Ciclos do processador por inferência (T_SW × 925 MHz) | 4.038.982 (4,04 milhões) |
| Ciclos por MAC (÷ 416.520) | 9,70 |

Fonte: [sw/logs/tsw_arm_resumo.log](../sw/logs/tsw_arm_resumo.log), gerado por `python3 scripts/combina_tsw.py`.

A conta dos ciclos: a média exata das quatro médias é 4.366,4675 µs; 4.366,4675 µs × 10⁻⁶ × 925.000.000 Hz = 4.366,4675 × 925 = 4.038.982,4 ciclos, arredondado para 4.038.982. A divisão por 416.520 MACs por inferência dá 9,697, arredondado para 9,70 ciclos por MAC. O mínimo de 4.265,48 µs corresponde a 3.945.569 ciclos e a 9,47 ciclos por MAC; o máximo de 7.056,64 µs, a 6.527.392 ciclos e a 15,67 ciclos por MAC. O mínimo é limite inferior; a média é o T_SW que entra no speedup. As 416.520 MACs por inferência são as da tabela de camadas de `docs/especificacao_numeros.md`.

## Frequência do Cortex-A9

A frequência usada no cálculo de ciclos é 925 MHz, confirmada por dois caminhos em [sw/logs/hps_clock.log](../sw/logs/hps_clock.log):

- **Árvore de relógios do kernel.** Em `clk_summary`, o relógio `mpuclk` aparece com taxa 925.000.000 Hz, derivado de `main_pll` (1.850.000.000 Hz) por divisor 2. O `osc1` é 25.000.000 Hz, o `mpu_periph_clk` é 231.250.000 Hz e o `l4_main_clk` é 370.000.000 Hz. O `cpufreq` não existe nessa imagem (frequência fixa, sem escalonamento).
- **Medição direta com `sw/freq_arm.c`.** O programa executa uma cadeia de 200 milhões de somas dependentes (`add r4, r4, r4`), com 1 ciclo de latência cada no Cortex-A9, e divide o número de somas pelo tempo medido com `clock_gettime(CLOCK_MONOTONIC)`. Em cinco rodadas, a taxa foi de 923,4 MHz (rodada 0), 923,8 MHz, 923,9 MHz, 923,9 MHz e 924,0 MHz (rodada 4). A diferença de cerca de 0,1% para 925 MHz é compatível com o custo do laço de soma, mas o ensaio não isolou sua causa; a hipótese é que o custo do laço explique a diferença. O contador de ciclos por `perf_event_open` não está disponível nessa imagem; o programa imprime `perf_event_open indisponivel` e o valor de ciclos fica em −1.

## Prova de que a execução rodou no Cortex-A9

O resumo de `/proc/cpuinfo` em cada um dos quatro logs de execução e o `dmesg` de `sw/logs/hps_clock.log` identificam o processador. O `/proc/cpuinfo` traz dois processadores, `CPU implementer: 0x41` (ARM), `CPU architecture: 7`, `CPU variant: 0x3`, `CPU part: 0xc09`, que é o Cortex-A9, e `Hardware: Altera SOCFPGA`. O `dmesg` registra `Brought up 2 CPUs` e `SMP: Total of 2 processors activated`. O `uname -a` de cada log é `Linux socfpga 4.5.0-00200-g1ec9f95 #4 SMP Wed Aug 16 15:34:44 CST 2017 armv7l GNU/Linux`. O binário é `arm` (EABI5, ligação estática, compilador 15.2.0), o mesmo construído por `make -C sw arm`.

## Limitações

- **Relógio da placa.** A data nos logs é 16/08/2017, porque a placa estava sem RTC e sem rede e o relógio não foi acertado. A medição foi feita em 11/12/2026. A data dos logs não entra em cálculo de tempo; o cronômetro é `CLOCK_MONOTONIC`.
- **Tempos individuais.** Os 30 tempos de cada execução não foram gravados: o programa imprime apenas o resumo (média, desvio-padrão, mínimo e máximo). A combinação usa esses resumos, não as 120 amostras individuais. Com a igualdade dos n = 30, a média e a decomposição da variância dependem só das médias e dos desvios de cada execução, que estão nos logs.
- **Medição na placa, não no PC.** Os tempos medidos no PC (282,51 µs em 11/12/2026, por exemplo) servem só para conferência e não são T_SW.
- **Arquivos do cartão.** A unidade `tcc-medicao.service` e os scripts `rodar-na-inicializacao.sh` e `coletar-clock.sh` estão em `sw/placa/`, os mesmos que rodaram em 11/12/2026; o `medir_arm.sh`, o `freq_arm.c` e os logs estão em `sw/` e `sw/logs/`. A coleta direta da frequência requer também o binário `freq_arm` em `/tcc-medicao/freq_arm`, ausente da cópia descrita para o cartão; o script `coletar-clock.sh` é o único que o executa.
