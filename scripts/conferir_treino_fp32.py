#!/usr/bin/env python3
# Conferencia das evidencias do treino em FP32.
# Executar na raiz do repositorio:
#   /usr/bin/python3 scripts/conferir_treino_fp32.py | tee model/treino_fp32/conferencia.log
# Cada item mostra valor esperado, valor obtido e resultado. Codigo de saida 0
# se todos fecham, 1 caso contrario.
import json
import os
import re
import subprocess
import sys

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PASTA = os.path.join(RAIZ, "model", "treino_fp32")
erros = []


def confere(rotulo, esperado, obtido, ok=None):
    if ok is None:
        ok = esperado == obtido
    print(f"{'OK  ' if ok else 'ERRO'} {rotulo}: esperado {esperado}, obtido {obtido}")
    if not ok:
        erros.append(rotulo)


print("# Conferencia das evidencias do treino em FP32")
print("# Comando: /usr/bin/python3 scripts/conferir_treino_fp32.py")
print("# Executado em", os.popen("date -Iseconds").read().strip(), "em", RAIZ)
print()

# (a) hashes dos dez modelos, rodando de model/treino_fp32/
print("## (a) sha256sum -c dos dez modelos")
r = subprocess.run(["sha256sum", "-c", "modelos/SHA256SUMS"],
                   cwd=PASTA, capture_output=True, text=True)
linhas = r.stdout.strip().splitlines()
confere("arquivos conferidos", 10, len(linhas))
confere("arquivos OK", 10, sum(1 for l in linhas if l.endswith(": OK")))
confere("codigo de saida do sha256sum", 0, r.returncode)
print()

# (b) acuracias e delta A a partir de replicas.json contra replicas.log e README
print("## (b) acuracias e delta A em replicas.json, replicas.log e README")
reg = json.load(open(os.path.join(PASTA, "replicas.json")))
sementes = [x for x in reg if x["grupo"] == "sementes"]
nucleos = [x for x in reg if x["grupo"] == "arredondamento"]
confere("linhas de sementes", 10, len(sementes))
confere("linhas de threads configuradas", 6, len(nucleos))
confere("sementes 0 a 9", list(range(10)), [x["semente"] for x in sementes])
confere("threads configuradas", [1, 2, 4, 6, 12, 16], [x["threads"] for x in nucleos])

log = {}
for l in open(os.path.join(PASTA, "replicas.log")):
    m = re.match(r"(\w+) semente (\d+) threads (\d+): FP32 ([\d.]+) INT8 ([\d.]+) delta ([+-][\d.]+) iguais ([\d.]+)%", l)
    if m:
        log[(m.group(1), int(m.group(2)), int(m.group(3)))] = m.groups()
confere("linhas de replicas.log", 16, len(log))

for x in reg:
    g, s, t = x["grupo"], x["semente"], x["threads"]
    af = x["acertos_fp32"] / 100
    ai = x["acertos_int8"] / 100
    d = (x["acertos_fp32"] - x["acertos_int8"]) / 100
    confere(f"delta_pp registrado {g} s{s} t{t}", round(d, 2), round(x["delta_pp"], 2))
    lg = log.get((g, s, t))
    ok = (lg is not None and float(lg[3]) == round(af, 2)
          and float(lg[4]) == round(ai, 2)
          and float(lg[5]) == round(d, 2))
    confere(f"replicas.log {g} s{s} t{t} (FP32 {af:.2f}, INT8 {ai:.2f}, delta {d:+.2f})",
            f"FP32 {af:.2f} INT8 {ai:.2f} delta {round(d, 2):+.2f}",
            f"FP32 {lg[3]} INT8 {lg[4]} delta {lg[5]}" if lg else "ausente", ok)

readme = open(os.path.join(PASTA, "README.md")).read()


def fmt_pct(v):
    return f"{v:.2f}".replace(".", ",")


def fmt_delta(v):
    r = round(v, 2)
    if r > 0:
        return "+" + f"{r:.2f}".replace(".", ",")
    if r < 0:
        return "−" + f"{abs(r):.2f}".replace(".", ",")
    return "0,00"


def linhas_tabela(titulo):
    if titulo not in readme:
        return None
    bloco = readme.split(titulo, 1)[1].splitlines()
    linhas, iniciou = [], False
    for l in bloco:
        l = l.strip()
        if l.startswith("|") and l.endswith("|"):
            c = [x.strip() for x in l.strip("|").split("|")]
            if re.fullmatch(r"\d+", c[0]):
                linhas.append(l)
                iniciou = True
        elif iniciou:
            break
    return linhas


# Cada uma das 16 linhas das duas tabelas do README, confrontada na linha
# inteira (chave, FP32, INT8 e delta A) contra o valor calculado de replicas.json.
TABELAS = [
    ("sementes", sementes, "semente", "| Semente | FP32 (%) | INT8 (%) | ΔA (p.p.) |"),
    ("ensaios de threads", nucleos, "threads", "| Threads | FP32 (%) | INT8 (%) | ΔA (p.p.) |"),
]
for nome, grupo, chave, titulo in TABELAS:
    tab = linhas_tabela(titulo)
    if tab is None:
        confere(f"tabela do README ({nome}): cabecalho", titulo, "ausente", False)
        continue
    confere(f"tabela do README ({nome}): linhas", len(grupo), len(tab))
    for i, x in enumerate(grupo):
        d = (x["acertos_fp32"] - x["acertos_int8"]) / 100
        esperado = (f"| {x[chave]} | {fmt_pct(x['acertos_fp32']/100)} "
                    f"| {fmt_pct(x['acertos_int8']/100)} | {fmt_delta(d)} |")
        obtido = tab[i] if i < len(tab) else "ausente"
        confere(f"README ({nome}), {chave} {x[chave]}: linha completa", esperado, obtido)

# Estatisticas dos dois grupos: minimo, maximo e media de FP32, INT8 e delta A.
# Media em pontos percentuais = soma dos acertos / (100 * n).
for nome, grupo, esp in [
    ("sementes", sementes,
     {"fp32": (98.35, 99.06, 98.81), "int8": (98.35, 99.06, 98.81),
      "delta": (-0.02, 0.01, -0.001)}),
    ("ensaios de threads", nucleos,
     {"fp32": (98.85, 99.02, 98.95), "int8": (98.87, 99.04, 98.95),
      "delta": (-0.02, 0.02, -0.003)}),
]:
    n = len(grupo)
    fp = [x["acertos_fp32"] / 100 for x in grupo]
    it = [x["acertos_int8"] / 100 for x in grupo]
    dl = [(x["acertos_fp32"] - x["acertos_int8"]) / 100 for x in grupo]
    medias = {
        "fp32": round(sum(x["acertos_fp32"] for x in grupo) / (100 * n), 2),
        "int8": round(sum(x["acertos_int8"] for x in grupo) / (100 * n), 2),
        "delta": round(sum(x["acertos_fp32"] - x["acertos_int8"] for x in grupo) / (100 * n), 3),
    }
    casas = {"fp32": 2, "int8": 2, "delta": 3}
    for grandeza, valores in (("fp32", fp), ("int8", it), ("delta", dl)):
        emin, emax, emed = esp[grandeza]
        c = casas[grandeza]
        confere(f"{nome}: {grandeza} minimo", emin, round(min(valores), c))
        confere(f"{nome}: {grandeza} maximo", emax, round(max(valores), c))
        confere(f"{nome}: {grandeza} medio", emed, medias[grandeza])

frase_s = ("Nas dez sementes, a acurácia FP32 ficou entre 98,35% e 99,06%, com média de 98,81%; "
           "a INT8, entre 98,35% e 99,06%, com média de 98,81%; e ΔA de −0,02 a +0,01 p.p., "
           "com média de −0,001 p.p.")
frase_n = ("FP32 entre 98,85% e 99,02%, com média de 98,95%; INT8 entre 98,87% e 99,04%, "
           "com média de 98,95%; e ΔA de −0,02 a +0,02 p.p., com média de −0,003 p.p.")
for rotulo, frase in [("sementes", frase_s), ("ensaios de threads", frase_n)]:
    ok = frase in readme
    confere(f"README com os resumos de {rotulo}", "presente", "presente" if ok else "ausente", ok)
print()

# (c) 100 - 99,05
print("## (c) conjectura de delta A da rede do circuito")
confere("100 - 99,05 (p.p.)", 0.95, round(100 - 99.05, 2))
print()

# (d) grade.log
print("## (d) grade.log")
grade = open(os.path.join(PASTA, "grade.log")).read().splitlines()
comb = [l for l in grade if " dif " in l]
confere("combinacoes em grade.log", 77, len(comb))
dif = [float(re.search(r"dif ([+-][\d.e-]+)", l).group(1)) for l in comb]
menor = min(dif, key=abs)
confere("menor distancia absoluta (valor)", 5.97e-06, abs(menor))
linha_menor = comb[dif.index(menor)]
confere("linha de menor distancia", 0.28479996508161226, float(linha_menor.split()[1]))
confere("cbwr da menor distancia", "cbwr=COMPATIBLE", linha_menor.split()[0])
confere("thr da menor distancia", "4", linha_menor.split()[-1].split("=")[-1])
ok = "5,97 × 10⁻⁶" in readme
confere("README com a menor distancia corrigida", "presente", "presente" if ok else "ausente", ok)
print()

# (e) inicial.log e correlacoes de replicas.json
print("## (e) correlacoes de inicial.log e de replicas.json")
ini = []
for l in open(os.path.join(PASTA, "inicial.log")):
    m = re.match(r"semente (\d+) (.*)", l.strip())
    if m:
        vals = [float(v.split("=")[1]) for v in m.group(2).split()]
        ini.append((int(m.group(1)), vals))
confere("sementes em inicial.log", 8, len(ini))
s0 = [v for s, vs in ini if s == 0 for v in vs]
confere("semente 0: menor correlacao", 0.406, round(min(s0), 3))
confere("semente 0: maior correlacao", 0.833, round(max(s0), 3))
outros = [abs(v) for s, vs in ini if s != 0 for v in vs]
confere("outras 7 sementes: maior modulo", 0.099, round(max(outros), 3))
confere("outras 7 sementes: maior modulo <= 0,10", True, max(outros) <= 0.10)
ok = ("0,406 a 0,833" in readme) and ("0,099" in readme)
confere("README com as correlacoes iniciais", "presente", "presente" if ok else "ausente", ok)

s0r = [x for x in sementes if x["semente"] == 0][0]
c0 = s0r["corr"]
confere("semente 0 treinada: menor correlacao", 0.9412, round(min(c0.values()), 4))
confere("semente 0 treinada: maior correlacao", 0.9995, round(max(c0.values()), 4))
confere("pesos INT8 diferentes na conv1", 117, s0r["pesos_diferentes"]["conv1"])
confere("pesos INT8 diferentes na conv2", 2042, s0r["pesos_diferentes"]["conv2"])
confere("pesos INT8 diferentes na fc1", 41836, s0r["pesos_diferentes"]["fc1"])
confere("pesos INT8 diferentes na fc2", 9528, s0r["pesos_diferentes"]["fc2"])
confere("pesos INT8 diferentes na fc3", 831, s0r["pesos_diferentes"]["fc3"])
ok = ("0,9412 a 0,9995" in readme) and ("117 de 150" in readme)
confere("README com correlacao e diferencas de pesos", "presente", "presente" if ok else "ausente", ok)

valida = open(os.path.join(PASTA, "valida.log")).read()
confere("valida.log: acertos INT8", 9905, int(re.search(r"mem/: (\d+)", valida).group(1)))
confere("valida.log: logits divergentes", 0, int(re.search(r"divergentes: (\d+)", valida).group(1)))
print()

# (f) acuracia INT8 da rede do circuito pela referencia em C
print("## (f) acuracia INT8 da rede do circuito pela referencia em C")
cmd = ["sw/lenet5_int8", "mem", "2", "--acuracia",
       "data/test_images_10000.mem", "data/test_labels_10000.mem", "10000"]
r = subprocess.run(cmd, cwd=RAIZ, capture_output=True, text=True)
confere("codigo de saida da referencia em C", 0, r.returncode)
m = re.search(r"acertos: (\d+)", r.stdout)
confere("acertos INT8 nas 10000 imagens", 9905, int(m.group(1)) if m else None)
ok = "acuracia: 99.05% (9905 de 10000)" in r.stdout
confere("linha de acuracia", "99.05% (9905 de 10000)", "presente" if ok else "ausente", ok)
logc = open(os.path.join(RAIZ, "sw", "logs", "acuracia_int8_10000.log")).read()
ok = "acertos: 9905" in logc
confere("log salvo sw/logs/acuracia_int8_10000.log", "acertos: 9905",
        "presente" if ok else "ausente", ok)

print()
if erros:
    print(f"RESULTADO: REPROVADO, {len(erros)} item(ns) com erro: {erros}")
    sys.exit(1)
print("RESULTADO: APROVADO, 0 erros")
sys.exit(0)
