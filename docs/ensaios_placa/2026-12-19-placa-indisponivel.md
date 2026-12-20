# Placa indisponível até janeiro (19/12/2026)

Fico sem acesso à DE10-Standard até janeiro de 2027, ainda sem data definida.

Consequências para o trabalho:

- Nenhuma tarefa deve depender da placa até lá: gravação por JTAG, ensaio das 100 classes, leituras do contador, estabilidade, T_SW no ARM e console serial ficam para janeiro.
- O trabalho dos 100 MHz segue normalmente, porque só depende de simulação e de compilação no Quartus. A porta de temporização (folga ≥ 0 nos 4 modelos) continua sendo o critério.
- Até o ensaio na placa, o T_HW é o número de ciclos medido na simulação do topo dividido pela frequência do núcleo com temporização fechada. No texto, ele aparece como estimativa por simulação, não como medida na placa. O ensaio de 18/12 (imagem 0, classe 7, contador 8E49) segue registrado como ensaio funcional do RTL anterior.
- A compilação de referência dos 50 MHz (log `-5`) vale como número de síntese e de temporização. A gravação dela na placa fica para janeiro, junto com a dos 100 MHz.
- Quando eu tiver a placa de novo, aviso por aqui. Até lá, as pendências da placa ficam como estão na minha lista de pendências.
