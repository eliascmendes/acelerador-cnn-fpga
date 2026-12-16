# Lê (somente leitura) os pesos INT8 de ~/dev/TCC/mem e compara com um modelo FP32.
import json, os, numpy as np, torch
M = os.path.expanduser("~/dev/TCC/mem/")
Q = json.load(open(M + "quant_params.json"))["camadas"]
def le(n, bits):
    v = np.array([int(l, 16) for l in open(M + n) if l.strip() and not l.startswith("//")], np.int64)
    return np.where(v >= 2**(bits-1), v - 2**bits, v)
REF = {c: (le(f"{c}_w.mem", 8), le(f"{c}_b.mem", 32)) for c in Q}
def corr(m):
    return {c: float(np.corrcoef(REF[c][0], getattr(m, c).weight.detach().numpy().ravel())[0, 1]) for c in Q}
def quantiza(m):
    r = {}
    for c in Q:
        w = getattr(m, c).weight.detach().double().numpy().ravel(); s = np.abs(w).max() / 127
        q = np.clip(np.round(w / s), -127, 127).astype(np.int64)
        r[c] = (s, q, int((q != REF[c][0]).sum()), int(np.abs(q - REF[c][0]).max()))
    return r
