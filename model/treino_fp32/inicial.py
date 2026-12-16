import torch, numpy as np, torch.nn as nn
from treino import LeNet5
from compara import corr, REF
f = lambda d: " ".join(f"{k}={v:+.3f}" for k, v in d.items())
for s in range(0, 6): torch.manual_seed(s); print("semente", s, f(corr(LeNet5())))
torch.manual_seed(42); print("semente 42", f(corr(LeNet5())))
torch.manual_seed(1234); print("semente 1234", f(corr(LeNet5())))
