# Verificação da MAC INT8 no Linux (M2.2)

Em 02/12/2026, o Icarus Verilog 12.0 reproduziu as cinco fases do ensaio de 06/11/2026. A tabela “Unidade MAC INT8” do [README](../README.md) coincide com os dois resumos por fase.

Na raiz do repositório, `make sim` executa a MAC correta. Foram 2 + 19 + 20.000 + 420.000 + 850 = 440.871 verificações e zero erros. Na última fase, os dez acumuladores da camada fc3 para a imagem de teste 0 coincidiram bit a bit com os valores de referência. [Log do RTL correto](../sim/logs/sim_ok.log).

Com `make sim-bug`, a extensão com zero do operando `b` faz o primeiro produto da fase 2, (−128) × (−128), resultar em −16.384. O valor esperado é 16.384. O testbench contou 0 + 15 + 19.271 + 419.999 + 832 = 440.117 erros, registrou `TEST FAILED` e o simulador devolveu código 1. O alvo do Makefile reconhece essa reprovação e termina com sucesso. [Log da falha injetada](../sim/logs/sim_bug.log).

No Capítulo 3, o ensaio preliminar de verificação da MAC isolada pode ser descrito como reproduzido no Linux. A seção de verificação funcional do acelerador no Capítulo 4 depende do RTL das memórias, do controlador e do caminho de dados, com comparação bit a bit nas 100 imagens (M2.3 e M2.4).
