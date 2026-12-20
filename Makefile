# Verificação da MAC INT8 (M2.2), da memória de parâmetros (M2.3), dos buffers
# de ativação (M2.3), do arranjo de 16 MACs da estimativa (M2.5) e do caminho
# de dados (M2.4, passos 1 a 4: conv1, conv2, fc1, fc2, fc3 e rede completa) no
# Linux com Icarus Verilog. Os alvos sem -bug executam o RTL correto; os com
# -bug exigem a reprovação pelo testbench. clean remove os binários de
# simulação e preserva os logs de evidência.
.PHONY: sim sim-bug sim-param sim-param-bug sim-act sim-act-bug sim-array \
        sim-array-bug sim-ctrl sim-ctrl-bug sim-conv1 sim-conv1-bug \
        sim-conv2 sim-conv2-bug sim-fc12 sim-fc12-bug sim-rede sim-rede-bug \
        sim-top sim-top-bug \
        sim-requant sim-requant-bug vetores-pool1 vetores-pool2 \
        vetores-fc1 vetores-fc2 \
        vetores-requant conferir-pool1 cronograma vetores-ctrl init \
        lint-quartus clean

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

# Caminho de dados da conv1 (M2.4, passo 1): pool1 das 100 imagens conferido
# bit a bit contra sim/vetores/pool1_ref.mem, gerado por `make vetores-pool1`.
sim-conv1:
	./sim/run_conv1_sim.sh

sim-conv1-bug:
	@codigo=0; saida=$$(./sim/run_conv1_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Caminho de dados da conv2 (M2.4, passo 2): conv1 e conv2 encadeadas, pool2
# das 100 imagens conferido bit a bit contra sim/vetores/pool2_ref.mem.
sim-conv2:
	./sim/run_conv2_sim.sh

sim-conv2-bug:
	@codigo=0; saida=$$(./sim/run_conv2_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Caminho de dados completo (M2.4, passo 3): conv1, conv2, fc1 e fc2
# encadeadas, com os 20.400 valores das densas conferidos bit a bit contra
# sim/vetores/fc1_ref.mem e sim/vetores/fc2_ref.mem.
sim-fc12:
	./sim/run_fc12_sim.sh

sim-fc12-bug:
	@codigo=0; saida=$$(./sim/run_fc12_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Rede completa (M2.4, passo 4): conv1, conv2, fc1, fc2 e fc3 encadeadas,
# com os 1.000 logits int32 e as 100 classes conferidos bit a bit contra
# mem/test_logits_int8.mem e mem/test_pred_int8.mem.
sim-rede:
	./sim/run_rede_sim.sh

sim-rede-bug:
	@codigo=0; saida=$$(./sim/run_rede_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Topo da DE10-Standard (M2.5, passo 1): 100 imagens no chip, selecao por
# SW[6:0], inicio por KEY[1], classe contra mem/test_pred_int8.mem, contador
# de 36.432 ciclos e padroes dos displays de 7 segmentos.
sim-top:
	./sim/run_top_sim.sh

sim-top-bug:
	@codigo=0; saida=$$(./sim/run_top_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Requantização isolada (M2.4, passo 1), contra vetores gerados fora do RTL.
sim-requant:
	./sim/run_requant_sim.sh

sim-requant-bug:
	@codigo=0; saida=$$(./sim/run_requant_sim.sh --bug) || codigo=$$?; \
	printf '%s\n' "$$saida"; \
	test "$$codigo" -eq 1 && printf '%s\n' "$$saida" | grep -Eq '^ \*\*\* TEST FAILED \([1-9][0-9]* erros\) \*\*\*$$'

# Vetores da requantização, gerados por script a partir de mem/quant_params.json.
vetores-requant:
	python3 scripts/gerar_vetores_requant.py

# Vetor do pool1 das 100 imagens, exportado pela referência em C.
vetores-pool1:
	$(MAKE) -C sw vetores-pool1

# Vetor do pool2 das 100 imagens, exportado pela referência em C.
vetores-pool2:
	$(MAKE) -C sw vetores-pool2

# Vetor da fc1 das 100 imagens (12.000 valores), exportado pela referência em C.
vetores-fc1:
	$(MAKE) -C sw vetores-fc1

# Vetor da fc2 das 100 imagens (8.400 valores), exportado pela referência em C.
vetores-fc2:
	$(MAKE) -C sw vetores-fc2

# Confere o vetor do pool1 contra um recálculo direto de mem/, sem o código do C.
conferir-pool1:
	python3 scripts/conferir_pool1.py

# Rastro ciclo a ciclo da hipótese 2, lido por tb/tb_ctrl_conv.sv.
vetores-ctrl:
	python3 scripts/cronograma_saidas.py --exportar-h2 sim/vetores/ctrl_conv_h2.mem \
	> /dev/null

# Lint do Quartus do acelerador: só quartus_map --analysis_and_elaboration,
# sobre a mesma cópia em pasta ASCII que quartus/compilar.sh monta. Código
# diferente de 0 se houver erro.
lint-quartus:
	./quartus/lint.sh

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
	      sim/build/ctrl_ok.vvp sim/build/ctrl_bug.vvp \
	      sim/build/conv1_ok.vvp sim/build/conv1_bug.vvp \
	      sim/build/conv2_ok.vvp sim/build/conv2_bug.vvp \
	      sim/build/fc12_ok.vvp sim/build/fc12_bug.vvp \
	      sim/build/rede_ok.vvp sim/build/rede_bug.vvp \
	      sim/build/top_de10_ok.vvp sim/build/top_de10_bug.vvp \
	      sim/build/conv_datapath_fc12_bug.sv \
	      sim/build/conv_datapath_rede_bug.sv \
	      sim/build/top_de10_bug.sv \
	      sim/build/requant_ok.vvp sim/build/requant_bug.vvp
