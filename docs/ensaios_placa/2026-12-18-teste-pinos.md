# Teste dos pinos na DE10-Standard (18/12/2026)

Projeto de teste fora do repositório (`~/Documents/TCC/teste-placa/`), com os mesmos
67 pinos de `quartus/acelerador/acelerador.qsf` (`CLOCK_50`, `KEY[3:0]`, `SW[9:0]`,
`HEX0` a `HEX5`, `LEDR[9:0]`). Compilado no Quartus Prime 25.1 Lite: 0 erros,
45 de 41.910 ALMs, 67 de 499 pinos.

Gravado pelo USB-Blaster II (JTAG, `quartus_pgm -c 1 -m jtag -o "p;teste_pinos.sof@2"`),
sem cartão microSD necessário. Resultado conferido por mim na placa, tudo como esperado:

- contador de segundos em HEX3:HEX2, de 1 em 1 s (relógio de 50 MHz);
- SW0 a SW9 acendendo LEDR0 a LEDR9, e SW0 a SW7 em hexadecimal em HEX1:HEX0;
- KEY1 somando 1 por toque em HEX5, sem pular;
- KEY1, KEY2 e KEY3 mostrando 1, 2 e 3 em HEX4;
- KEY0 zerando os contadores.

Confirma a gravação por JTAG, o relógio, os botões, as chaves (com o padrão de I/O
do `.qsf`), os LEDs e os seis displays (segmentos ativos em nível baixo). As posições
físicas do SW10 e do JP3 não foram fotografadas.
