# Verificação da MAC INT8 (M2.2), da memória de parâmetros (M2.3), dos buffers
# de ativação (M2.3) e do arranjo de 16 MACs da estimativa (M2.5) no Linux com
# Icarus Verilog. Os alvos sem -bug executam o RTL correto; os com -bug exigem a
# reprovação pelo testbench. clean remove os binários de simulação e preserva os
# logs de evidência.
.PHONY: sim sim-bug sim-param sim-param-bug sim-act sim-act-bug sim-array \
        sim-array-bug sim-ctrl sim-ctrl-bug cronograma vetores-ctrl init clean

sim:
	./sim/run_sim.sh

sim-bug:
	@codigo=0; saida=$$(./sim/run_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Memória de parâmetros: gera rtl/init/ a partir de mem/ (mem/ nunca muda).
init:
	python3 scripts/gerar_init_param.py

sim-param:
	./sim/run_param_sim.sh

sim-param-bug:
	@codigo=0; saida=$$(./sim/run_param_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Buffer de ativações: imagem de mem/ escrita e relida pelo testbench.
sim-act:
	./sim/run_act_sim.sh

sim-act-bug:
	@codigo=0; saida=$$(./sim/run_act_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Arranjo de 16 MACs da estimativa da M2.5: cadeia de entradas e mux de saída.
sim-array:
	./sim/run_array_sim.sh

sim-array-bug:
	@codigo=0; saida=$$(./sim/run_array_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^Verificacoes: [0-9]+ \| Erros: [1-9][0-9]*$$'

# Controlador das convoluções (M2.3, passo 3), contra o rastro da hipótese 2.
sim-ctrl:
	./sim/run_ctrl_sim.sh

sim-ctrl-bug:
	@codigo=0; saida=$$(./sim/run_ctrl_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^Verificacoes: [0-9]+ \| Erros: [1-9][0-9]*$$'

# Rastro ciclo a ciclo da hipótese 2, lido por tb/tb_ctrl_conv.sv.
vetores-ctrl:
	python3 scripts/cronograma_saidas.py --exportar-h2 sim/vetores/ctrl_conv_h2.mem \
	> /dev/null

# Cronograma da conv1 e da conv2 nas duas ordens de saída da M2.4: conta
# analítica, sem RTL. A saída fica em docs/logs/cronograma_saidas.log.
cronograma:
	@codigo=0; python3 scripts/cronograma_saidas.py > docs/logs/cronograma_saidas.log || codigo=$$?; \
	cat docs/logs/cronograma_saidas.log; exit $$codigo

clean:
	$(RM) sim/build/mac_ok.vvp sim/build/mac_bug.vvp \
	      sim/build/param_ok.vvp sim/build/param_bug.vvp \
	      sim/build/act_ok.vvp sim/build/act_bug.vvp \
	      sim/build/array_ok.vvp sim/build/array_bug.vvp \
	      sim/build/ctrl_ok.vvp sim/build/ctrl_bug.vvp
