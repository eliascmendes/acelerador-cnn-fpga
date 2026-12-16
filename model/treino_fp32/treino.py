# Reconstrução do treino da LeNet-5 (FP32) com a configuração registrada em results.json.
# Não lê nem grava nada em ~/dev/TCC/mem (a comparação fica em compara.py).
import gzip, json, sys, time, argparse
import numpy as np, torch, torch.nn as nn, torch.nn.functional as F
from torch.utils.data import DataLoader, TensorDataset

def idx(nome, desloc):
    return np.frombuffer(gzip.open(f"data/{nome}").read(), np.uint8, offset=desloc)
xtr = torch.from_numpy(idx("train-images-idx3-ubyte.gz", 16).reshape(-1, 1, 28, 28).astype(np.float32) / 255)
ytr = torch.from_numpy(idx("train-labels-idx1-ubyte.gz", 8).astype(np.int64))
xte = torch.from_numpy(idx("t10k-images-idx3-ubyte.gz", 16).reshape(-1, 1, 28, 28).astype(np.float32) / 255)
yte = torch.from_numpy(idx("t10k-labels-idx1-ubyte.gz", 8).astype(np.int64))

class LeNet5(nn.Module):
    def __init__(s):
        super().__init__()
        s.conv1 = nn.Conv2d(1, 6, 5, padding=2); s.conv2 = nn.Conv2d(6, 16, 5)
        s.fc1 = nn.Linear(400, 120); s.fc2 = nn.Linear(120, 84); s.fc3 = nn.Linear(84, 10)
    def forward(s, x):
        x = F.max_pool2d(F.relu(s.conv1(x)), 2); x = F.max_pool2d(F.relu(s.conv2(x)), 2)
        x = x.flatten(1); x = F.relu(s.fc1(x)); x = F.relu(s.fc2(x)); return s.fc3(x)

def lotes(ordem, g, lote):
    n = len(xtr)
    if ordem.startswith("dl"):
        dl = DataLoader(TensorDataset(xtr, ytr), batch_size=lote, shuffle=True, generator=g)
        yield from dl
    else:
        p = torch.randperm(n, generator=g) if ordem.startswith("perm") else torch.from_numpy(np.random.permutation(n))
        for i in range(0, n, lote):
            j = p[i:i+lote]; yield xtr[j], ytr[j]

def avalia(m, modo, lote=1000):
    m.eval(); c = 0
    with torch.no_grad():
        it = DataLoader(TensorDataset(xte, yte), batch_size=lote) if modo == "dl" else [(xte[i:i+lote], yte[i:i+lote]) for i in range(0, 10000, lote)]
        for x, y in it: c += (m(x).argmax(1) == y).sum().item()
    m.train(); return c / 100

def treina(semente=0, epocas=5, ordem="dl", gerador=False, aval="dl", opt="adam", lote=64, lr=1e-3, verb=True):
    torch.manual_seed(semente); np.random.seed(semente)
    m = LeNet5(); g = torch.Generator().manual_seed(semente) if gerador else None
    o = {"adam": lambda: torch.optim.Adam(m.parameters(), lr=lr), "adamw": lambda: torch.optim.AdamW(m.parameters(), lr=lr)}[opt]()
    h = []
    for e in range(1, epocas + 1):
        t = time.time(); som = 0.0; n = 0; med = 0.0; nb = 0
        for x, y in lotes(ordem, g, lote):
            o.zero_grad(); l = F.cross_entropy(m(x), y); l.backward(); o.step()
            v = l.item(); som += v * len(y); n += len(y); med += v; nb += 1
        a = avalia(m, aval); h.append(dict(epoch=e, loss=som / n, loss_media_lotes=med / nb, test_acc=a))
        if verb: print(f"  ep{e} loss {som/n:.17f} | media lotes {med/nb:.17f} | acc {a} | {time.time()-t:.1f}s", flush=True)
    return m, h

if __name__ == "__main__":
    print("alvo ep1 0.28479399446149667 97.47")
    for ordem, ger, opt in [("dl", False, "adam"), ("dl", True, "adam"), ("perm", False, "adam"), ("perm", True, "adam"), ("np", False, "adam"), ("dl", False, "adamw")]:
        print(ordem, "gerador" if ger else "global", opt, flush=True); treina(epocas=1, ordem=ordem, gerador=ger, opt=opt)
