# Confere a inferência INT8 desta pasta com a do TCC (mem/): deve dar 9.905 acertos e 0 logits divergentes.
import numpy as np, torch, treino as T
from compara import REF, Q, le
from quant import infere, preds
par = {c: dict(w=torch.from_numpy(REF[c][0].reshape(Q[c]["shape_w"])).double(), b=torch.from_numpy(REF[c][1]).double(), M0=Q[c].get("M0"), sh=Q[c].get("shift")) for c in Q}
print("acertos INT8 com os pesos de mem/:", int((preds(lambda x: infere(par, x), T.xte) == T.yte).sum()))
lg = infere(par, T.xte[:100]).numpy().ravel().astype(np.int64); print("logits divergentes:", int((lg != le("test_logits_int8.mem", 32)).sum()), "de", len(lg))
