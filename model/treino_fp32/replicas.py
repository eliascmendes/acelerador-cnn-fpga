# Plano fixado antes de rodar (15/12/2026): sementes 0 a 9, configuração de results.json, 8 threads; todas relatadas.
# À parte: semente 0 com 1, 2, 4, 6, 12 e 16 threads, para ver só o efeito do arredondamento.
import json, torch
from treino import treina
from quant import quantiza, mede
from compara import corr, quantiza as qmem
R = []
def roda(s, t, grupo):
    torch.set_num_threads(t); m, h = treina(semente=s, ordem="dl", gerador=True, aval="t", verb=False)
    p = quantiza(m); af, ai, ig = mede(m, p); r = dict(grupo=grupo, semente=s, threads=t, acertos_fp32=af, acertos_int8=ai, delta_pp=(af - ai) / 100, iguais=ig, loss=[x["loss"] for x in h], acc=[x["test_acc"] for x in h])
    if s == 0: r["corr"] = corr(m); r["pesos_diferentes"] = {c: v[2] for c, v in qmem(m).items()}; r["amax"] = {c: p[c]["amax"] for c in p}
    torch.save(m.state_dict(), f"modelos/s{s}_t{t}.pt"); R.append(r); json.dump(R, open("replicas.json", "w"), indent=1)
    print(f"{grupo} semente {s} threads {t}: FP32 {af/100:.2f} INT8 {ai/100:.2f} delta {(af-ai)/100:+.2f} iguais {ig/100:.2f}%", {c: round(v, 4) for c, v in r.get("corr", {}).items()}, r.get("pesos_diferentes", ""), flush=True)
for s in range(10): roda(s, 8, "sementes")
for t in (1, 2, 4, 6, 12, 16): roda(0, t, "arredondamento")
