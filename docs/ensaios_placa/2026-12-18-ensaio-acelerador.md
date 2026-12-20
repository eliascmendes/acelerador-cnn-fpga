# Ensaio do acelerador na DE10-Standard (18/12/2026)

Arquivo gravado: `quartus/acelerador/output_files/acelerador.sof` (4ª compilação, `entrada/2026-12-18-quartus-acelerador-4.txt`).
**Ensaio funcional a 50 MHz com folga de setup negativa (−14,627 ns, Fmax 28,88 MHz no modelo lento): não vale como medida de T_HW.**

Preencher HEX5 (classe) e HEX3..HEX0 (contador, esperado 8E49) depois de cada KEY1.

| Imagem | Classe esperada | HEX5 visto | HEX3..HEX0 visto | OK? |
|---:|:-:|:-:|:-:|:-:|
| 0 | 7 | 7 | 8E49 | sim |
| 1 | 2 |  |  |  |
| 2 | 1 |  |  |  |
| 3 | 0 |  |  |  |
| 4 | 4 |  |  |  |
| 5 | 1 |  |  |  |
| 6 | 4 |  |  |  |
| 7 | 9 |  |  |  |
| 8 | 5 |  |  |  |
| 9 | 9 |  |  |  |
| 10 | 0 |  |  |  |
| 11 | 6 |  |  |  |
| 12 | 9 |  |  |  |
| 13 | 0 |  |  |  |
| 14 | 1 |  |  |  |
| 15 | 5 |  |  |  |

Observações (LED de índice inválido, display estranho, resultado que muda ao repetir a mesma imagem etc.):

- 18/12/2026: só a imagem 0 foi testada (um toque em KEY1), resultado igual ao esperado (7 e 8E49). As imagens 1 a 15 e o teste de estabilidade (10 toques seguidos na mesma imagem) ficaram para a próxima sessão com a placa.

