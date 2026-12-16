#!/usr/bin/env python3
# Conferencia independente da acuracia FP32 das dez repeticoes, sem PyTorch.
# Le os pesos dos arquivos .pt como zips (data/0 a data/9 em float32 cru, na
# ordem peso e vies de conv1, conv2, fc1, fc2, fc3, conferida pelos tamanhos
# e pelos nomes em data.pkl sem desserializar o pickle), roda a inferencia em
# FP32 com NumPy nas 10.000 imagens de data/t10k-*-ubyte.gz e compara com os
# acertos registrados em model/treino_fp32/replicas.json.
#
# Uso, na raiz do repositorio:  python3 scripts/conferir_fp32_sem_torch.py
# Codigo de saida 0 se todas as conferencias fecham, 1 caso contrario.
import gzip
import json
import os
import struct
import sys
import zipfile

import numpy as np

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PASTA = os.path.join(RAIZ, "model", "treino_fp32")
DADOS = os.path.join(RAIZ, "data")

# (nome, formato de sais shape) na ordem dos tensores do state_dict
CAMPOS = [
    ("conv1.weight", (6, 1, 5, 5)),
    ("conv1.bias", (6,)),
    ("conv2.weight", (16, 6, 5, 5)),
    ("conv2.bias", (16,)),
    ("fc1.weight", (120, 400)),
    ("fc1.bias", (120,)),
    ("fc2.weight", (84, 120)),
    ("fc2.bias", (84,)),
    ("fc3.weight", (10, 84)),
    ("fc3.bias", (10,)),
]

erros = []


def confere(cond, texto):
    print(("OK   " if cond else "ERRO ") + texto)
    if not cond:
        erros.append(texto)


def le_idx(nome, desloc):
    with gzip.open(os.path.join(DADOS, nome), "rb") as f:
        raw = f.read()
    return np.frombuffer(raw, np.uint8, offset=desloc)


def le_pt(caminho):
    """Le os dez tensores crus (float32) e o nome de cada um no data.pkl."""
    with zipfile.ZipFile(caminho) as z:
        nomes = z.namelist()
        pkl = [n for n in nomes if n.endswith("data.pkl")][0]
        bruto = z.read(pkl)
        # Confere a ordem dos nomes no data.pkl sem desserializar o pickle.
        pos = [bruto.find(c.encode()) for c, _ in CAMPOS]
        confere(all(p >= 0 for p in pos) and pos == sorted(pos),
                f"{os.path.basename(caminho)}: ordem dos nomes em data.pkl "
                "(conv1, conv2, fc1, fc2, fc3, peso e vies)")
        dados = {}
        for i, (campo, shape) in enumerate(CAMPOS):
            b = z.read(f"{caminho.split('/')[-1][:-3]}/data/{i}")
            esperado = int(np.prod(shape)) * 4
            if len(b) != esperado:
                raise SystemExit(f"{caminho}: data/{i} tem {len(b)} bytes, "
                                 f"esperado {esperado} para {campo} {shape}")
            dados[campo] = np.frombuffer(b, "<f4").reshape(shape).astype(np.float32)
    return dados


def conv2d(x, w, b, pad=0):
    # x: (n, cin, h, w), w: (cout, cin, k, k); saida (n, cout, ho, wo)
    if pad:
        x = np.pad(x, ((0, 0), (0, 0), (pad, pad), (pad, pad)))
    n, cin, h, ww = x.shape
    k = w.shape[2]
    ho, wo = h - k + 1, ww - k + 1
    jan = np.lib.stride_tricks.sliding_window_view(x, (k, k), axis=(2, 3))
    # jan: (n, cin, ho, wo, k, k) -> col: (n*ho*wo, cin*k*k)
    col = jan.transpose(0, 2, 3, 1, 4, 5).reshape(n * ho * wo, -1)
    # w: (cout, cin*k*k)
    y = col @ w.reshape(w.shape[0], -1).T + b
    return y.reshape(n, ho, wo, w.shape[0]).transpose(0, 3, 1, 2)


def maxpool2(x):
    n, c, h, w = x.shape
    return x.reshape(n, c, h // 2, 2, w // 2, 2).max(axis=(3, 5))


def prediz(d, x, lote=100):
    saidas = []
    for i in range(0, len(x), lote):
        z = x[i:i + lote]
        z = np.maximum(conv2d(z, d["conv1.weight"], d["conv1.bias"], pad=2), 0)
        z = maxpool2(z)
        z = np.maximum(conv2d(z, d["conv2.weight"], d["conv2.bias"]), 0)
        z = maxpool2(z).reshape(len(z), 400)
        z = np.maximum(z @ d["fc1.weight"].T + d["fc1.bias"], 0)
        z = np.maximum(z @ d["fc2.weight"].T + d["fc2.bias"], 0)
        z = z @ d["fc3.weight"].T + d["fc3.bias"]
        saidas.append(z.argmax(axis=1))
    return np.concatenate(saidas)


def main():
    reg = json.load(open(os.path.join(PASTA, "replicas.json")))
    sementes = {r["semente"]: r for r in reg if r["grupo"] == "sementes"}
    confere(sorted(sementes) == list(range(10)), "replicas.json: dez sementes, 0 a 9")

    xte = le_idx("t10k-images-idx3-ubyte.gz", 16).reshape(-1, 1, 28, 28)
    yte = le_idx("t10k-labels-idx1-ubyte.gz", 8).astype(np.int64)
    confere(len(xte) == 10000 and len(yte) == 10000,
            f"conjunto de teste: {len(xte)} imagens e {len(yte)} rotulos")
    xte = xte.astype(np.float32) / np.float32(255.0)

    print("\nSemente | registrados | recalculados | diferenca")
    print("--------|-------------|--------------|----------")
    for s in range(10):
        d = le_pt(os.path.join(PASTA, "modelos", f"s{s}_t8.pt"))
        p = prediz(d, xte)
        acertos = int((p == yte).sum())
        reg_ac = sementes[s]["acertos_fp32"]
        print(f"{s:7d} | {reg_ac:11d} | {acertos:12d} | {acertos - reg_ac:+9d}")
        confere(acertos == reg_ac,
                f"semente {s}: FP32 recalculada {acertos} = registrada {reg_ac}")

    print()
    if erros:
        print(f"RESULTADO: REPROVADO, {len(erros)} erro(es)")
        return 1
    print("RESULTADO: APROVADO, 0 erros, 10 de 10 sementes conferidas")
    return 0


if __name__ == "__main__":
    sys.exit(main())
