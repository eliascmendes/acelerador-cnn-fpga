# PTQ INT8 simétrica por tensor, como descrita em mem/quant_params.json, e inferência só com inteiros.
import math, numpy as np, torch, torch.nn.functional as F
import treino as T
CAM = ["conv1", "conv2", "fc1", "fc2", "fc3"]
def quantiza(m, ncal=1000, xcal=None):
    xcal = T.xtr[:ncal] if xcal is None else xcal
    with torch.no_grad():
        a1 = F.relu(m.conv1(xcal)); p = F.max_pool2d(a1, 2); a2 = F.relu(m.conv2(p)); p = F.max_pool2d(a2, 2).flatten(1)
        a3 = F.relu(m.fc1(p)); a4 = F.relu(m.fc2(a3)); a5 = m.fc3(a4)
    amax = [float(a.max()) for a in (a1, a2, a3, a4)] + [float(a5.abs().max())]
    par, s_in = {}, 1 / 127
    for c, am in zip(CAM, amax):
        L = getattr(m, c); w = L.weight.detach().double(); b = L.bias.detach().double()
        s_w = float(L.weight.detach().abs().max()) / 127; s_acc = s_in * s_w
        d = dict(w=torch.clamp(torch.round(w / s_w), -127, 127), b=torch.round(b / s_acc), s_w=s_w, amax=am)
        if c != "fc3":
            s_out = am / 127; M = s_acc / s_out; sh = 31
            while round(M * 2**sh) < 2**30: sh += 1
            d.update(M0=round(M * 2**sh), sh=sh); s_in = s_out
        par[c] = d
    return par
def infere(par, x):
    q = torch.round(x.double() * 127)
    def rq(a, d): return torch.clamp((a.to(torch.int64) * d["M0"] + (1 << (d["sh"] - 1))) >> d["sh"], 0, 127).double()
    d = par["conv1"]; q = F.max_pool2d(rq(F.conv2d(q, d["w"], d["b"], padding=2), d), 2)
    d = par["conv2"]; q = F.max_pool2d(rq(F.conv2d(q, d["w"], d["b"]), d), 2).flatten(1)
    for c in ("fc1", "fc2"): d = par[c]; q = rq(F.linear(q, d["w"], d["b"]), d)
    d = par["fc3"]; return F.linear(q, d["w"], d["b"])
def preds(f, x, lote=1000): return torch.cat([f(x[i:i+lote]).argmax(1) for i in range(0, len(x), lote)])
def mede(m, par):
    with torch.no_grad(): pf, pi = preds(m, T.xte), preds(lambda x: infere(par, x), T.xte)
    af, ai = int((pf == T.yte).sum()), int((pi == T.yte).sum()); return af, ai, int((pf == pi).sum())
