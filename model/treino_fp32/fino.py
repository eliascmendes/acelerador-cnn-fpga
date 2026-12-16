import sys, torch, time, numpy as np, torch.nn as nn, torch.nn.functional as F
import treino as T
from torch.utils.data import DataLoader, TensorDataset
ALVO = 0.28479399446149667
cfg = dict(a.split("=") for a in sys.argv[1:])
torch.set_num_threads(int(cfg.get("thr", 8)))
if cfg.get("mkldnn") == "0": torch.backends.mkldnn.enabled = False
class R(T.LeNet5):
    def forward(s, x):
        x = F.relu(F.max_pool2d(s.conv1(x), 2)); x = F.relu(F.max_pool2d(s.conv2(x), 2))
        x = x.flatten(1); return s.fc3(F.relu(s.fc2(F.relu(s.fc1(x)))))
torch.manual_seed(0); m = (R if cfg.get("pool") == "antes" else T.LeNet5)()
if cfg.get("cl") == "1": m = m.to(memory_format=torch.channels_last)
g = torch.Generator().manual_seed(0)
kw = {}
if cfg.get("adam") == "foreach": kw["foreach"] = True
if cfg.get("adam") == "fused": kw["fused"] = True
if cfg.get("adam") == "single": kw["foreach"] = False
o = torch.optim.Adam(m.parameters(), lr=1e-3, **kw)
x = T.xtr
if cfg.get("norm") == "mul": x = torch.from_numpy((T.xtr.numpy()*255).round().astype(np.float32)) * (1/255)
if cfg.get("norm") == "tdiv": x = torch.from_numpy((T.xtr.numpy()*255).round().astype(np.uint8)).float().div(255)
s = n = 0
for a, b in DataLoader(TensorDataset(x, T.ytr), batch_size=64, shuffle=True, generator=g):
    o.zero_grad(); l = F.cross_entropy(m(a), b); l.backward(); o.step(); s += l.item()*len(b); n += len(b)
print(f"{'*** IGUAL ***' if abs(s/n-ALVO)<1e-12 else '':14}{s/n:.17f} dif {s/n-ALVO:+.2e} acc {T.avalia(m,'t')}  {' '.join(sys.argv[1:])}", flush=True)
