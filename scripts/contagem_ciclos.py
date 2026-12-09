"""
Contagem de ciclos, memoria e banda da LeNet-5 INT8 com 16 MACs a 50 MHz.

Fonte dos dados: mem/quant_params.json (formato dos pesos e parametros de
quantizacao). As dimensoes espaciais seguem a classe LeNet5 de
model/train_quant_lenet5.py e sao conferidas contra shape_w.

Mapeamentos (output-stationary: cada MAC acumula uma saida inteira):
  (a) grupos de 16 saidas que NAO atravessam canal: nas convolucoes as 16 MACs
      recebem o mesmo peso a cada ciclo (1 peso/ciclo). Base do projeto.
  (b) grupos que atravessam canal: ceil(N_total/16) x K. Grupos de fronteira
      precisam de ate 2 pesos distintos por ciclo. Limite inferior.
  Ideal: ceil(MACs/16) por camada (uso de 100 %).
  Pooling fundido: cada grupo de 16 saidas reune 4 janelas 2x2 completas.

Uso:
  python scripts/contagem_ciclos.py
  python scripts/contagem_ciclos.py --verificar docs/especificacao_numeros.md
Os numeros saem em formato pt-BR (milhar com espaco, decimal com virgula),
iguais aos do documento, para que --verificar possa conferir um a um.
"""

from __future__ import annotations

import io
import json
import math
import re
import sys
from contextlib import redirect_stdout
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
P = 16                    # MACs paralelas
F_HZ = 50_000_000         # relogio
BITS = 8                  # largura de peso/ativacao

# nome, tipo, entrada (C,H,W), saida (C,H,W)
CONVS = [
    ("conv1", (1, 28, 28), (6, 28, 28)),
    ("conv2", (6, 14, 14), (16, 10, 10)),
]
POOLS = [("pool1", (6, 28, 28), (6, 14, 14)), ("pool2", (16, 10, 10), (16, 5, 5))]
FCS = [("fc1", 400, 120), ("fc2", 120, 84), ("fc3", 84, 10)]
ORDER = ["conv1", "conv2", "fc1", "fc2", "fc3"]


def n(v: float, dec: int = 0) -> str:
    """Formato pt-BR: 28 154 ; 563,08"""
    s = f"{v:,.{dec}f}".replace(",", " ").replace(".", ",")
    return s


def pct(v: float) -> str:
    return f"{n(100 * v, 2)} %"


def us(cycles: int) -> str:
    return f"{n(cycles / F_HZ * 1e6, 2)} µs"


def dims(t) -> str:
    return "×".join(str(x) for x in t) if isinstance(t, tuple) else str(t)


def build_layers(qp: dict) -> list[dict]:
    layers = []
    for name, cin, cout in CONVS:
        sw = qp[name]["shape_w"]
        assert sw[0] == cout[0] and sw[1] == cin[0], f"{name}: shape_w nao confere"
        k = math.prod(sw[1:])
        hw = cout[1] * cout[2]
        layers.append(dict(name=name, kind="conv", inp=cin, out=cout, k=k, c=cout[0], hw=hw,
                           n_out=cout[0] * hw, w_b=math.prod(sw), b_b=sw[0] * 4,
                           out_b=cout[0] * hw))
    for name, nin, nout in FCS:
        sw = qp[name]["shape_w"]
        assert sw == [nout, nin], f"{name}: shape_w nao confere"
        layers.append(dict(name=name, kind="fc", inp=nin, out=nout, k=nin, c=None, hw=None,
                           n_out=nout, w_b=nin * nout, b_b=nout * 4,
                           out_b=nout * (4 if name == "fc3" else 1)))
    for l in layers:
        l["macs"] = l["n_out"] * l["k"]
    return sorted(layers, key=lambda l: ORDER.index(l["name"]))


def map_a(l):           # (ciclos, grupos)
    if l["kind"] == "conv":
        g = l["c"] * math.ceil(l["hw"] / P)
    else:
        g = math.ceil(l["n_out"] / P)
    return g * l["k"], g


def map_b(l):
    g = math.ceil(l["n_out"] / P)
    return g * l["k"], g


def map_fused(l):       # pooling fundido: 4 janelas 2x2 por grupo
    if l["kind"] != "conv":
        return map_a(l)
    windows = l["hw"] // 4
    g = l["c"] * math.ceil(windows / (P // 4))
    return g * l["k"], g


def boundary_groups(l):
    """Grupos de (b) que misturam canais e maximo de pesos distintos por ciclo."""
    if l["kind"] != "conv":
        return 0, 1
    crossing, worst = 0, 1
    for g in range(math.ceil(l["n_out"] / P)):
        first, last = g * P, min(g * P + P, l["n_out"]) - 1
        chans = last // l["hw"] - first // l["hw"] + 1
        if chans > 1:
            crossing += 1
        worst = max(worst, chans)
    return crossing, worst


def summary(label: str, cycles: int, groups: int, macs: int) -> None:
    t = cycles / F_HZ
    print(f"  {label}")
    print(f"    ciclos ................ {n(cycles)}")
    print(f"    latencia @ 50 MHz ..... {us(cycles)}")
    print(f"    uso medio das MACs .... {pct(macs / (cycles * P))}")
    print(f"    desempenho ............ {n(2 * macs / t / 1e9, 2)} GOPS")
    print(f"    vazao ................. {n(1 / t)} inferencias/s")
    print(f"    grupos de 16 saidas ... {n(groups)}")
    print(f"    com +1 ciclo por grupo  {n(cycles + groups)} ciclos = {us(cycles + groups)}")


def report(qp: dict) -> None:
    layers = build_layers(qp)
    tot_macs = sum(l["macs"] for l in layers)

    print("=" * 72)
    print(f"LeNet-5 INT8 | {P} MACs | {n(F_HZ / 1e6)} MHz | sem esperas de memoria")
    print("=" * 72)
    print("\n[1] Por camada")
    hdr = f"{'camada':6s} {'entrada':>9s} {'saida':>9s} {'K':>4s} {'MACs':>9s} {'pesos B':>8s} {'vies B':>7s} {'ativ B':>7s}"
    print(hdr)
    for l in layers:
        print(f"{l['name']:6s} {dims(l['inp']):>9s} {dims(l['out']):>9s} {l['k']:>4d} "
              f"{n(l['macs']):>9s} {n(l['w_b']):>8s} {n(l['b_b']):>7s} {n(l['out_b']):>7s}")
    for name, pin, pout in POOLS:
        print(f"{name:6s} {dims(pin):>9s} {dims(pout):>9s}  2x2  saida {n(math.prod(pout))} B, 0 MACs")
    print(f"total MACs: {n(tot_macs)}")

    print("\n[2] Ciclos por camada")
    print(f"{'camada':6s} {'(a) ciclos':>11s} {'(a) tempo':>11s} {'(a) uso':>9s} | "
          f"{'(b) ciclos':>11s} {'(b) tempo':>11s} {'(b) uso':>9s} | {'ideal':>7s} | {'fundido':>8s}")
    sums = dict(a=0, ga=0, b=0, gb=0, i=0, f=0, gf=0)
    for l in layers:
        ca, ga = map_a(l); cb, gb = map_b(l); cf, gf = map_fused(l)
        ci = math.ceil(l["macs"] / P)
        sums["a"] += ca; sums["ga"] += ga; sums["b"] += cb; sums["gb"] += gb
        sums["i"] += ci; sums["f"] += cf; sums["gf"] += gf
        l.update(ca=ca, ga=ga, cb=cb, gb=gb, ci=ci, cf=cf)
        print(f"{l['name']:6s} {n(ca):>11s} {us(ca):>11s} {pct(l['macs'] / (ca * P)):>9s} | "
              f"{n(cb):>11s} {us(cb):>11s} {pct(l['macs'] / (cb * P)):>9s} | {n(ci):>7s} | {n(cf):>8s}")
    print(f"{'total':6s} {n(sums['a']):>11s} {us(sums['a']):>11s} {pct(tot_macs / (sums['a'] * P)):>9s} | "
          f"{n(sums['b']):>11s} {us(sums['b']):>11s} {pct(tot_macs / (sums['b'] * P)):>9s} | "
          f"{n(sums['i']):>7s} | {n(sums['f']):>8s}")

    print("\n  Detalhe dos grupos (a), por canal nas convolucoes:")
    for l in layers:
        if l["kind"] == "conv":
            per = math.ceil(l["hw"] / P)
            last = l["hw"] - (per - 1) * P
            print(f"    {l['name']}: {l['hw']} saidas/canal = {per} grupos/canal, ultimo grupo com {last} saidas; "
                  f"{l['c']} × {per} × {l['k']} = {n(l['ca'])}")
        else:
            per = math.ceil(l["n_out"] / P)
            last = l["n_out"] - (per - 1) * P
            print(f"    {l['name']}: {l['n_out']} saidas = {per} grupo(s), ultimo grupo com {last} saidas; "
                  f"{per} × {l['k']} = {n(l['ca'])}")

    print("\n[3] Totais por mapeamento")
    summary("(a) sem atravessar canal, 1 peso/ciclo (BASE)", sums["a"], sums["ga"], tot_macs)
    summary("(b) atravessando canal, ate 2 pesos/ciclo (LIMITE INFERIOR)", sums["b"], sums["gb"], tot_macs)
    print(f"  ideal ceil(MACs/16) por camada: {n(sums['i'])} ciclos = {us(sums['i'])}")
    print(f"  pico teorico: {n(2 * P * F_HZ / 1e9, 2)} GOPS")
    print(f"  diferenca (a) - (b): {n(sums['a'] - sums['b'])} ciclos ({pct((sums['a'] - sums['b']) / sums['b'])} sobre (b))")
    print("  participacao de cada camada nos ciclos de (a):")
    for l in layers:
        print(f"    {l['name']}: {pct(l['ca'] / sums['a'])}")

    print("\n  (b) grupos que atravessam canal:")
    for l in layers:
        if l["kind"] == "conv":
            cross, worst = boundary_groups(l)
            print(f"    {l['name']}: {cross} de {l['gb']} grupos misturam canais; maximo de pesos distintos por ciclo: {worst}")

    print("\n[4] Pooling fundido (grupo = 4 janelas 2x2 completas)")
    for l in layers:
        if l["kind"] == "conv":
            w = l["hw"] // 4
            per = math.ceil(w / (P // 4))
            print(f"    {l['name']}: {w} janelas/canal = {per} grupos/canal; {l['c']} × {per} × {l['k']} = {n(l['cf'])} "
                  f"(mapeamento (a): {n(l['ca'])})")
    muda = "MUDAM" if sums["f"] != sums["a"] else "NAO MUDAM"
    print(f"  total fundido: {n(sums['f'])} ciclos; total (a): {n(sums['a'])} ciclos -> os ciclos {muda}")

    print("\n[5] Banda de memoria exigida por ciclo")
    print(f"  (a) conv: 1 peso + 16 ativacoes = {BITS + P * BITS} bits/ciclo")
    print(f"  (a) FC:   16 pesos + 1 ativacao = {P * BITS + BITS} bits/ciclo")
    print(f"  (b) conv, grupo de fronteira: 2 pesos + 16 ativacoes = {2 * BITS + P * BITS} bits/ciclo")
    print(f"  largura do banco que muda a cada MAC: {P} × {BITS} = {P * BITS} bits")

    print("\n[6] Memoria")
    w_b = sum(l["w_b"] for l in layers)
    b_b = sum(l["b_b"] for l in layers)
    fc_w = sum(l["w_b"] for l in layers if l["kind"] == "fc")
    print(f"  pesos INT8: {n(w_b)} B = {n(w_b / 1024, 2)} KiB")
    print(f"  vieses INT32: {n(b_b)} B = {n(b_b / 1024, 2)} KiB")
    print(f"  parametros: {n(w_b + b_b)} B = {n((w_b + b_b) / 1024, 2)} KiB")
    print(f"  pesos das camadas FC: {n(fc_w)} de {n(w_b)} B = {pct(fc_w / w_b)}")
    maps = {"entrada": 784, "conv1": 4704, "pool1": 1176, "conv2": 1600, "pool2": 400,
            "fc1": 120, "fc2": 84, "fc3 (INT32)": 40}
    assert maps["conv1"] == layers[0]["out_b"] and maps["conv2"] == layers[1]["out_b"]
    acts = sum(maps.values())
    fused = acts - maps["conv1"] - maps["conv2"]
    print("  mapas: " + ", ".join(f"{k} {n(v)}" for k, v in maps.items()))
    print(f"  todos os mapas: {n(acts)} B = {n(acts / 1024, 2)} KiB")
    print(f"  parametros + mapas: {n(w_b + b_b + acts)} B = {n((w_b + b_b + acts) / 1024, 2)} KiB")
    steps = [("conv1", 784, 4704), ("pool1", 4704, 1176), ("conv2", 1176, 1600), ("pool2", 1600, 400),
             ("fc1", 400, 120), ("fc2", 120, 84), ("fc3", 84, 40)]
    peak = max(steps, key=lambda s: s[1] + s[2])
    print("  pico sem fusao: " + ", ".join(f"{s[0]} {n(s[1] + s[2])}" for s in steps))
    print(f"    maximo: {peak[0]} {n(peak[1])} + {n(peak[2])} = {n(peak[1] + peak[2])} B = {n((peak[1] + peak[2]) / 1024, 2)} KiB")
    fsteps = [("conv1+pool1", 784, 1176), ("conv2+pool2", 1176, 400), ("fc1", 400, 120), ("fc2", 120, 84), ("fc3", 84, 40)]
    fpeak = max(fsteps, key=lambda s: s[1] + s[2])
    print(f"  mapas com fusao: {n(fused)} B = {n(fused / 1024, 2)} KiB")
    print(f"    pico com fusao: {fpeak[0]} {n(fpeak[1])} + {n(fpeak[2])} = {n(fpeak[1] + fpeak[2])} B = {n((fpeak[1] + fpeak[2]) / 1024, 2)} KiB")

    print("\n[7] Operacoes fora das MACs")
    rq = [l["n_out"] for l in layers if l["name"] != "fc3"]
    print(f"  requantizacoes: {' + '.join(n(v) for v in rq)} = {n(sum(rq))}")
    pc = [3 * math.prod(p[2]) for p in POOLS]
    print(f"  comparacoes de max-pooling: {n(pc[0])} (pool1) + {n(pc[1])} (pool2) = {n(sum(pc))}")

    print("\n[8] Parametros de quantizacao (mem/quant_params.json)")
    for name in ORDER:
        p = qp[name]
        if "M0" in p:
            m = p["M"]
            faixa = 2 ** -10 <= m < 2 ** -9
            print(f"  {name}: s_w={n(p['s_w'], 7)} s_out={n(p['s_out'], 7)} M={n(m, 7)} "
                  f"M0={n(p['M0'])} shift={p['shift']} M em [2^-10, 2^-9): {'sim' if faixa else 'nao'}")
        else:
            print(f"  {name}: s_w={n(p['s_w'], 7)} (logits INT32, sem requantizacao)")


NUM = re.compile(r"(?<![\w.,^])\d{1,3}(?: \d{3})+(?:,\d+)?(?![\w])|(?<![\w.,^])\d+(?:,\d+)?(?![\w])")
# constantes estruturais que aparecem no texto mas nao sao resultados
CONST = {"0", "1", "2", "3", "4", "5", "8", "16", "31", "32", "50", "127", "2,0", "100"}


def verify(doc: Path, out: str) -> int:
    have = set(NUM.findall(out))
    text = doc.read_text(encoding="utf-8")
    missing = []
    for lineno, line in enumerate(text.splitlines(), 1):
        for tok in NUM.findall(line):
            if tok not in have and tok not in CONST:
                missing.append((lineno, tok, line.strip()[:90]))
    print("\n" + "=" * 72)
    print(f"VERIFICACAO de {doc.as_posix()}")
    print("=" * 72)
    if not missing:
        print("  todos os numeros do documento aparecem na saida do script: OK")
        return 0
    for lineno, tok, ctx in missing:
        print(f"  linha {lineno}: '{tok}' nao encontrado  | {ctx}")
    print(f"  {len(missing)} numero(s) sem correspondencia")
    return 1


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    qp = json.loads((ROOT / "mem" / "quant_params.json").read_text(encoding="utf-8"))["camadas"]
    buf = io.StringIO()
    with redirect_stdout(buf):
        report(qp)
    out = buf.getvalue()
    print(out, end="")
    if len(sys.argv) == 3 and sys.argv[1] == "--verificar":
        return verify(ROOT / sys.argv[2], out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
