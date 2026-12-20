# Memória de parâmetros no chip (M2.3, passo 1)

A memória de parâmetros guarda os pesos INT8 e os vieses INT32 das cinco camadas da LeNet-5 e os entrega ao caminho de dados no formato do mapeamento base (a) da [especificação numérica](especificacao_numeros.md). O módulo é `rtl/param_mem.sv`, o banco de testes é `tb/tb_param_mem.sv` e a verificação roda no Icarus Verilog 12 com `make sim-param` e `make sim-param-bug`.

O passo 1 cobre apenas a memória. O controlador, os buffers de ativação, a requantização e o caminho de dados são os passos seguintes da M2.3 e da M2.4.

## Organização

Três bancos de ROM, todos somente de leitura, com leitura síncrona de 1 ciclo:

| Banco | Largura | Profundidade | Conteúdo |
|---|---:|---:|---|
| `conv_w` | 8 bits | 2.550 | pesos de conv1 (150) e conv2 (2.400), um por endereço |
| `dense_w` | 128 bits | 4.004 | palavras de 16 pesos das camadas fc1 (3.200), fc2 (720) e fc3 (84) |
| `bias` | 32 bits | 236 | vieses de conv1 (6), conv2 (16), fc1 (120), fc2 (84) e fc3 (10) |

Contas de conferência: 150 + 2.400 = 2.550; 8 × 400 + 6 × 120 + 1 × 84 = 3.200 + 720 + 84 = 4.004; 6 + 16 + 120 + 84 + 10 = 236.

### Seleção de camada e endereçamento

A entrada `layer` (3 bits) escolhe a camada e `addr_w` (`addr_b` para o viés) é o endereço **relativo à camada**. O módulo soma a base de cada camada, de modo que o controlador não precisa conhecer o empacotamento.

| `layer` | Camada | Base em `conv_w` | Base em `dense_w` | Base em `bias` | Endereços relativos |
|---:|---|---:|---:|---:|---:|
| 0 | conv1 | 0 | não usa | 0 | pesos 0 a 149; vieses 0 a 5 |
| 1 | conv2 | 150 | não usa | 6 | pesos 0 a 2.399; vieses 0 a 15 |
| 2 | fc1 | não usa | 0 | 22 | palavras 0 a 3.199; vieses 0 a 119 |
| 3 | fc2 | não usa | 3.200 | 142 | palavras 0 a 719; vieses 0 a 83 |
| 4 | fc3 | não usa | 3.920 | 226 | palavras 0 a 83; vieses 0 a 9 |

### Convoluções

Um peso de 8 bits por ciclo, entregue igual às 16 MACs. As 16 MACs calculam 16 pixels do mesmo canal, então compartilham o peso; cada uma recebe uma ativação diferente. A ordem dentro da camada é a mesma dos arquivos `mem/conv1_w.mem` e `mem/conv2_w.mem`, isto é, `[out][in][kh][kw]`, com o endereço avançando de 0 até 24 dentro de um filtro de entrada e depois passando ao próximo.

### Camadas densas

Uma palavra de 128 bits por ciclo, com 16 pesos de 8 bits, um por neurônio de saída do grupo. Os 16 neurônios recebem a mesma ativação, que o caminho de dados entrega à parte. A palavra é formada por grupo de saída e índice de entrada:

- endereço relativo = grupo × K + k, em que K é o número de entradas da camada (400 em fc1, 120 em fc2, 84 em fc3) e k avança mais rápido;
- byte i da palavra, nos bits 8·i+7 até 8·i, é o peso do neurônio 16·grupo + i na entrada k;
- neurônios além da saída da camada ficam em zero. São 8 de 16 no último grupo de fc1, 12 de 16 em fc2 e 6 de 16 em fc3.

Conta do preenchimento: 8 × 400 + 12 × 120 + 6 × 84 = 3.200 + 1.440 + 504 = 5.144 bytes em zero.

A ordem interna de cada camada densa é `[out][in]`, a mesma de `mem/fc1_w.mem`, `mem/fc2_w.mem` e `mem/fc3_w.mem`, mas transposta para que 16 neurônios vizinhos saiam na mesma palavra.

### Vieses

32 bits com sinal, um por canal (convoluções) ou por neurônio (camadas densas), na ordem de saída. O endereço é relativo à camada, de 0 a N − 1.

## Bits e estimativa de M10K

| Banco | Palavras | Bits por palavra | Bits |
|---|---:|---:|---:|
| `conv_w` | 2.550 | 8 | 20.400 |
| `dense_w` | 4.004 | 128 | 512.512 |
| `bias` | 236 | 32 | 7.552 |
| **Total** | | | **540.464** |

540.464 bits são 67.558 bytes, ou 65,97 KiB. A diferença para os 62.414 bytes de parâmetros brutos (61.470 B de pesos + 944 B de vieses) é exatamente o preenchimento de 5.144 bytes: 62.414 + 5.144 = 67.558.

O piso teórico de blocos M10K, com 10.240 bits por bloco, é ⌈540.464 / 10.240⌉ = 53 blocos. A estimativa com o aspecto mais comum do M10K (1.024 × 10) dá:

- `conv_w`: 3 blocos (⌈2.550 / 1.024⌉ = 3 na profundidade, 1 na largura);
- `dense_w`: 52 blocos (⌈128 / 10⌉ = 13 colunas × ⌈4.004 / 1.024⌉ = 4 linhas);
- `bias`: 1 bloco no aspecto 256 × 40.

Total estimado pelo modelo: 56 blocos, ou 56 / 553 = 10,13 % dos M10K do dispositivo, com 540.464 / 573.440 = 94,25 % de ocupação dos bits alocados. Com o aspecto 512 × 20 a conta sobe para 63 blocos (11,4 %).

O relatório parcial da segunda compilação do acelerador, de 18/12/2026, confronta esse modelo com a distribuição registrada pelo Fitter (`quartus/relatorios/2026-12-18-quartus-acelerador-2-fit.rpt`, linhas 294 a 299 e 4600 a 4603): as três ROMs somam 4 + 64 + 1 = 69 blocos M10K (`conv_rom` 4, `dense_rom` 64, `bias_rom` 1), e não os 3 + 52 + 1 = 56 do modelo. Além das ROMs, há 1 bloco de `altshift_taps` (45 bits), separado delas, que leva o total a 70 blocos de 553 (12,66 %), com 716.800 bits de implementação alocados (70 × 10.240); o `top_de10` soma 540.509 bits de memória em bloco, os 540.464 bits das ROMs mais 45 bits de `altshift_taps`. A análise e síntese da segunda compilação terminou com sucesso e os três bancos aparecem como `altsyncram` no relatório de mapeamento; o Fitter, porém, parou no erro 170011. A quarta compilação, de 18/12/2026 das 17:33 às 17:47 (log em `quartus/relatorios/2026-12-18-quartus-acelerador-4.txt` e relatório `quartus/relatorios/2026-12-18-quartus-acelerador-4-fit.rpt`, linhas 4851 a 4855), concluiu o Fitter e confirmou a distribuição: `conv_rom` 4 blocos (20.400 bits), `dense_rom` 64 blocos (512.512 bits), `bias_rom` 1 bloco (7.552 bits), total de 69 blocos e 540.464 bits para as três ROMs, mais 1 bloco de `altshift_taps` (45 bits), 70 blocos de 553 (12,66%) e 716.800 bits de implementação alocados (70 × 10.240). O dispositivo ficou com 150 blocos M10K, dos quais 80 são da `img_mem`; os avisos 276007 e 127005 não reapareceram. A temporização não atende a 50 MHz (Fmax de 28,88 MHz e folga de setup de -14,627 ns), o que não altera a distribuição das ROMs. A simulação verifica apenas o comportamento funcional da ROM.

## Leitura e latência

`re_w` habilita a leitura de peso e `re_b` a de viés. O contrato é o do RTL: com endereço e habilitação estáveis antes da borda de subida, o registrador de saída captura a palavra da ROM e é atualizado **logo após essa mesma borda**. Há, portanto, uma única borda de relógio entre aplicar o endereço e obter o dado, e não uma borda adicional. No mesmo ciclo do endereço, antes da borda, a saída ainda mantém o valor anterior. Sem `re`, as saídas ficam retidas. `rst_n` assíncrono, ativo em nível baixo, zera apenas os registradores de saída, porque a ROM não tem estado a redefinir.

O testbench confere o contrato nos dois instantes para cada uma das 6.790 leituras (6.554 de peso e 236 de viés): logo depois de aplicar endereço e habilitação, no mesmo ciclo, a saída tem de manter o valor anterior; depois da borda de subida, tem de entregar o dado solicitado. A retenção é exercitada nos três bancos: o testbench lê um dado, desabilita as leituras e troca o endereço para outro de conteúdo diferente, conferindo que as saídas não mudam no mesmo ciclo nem depois de duas bordas. Em seguida reabilita a leitura e confirma que o endereço novo entrega o outro dado, o que prova que a troca não era inofensiva. São 6 verificações de retenção.

### Caminhos na síntese

O `$readmemh` usa o caminho relativo `rtl/init/...`, que vale quando a simulação roda na raiz do repositório. O Quartus resolve caminhos relativos a partir da pasta do projeto. No projeto do acelerador, `quartus/compilar.sh` (linhas 43 a 50) já copia `rtl/` inteiro, inclusive `rtl/init/`, e `mem/test_images.mem` para a pasta temporária do projeto; com isso os caminhos relativos funcionam sem mudar o RTL, e a segunda e a quarta compilações leram os três bancos como `altsyncram` (69 blocos M10K, ver acima).

## Arquivos derivados e comandos

`mem/` é a fonte da verdade e não é alterado. O script `scripts/gerar_init_param.py` lê os dez arquivos `.mem` de pesos e vieses, confere as contagens, monta os três bancos e grava:

- `rtl/init/param_conv_w.mem`, 2.550 linhas hexadecimais de 2 dígitos;
- `rtl/init/param_dense_w.mem`, 4.004 linhas hexadecimais de 32 dígitos;
- `rtl/init/param_bias.mem`, 236 linhas hexadecimais de 8 dígitos.

O script executa nesta ordem: lê os dez arquivos `.mem` de `mem/` e confere as contagens; monta os três bancos em memória; grava os três arquivos em `rtl/init/`; e, por fim, lê de volta o que gravou e compara com `mem/`, banco por banco, incluindo a reconstrução das palavras densas byte a byte e a conferência das posições de preenchimento. A comparação é, portanto, depois da gravação, e não antes. A saída do script termina com `Conferencia contra mem/: OK (pesos, vieses e preenchimento)`.

```bash
make init          # gera rtl/init/ a partir de mem/
make sim-param     # TEST PASSED, 61.706 verificações, 0 erros, vvp retorna 0
make sim-param-bug # TEST FAILED, 2.527 erros, vvp retorna 1; o alvo confirma a falha
```

`make sim` e `make sim-bug` da MAC continuam iguais.

## Resumo dos dois logs

Log do RTL correto, `sim/logs/param_mem_ok.log`:

```text
 camada |    pesos | erros |  vieses | erros
 conv1  |      150 |     0 |       6 |     0
 conv2  |     2400 |     0 |      16 |     0
 fc1    |    48000 |     0 |     120 |     0
 fc2    |    10080 |     0 |      84 |     0
 fc3    |      840 |     0 |      10 |     0
--------------------------------------------------------------
 preenchimento (zeros): 5144 verificacoes, 0 erros
 latencia de 1 ciclo:  6790 verificacoes, 0 erros
 retencao (re = 0):    6 verificacoes, 0 erros
 total pesos:  61470 verificacoes, 0 erros
 total vieses: 236 verificacoes, 0 erros
 ciclos simulados: 13604
 *** TEST PASSED (61706 verificacoes, 0 erros) ***
==============================================================
tb/tb_param_mem.sv:438: $finish called at 136040000 (1ps)
Código de saída do vvp: 0
```

O total de 61.706 é 61.470 pesos + 236 vieses. O preenchimento de 5.144 zeros e as verificações de latência (6.554 de pesos + 236 de vieses) e de retenção são contados em separado e não entram no total.

Log da falha injetada, `sim/logs/param_mem_bug.log`, com `-DINJECT_BUG` deslocando o endereço do banco de convolução em 1:

```text
 preenchimento (zeros): 5144 verificacoes, 0 erros
 latencia de 1 ciclo:  6790 verificacoes, 0 erros
 retencao (re = 0):    6 verificacoes, 1 erros
 total pesos:  61470 verificacoes, 2526 erros
 total vieses: 236 verificacoes, 0 erros
 ciclos simulados: 13604
 *** TEST FAILED (2527 erros) ***
==============================================================
FATAL: tb/tb_param_mem.sv:442: testbench detectou divergencia entre a memoria e mem/
       Time: 136040000  Scope: tb_param_mem.main
Código de saída do vvp: 1
```

Os erros de conteúdo ficam todos nas convoluções (150 de 150 em conv1 e 2.376 de 2.400 em conv2), como esperado de um deslocamento no banco `conv_w`: as camadas densas e os vieses, que não foram deslocados, continuam com zero erros. As 24 coincidências de conv2 são pares de pesos vizinhos iguais dentro da própria camada: com o endereço adiantado em 1, a comparação do peso i com o peso i + 1 acerta exatamente nesses 24 pares. No fim do banco, o último peso de conv2 é `fe` e o primeiro de conv1 é `00`, então a comparação da volta ao início reprova. A retenção soma mais 1 erro, porque a releitura do endereço novo do banco convolucional, feita para provar que o endereço seleciona outro dado, também recebe o peso deslocado.

## O que isto permite descrever no TCC

- Capítulo 3, seção de arquitetura do acelerador: a organização da memória de parâmetros, com larguras, profundidades, endereçamento por camada, empacotamento de 16 pesos por palavra e justificativa da banda de 128 bits, agora descrita como **implementada e verificada em simulação**.
- Capítulo 4, seção de implementação e verificação funcional: a parte da memória com 61.706 valores conferidos contra `mem/`. Na etapa deste documento a comporta ainda estava fechada, porque exigia também o controlador e o caminho de dados (M2.3 e M2.4); com a rede completa e a equivalência bit a bit nas 100 imagens documentadas em `docs/caminho_dados.md`, a seção está liberada.
- A contagem de M10K do modelo é 56 blocos; a quarta compilação, concluída pelo Fitter, confirmou 69 blocos para as três ROMs (4 + 64 + 1, contra os 56 do modelo) e mais 1 de `altshift_taps`, 70 no total, 12,66% dos 553 M10K do dispositivo.
