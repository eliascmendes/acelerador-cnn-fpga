# Pinos da DE10-Standard do acelerador (`quartus/acelerador/acelerador.qsf`)

Pinos das portas de `rtl/top_de10.sv` copiados do *DE10-Standard User Manual* (TERASIC, revisão de 20/03/2018), tabelas 3-5 (relógios), 3-6 (chaves), 3-7 (botões), 3-8 (LEDs) e 3-9 (displays de 7 segmentos). São 67 pinos: 1 de `CLOCK_50`, 4 de `KEY`, 10 de `SW`, 10 de `LEDR` e 42 de `HEX0` a `HEX5` (6 displays × 7 segmentos). Cada linha do `.qsf` tem `set_location_assignment` e `set_instance_assignment -name IO_STANDARD`; a página é a impressa no rodapé do manual.

## Padrão de I/O das chaves (JP3)

O manual traz `Depend on JP3` na coluna de padrão de I/O das dez chaves `SW[9:0]` (tabela 3-6, p. 23). No mesmo manual, a seção 3.6.4 e a tabela 3-13 (p. 28) descrevem o jumper JP3, que controla a tensão de `VCCIO5B` e `VCCIO8A` (3,3 V, 2,5 V, 1,8 V ou 1,5 V), e indicam a posição de fábrica: pinos 5 e 6 em curto para 2,5 V. O `.qsf` usa `2.5 V` nas chaves, coerente com essa posição de fábrica. A posição física do JP3 na placa fica para conferir antes de gravar: se o jumper estiver em outra posição, o padrão das chaves no `.qsf` precisa mudar junto.

Os demais pinos (relógio, botões, LEDs e displays) têm `3.3V` na coluna do manual; o `.qsf` usa `3.3-V LVTTL`, que é o nome do padrão no Quartus.

## Pinos

| Sinal | Pino | Padrão de I/O | Tabela | Página |
|---|---|---|---|---|
| `CLOCK_50` | `PIN_AF14` | 3,3 V (`3.3-V LVTTL`) | 3-5 | 20 |
| `KEY[0]` | `PIN_AJ4` | 3,3 V (`3.3-V LVTTL`) | 3-7 | 23 |
| `KEY[1]` | `PIN_AK4` | 3,3 V (`3.3-V LVTTL`) | 3-7 | 23 |
| `KEY[2]` | `PIN_AA14` | 3,3 V (`3.3-V LVTTL`) | 3-7 | 23 |
| `KEY[3]` | `PIN_AA15` | 3,3 V (`3.3-V LVTTL`) | 3-7 | 23 |
| `SW[0]` | `PIN_AB30` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[1]` | `PIN_Y27` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[2]` | `PIN_AB28` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[3]` | `PIN_AC30` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[4]` | `PIN_W25` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[5]` | `PIN_V25` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[6]` | `PIN_AC28` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[7]` | `PIN_AD30` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[8]` | `PIN_AC29` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `SW[9]` | `PIN_AA30` | 2,5 V (`2.5 V`); manual: `Depend on JP3` | 3-6 | 23 |
| `LEDR[0]` | `PIN_AA24` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[1]` | `PIN_AB23` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[2]` | `PIN_AC23` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[3]` | `PIN_AD24` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[4]` | `PIN_AG25` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[5]` | `PIN_AF25` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[6]` | `PIN_AE24` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[7]` | `PIN_AF24` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[8]` | `PIN_AB22` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `LEDR[9]` | `PIN_AC22` | 3,3 V (`3.3-V LVTTL`) | 3-8 | 23 |
| `HEX0[0]` | `PIN_W17` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX0[1]` | `PIN_V18` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX0[2]` | `PIN_AG17` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX0[3]` | `PIN_AG16` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX0[4]` | `PIN_AH17` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX0[5]` | `PIN_AG18` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX0[6]` | `PIN_AH18` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX1[0]` | `PIN_AF16` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX1[1]` | `PIN_V16` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX1[2]` | `PIN_AE16` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX1[3]` | `PIN_AD17` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX1[4]` | `PIN_AE18` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX1[5]` | `PIN_AE17` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX1[6]` | `PIN_V17` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX2[0]` | `PIN_AA21` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX2[1]` | `PIN_AB17` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX2[2]` | `PIN_AA18` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX2[3]` | `PIN_Y17` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX2[4]` | `PIN_Y18` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX2[5]` | `PIN_AF18` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX2[6]` | `PIN_W16` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX3[0]` | `PIN_Y19` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX3[1]` | `PIN_W19` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX3[2]` | `PIN_AD19` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX3[3]` | `PIN_AA20` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX3[4]` | `PIN_AC20` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX3[5]` | `PIN_AA19` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX3[6]` | `PIN_AD20` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX4[0]` | `PIN_AD21` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 24 |
| `HEX4[1]` | `PIN_AG22` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX4[2]` | `PIN_AE22` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX4[3]` | `PIN_AE23` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX4[4]` | `PIN_AG23` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX4[5]` | `PIN_AF23` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX4[6]` | `PIN_AH22` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX5[0]` | `PIN_AF21` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX5[1]` | `PIN_AG21` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX5[2]` | `PIN_AF20` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX5[3]` | `PIN_AG20` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX5[4]` | `PIN_AE19` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX5[5]` | `PIN_AF19` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |
| `HEX5[6]` | `PIN_AB21` | 3,3 V (`3.3-V LVTTL`) | 3-9 | 25 |

Fonte: TERASIC (2018), tabelas 3-5 a 3-9, p. 20 a 25; tabela 3-13, p. 28, para o JP3.

## Conferência das duas extrações do manual

Duas extrações independentes do manual são feitas com `pdftotext` e comparadas por `scripts/conferir_pinos_de10.py`: a primeira extrai o documento inteiro com `pdftotext -layout` e divide as páginas pelo caractere de quebra de página; a segunda extrai página a página com `pdftotext -f P -l P -layout`, varrendo as 134 páginas. O script também confere a tabela acima, o `.qsf` (pinos, `IO_STANDARD`, contagem) e as portas de `rtl/top_de10.sv`.

Comando, na raiz do repositório:

```
python3 scripts/conferir_pinos_de10.py ~/Downloads/DE10-Standard_User_manual.pdf
```

Saída literal:

```
manual: /home/eliasmendes/Downloads/DE10-Standard_User_manual.pdf
portas de top_de10.sv: 10 sinais, 67 bits
extracao 1 (documento inteiro, pdftotext -layout): 72 pinos
extracao 2 (pagina a pagina, pdftotext -f P -l P -layout): 72 pinos
pinos das tabelas fora do topo (nao usados): CLOCK2_50, CLOCK3_50, CLOCK4_50, HPS_CLOCK1_25, HPS_CLOCK2_25
diferencas entre as duas extracoes: 0
tabela 3-5: 1 pinos usados
tabela 3-6: 10 pinos usados
tabela 3-7: 4 pinos usados
tabela 3-8: 10 pinos usados
tabela 3-9: 42 pinos usados
pinos usados pelo topo nas tabelas 3-5 a 3-9: 67
docs/pinos_de10.md: 67 linhas de pino
acelerador.qsf: 67 set_location_assignment, 67 IO_STANDARD
OK: 67 pinos conferidos nas duas extracoes, no docs e no .qsf
```

Código de saída: 0. O log também está em `docs/logs/pinos_de10.log`.

O manual tem 72 pinos nas tabelas 3-5 a 3-9; os 5 de outros relógios (`CLOCK2_50`, `CLOCK3_50`, `CLOCK4_50`, `HPS_CLOCK1_25` e `HPS_CLOCK2_25`) não são usados pelo topo e ficam fora da tabela. Os 67 pinos usados batem entre as duas extrações, com a tabela e a página de cada um, e com o `.qsf`.

## Pendências

- Conferir a posição física do jumper JP3 na placa (posição de fábrica: pinos 5 e 6 em curto, 2,5 V, tabela 3-13, p. 28). O `.qsf` usa `2.5 V` nas chaves `SW[9:0]` por causa dessa posição; jumper em outra posição exige ajustar o `IO_STANDARD` das chaves.
- A quinta compilação, se houver, usa o bloco de comandos de `quartus/acelerador/README.md`, com a saída em `entrada/AAAA-MM-DD-quartus-acelerador-5.txt`; as quatro compilações de 18/12/2026 estão registradas em `quartus/relatorios/`, com recursos, temporização e a violação da meta de 50 MHz na quarta.
