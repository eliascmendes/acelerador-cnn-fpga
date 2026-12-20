# Plano de temporização do acelerador (decidido em 19/12/2026)

## Por que

A 4ª compilação (18/12/2026, `entrada/2026-12-18-quartus-acelerador-4.txt`) cabe no chip: 15.802 de 41.910 ALMs, 150 de 553 M10K e 96 de 112 DSP. A imagem 0 deu a classe 7 e o contador 8E49 na placa (`entrada/2026-12-18-ensaio-acelerador-placa.md`). Mas a temporização não fecha:

- **Fmax de 28,88 MHz** e **folga de setup de −14,627 ns** a 50 MHz no modelo lento (Slow 1100mV 85C).
- Os dois modelos rápidos passam.

O ensaio na placa a 50 MHz é só funcional. Ele não serve para o T_HW, porque o circuito roda acima da Fmax garantida.

**Suspeita principal:** o `rtl/requant.sv`. Ele faz num único ciclo a soma com o viés, o produto de 64 × 64 bits (5 DSPs em cadeia por pista; 16 pistas, 80 DSPs), o arredondamento, o deslocamento de 40, a ReLU e a saturação. A suspeita não está confirmada: o relatório detalhado de caminhos ficava em `/tmp/tcc_quartus_build` e se perdeu no reinício da máquina.

**Outro ponto:** os 16 bancos do `act_buf` ficaram em 20.762 registradores, e não em M10K.

## Decisões

1. **Frequência:** fechar 50 MHz primeiro, com o relógio da placa e sem PLL, com folga ≥ 0 nos quatro modelos. É o ponto seguro. Depois, tentar 100 MHz com PLL. Se 100 MHz não fechar em até dois ciclos de trabalho, fixo a PLL na maior frequência que fecha e registro a Fmax alcançada.
2. **Compilações:** nas rodadas de ajuste, a compilação e a análise de temporização podem ser feitas sem mim, como ensaio. Número para o texto só sai da compilação final que eu rodo, com o log aqui em `entrada/`. A gravação na placa continua comigo.
3. **Cap. 4:** a proposta de 18/12 (Cap. 4 com os 36.425 ciclos) fica recusada por enquanto. O pipeline muda os ciclos e o T_HW, e o capítulo volta quando os números estiverem estáveis.
4. **Regra daqui em diante:** nenhuma mudança no RTL sintetizado é dada como pronta sem a compilação completa com código 0, folga de setup e de hold ≥ 0 nos quatro modelos, sem latch e sem memória fora do M10K por engano. Nenhum T_HW ou ganho entra no texto sem isso.

## Passos

### 1. Instrumentação

- **`quartus/compilar.sh`:**
  - pasta de compilação padrão fora do `/tmp` (por exemplo `~/.cache/tcc_quartus_build`);
  - ao fim do fluxo, `quartus_sta -t quartus/acelerador/caminhos.tcl` gera `output_files/acelerador.caminhos.rpt` com os 20 piores caminhos de setup e de hold nos quatro modelos (`report_timing -npaths 20 -detail full_path`).
- **Códigos de saída de `compilar.sh`:**
  - **4** quando qualquer folga de setup ou de hold for negativa;
  - **5** com aviso de latch (10240) ou memória do `act_buf` ou da `img_mem` fora do M10K.
  - Assim, "compilou mas não fecha" deixa de passar em silêncio.
- **`make lint-quartus`:** só `quartus_map --analysis_and_elaboration`, uns 2 minutos, para pegar antes da compilação completa o que o Icarus aceita e o Quartus recusa.
- **Diagnóstico:** compilar o RTL atual e guardar os 20 piores caminhos em `quartus/relatorios/`, para confirmar ou descartar o `requant`.

### 2. Fechar 50 MHz

- **`rtl/requant.sv` em três etapas registradas:**
  - (1) soma com o viés em 33 bits;
  - (2) produto pelo M0 com a largura mínima (33 × 32 bits), com os registradores de dado sem reset, para que o Quartus use os registradores internos dos DSPs;
  - (3) arredondamento, deslocamento, ReLU e saturação.
  - `valid_out` com latência 3; a falha injetada continua.
- **`rtl/conv_datapath.sv`:** atrasar o contexto (`s3_*` nas convoluções; `d_s2_*` e `rq_sel_d` nas densas) para casar com a nova latência; atualizar a tabela de latência em `docs/caminho_dados.md`.
- **Ciclos:** recompilar, ler o relatório de caminhos e atacar o próximo pior caminho, até a folga ficar ≥ 0 nos quatro modelos.
- **`rtl/act_buf.sv`:** fazer os 16 bancos irem para M10K.
- **Atualizar a nova contagem em todos os lugares** (`grep -rn "36425\|36\.425\|8E49"`): `CICLOS_IMG` em `tb/tb_top_de10.sv`, a soma em `tb/tb_rede.sv`, `docs/topo_placa.md`, `Makefile`, `README.md` e a 3.6 do Cap. 3, ao lado dos 36.404 estimados.

### 3. 100 MHz (proposta seguinte)

- **PLL de 50 para 100 MHz:** IP `altera_pll`, gerado por linha de comando, num invólucro `rtl/clk_core.sv` que deixa o relógio passar direto na simulação.
- **`.sdc`:** `derive_pll_clocks` e `derive_clock_uncertainty`; o sinal `locked` entra no reset.
- **Pipeline mais fundo** onde o relatório apontar.
- **T_HW:** passa a ser ciclos ÷ frequência do núcleo, com a frequência declarada no topo e na documentação.

### 4. Comigo

- Compilação final, com o log em `entrada/`.
- Gravação e ensaio na placa: as 100 classes, 30 leituras do contador e 10 inícios seguidos com a mesma imagem.
- Depois, o Cap. 4 com os números definitivos.

## Verificação em cada rodada

- **Bancos em lote, em segundo plano:**
  - `make sim-requant sim-requant-bug sim-act sim-act-bug sim-conv1 sim-conv2 sim-fc12 sim-rede sim-rede-bug sim-top sim-top-bug`;
  - os resultados normais seguem com 0 erros (rede com 1.500 verificações, topo com 1.243, as 100 classes iguais a `mem/test_pred_int8.mem`);
  - as falhas injetadas seguem reprovando.
- **`make lint-quartus` sem erro** antes de cada compilação completa.
- **`compilar.sh acelerador` com código 0**, folga ≥ 0 nos quatro modelos e o relatório de caminhos guardado em `quartus/relatorios/`.
