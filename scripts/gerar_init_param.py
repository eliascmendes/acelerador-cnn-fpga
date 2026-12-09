#!/usr/bin/env python3
"""Gera os arquivos de inicializacao de rtl/param_mem.sv a partir de mem/.

A ROM de parametros do acelerador (meta M2.3, passo 1) tem tres bancos:

  rtl/init/param_conv_w.mem   2550 palavras de 8 bits   (pesos de conv1 e conv2)
  rtl/init/param_dense_w.mem  4004 palavras de 128 bits (pesos de fc1, fc2 e fc3,
                                                         16 neuronios por palavra)
  rtl/init/param_bias.mem      236 palavras de 32 bits  (vieses das cinco camadas)

Regras de montagem (as mesmas que rtl/param_mem.sv documenta):

  conv1  pesos na ordem do arquivo mem/conv1_w.mem, [out][in][kh][kw], 150 valores;
  conv2  pesos na ordem do arquivo mem/conv2_w.mem, [out][in][kh][kw], 2400 valores;
  dense  fc1, depois fc2, depois fc3. Em cada camada, palavra = (grupo, k):
         grupo = neuronios de saida 16*grupo .. 16*grupo+15, k = indice da entrada.
         O byte i da palavra (bits 8*i+7:8*i) e o peso do neuronio 16*grupo+i
         na entrada k. Neuronios alem da saida da camada ficam em 0 (preenchimento).
  vies  conv1, conv2, fc1, fc2, fc3, na ordem dos arquivos mem/<camada>_b.mem.

O script NAO altera mem/. Ele confere as contagens, monta os tres arquivos e
le de volta a memoria montada para comparar com mem/ (autoconferencia).

Uso, na raiz do repositorio:
  python3 scripts/gerar_init_param.py
"""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MEM = ROOT / "mem"
SAIDA = ROOT / "rtl" / "init"

N_MAC = 16

# nome, entrada, saida, vieses
CAMADAS_CONV = [("conv1", 150, 6), ("conv2", 2400, 16)]
CAMADAS_DENSE = [("fc1", 400, 120, 120), ("fc2", 120, 84, 84), ("fc3", 84, 10, 10)]

TOTAL_PESOS = 150 + 2400 + 48000 + 10080 + 840
TOTAL_VIESES = 6 + 16 + 120 + 84 + 10


def ler_mem(caminho: Path) -> list[str]:
    """Devolve as linhas de dados do arquivo .mem, sem comentarios nem vazias."""
    linhas = []
    for linha in caminho.read_text().splitlines():
        linha = linha.strip()
        if not linha or linha.startswith("//"):
            continue
        linhas.append(linha)
    return linhas


def ler_bytes(caminho: Path, esperado: int) -> list[int]:
    valores = [int(v, 16) & 0xFF for v in ler_mem(caminho)]
    if len(valores) != esperado:
        raise SystemExit(f"{caminho}: {len(valores)} valores, esperado {esperado}")
    return valores


def ler_int32(caminho: Path, esperado: int) -> list[int]:
    valores = [int(v, 16) for v in ler_mem(caminho)]
    if len(valores) != esperado:
        raise SystemExit(f"{caminho}: {len(valores)} valores, esperado {esperado}")
    for i, v in enumerate(valores):
        if v >= 1 << 32:
            raise SystemExit(f"{caminho}: valor {i} nao cabe em 32 bits")
    return valores


def main() -> None:
    SAIDA.mkdir(parents=True, exist_ok=True)

    # ---------------- pesos de convolucao ----------------
    conv_w: list[int] = []
    for nome, n, _ in CAMADAS_CONV:
        conv_w += ler_bytes(MEM / f"{nome}_w.mem", n)

    # ---------------- pesos densos (palavras de 128 bits) ----------------
    dense_w: list[int] = []
    denso: dict[str, tuple[list[int], int, int]] = {}
    for nome, n_in, n_out, _ in CAMADAS_DENSE:
        pesos = ler_bytes(MEM / f"{nome}_w.mem", n_in * n_out)
        denso[nome] = (pesos, n_in, n_out)
        grupos = -(-n_out // N_MAC)
        for grupo in range(grupos):
            for k in range(n_in):
                palavra = 0
                for i in range(N_MAC):
                    neuronio = grupo * N_MAC + i
                    if neuronio < n_out:
                        valor = pesos[neuronio * n_in + k]
                        palavra |= valor << (8 * i)
                dense_w.append(palavra)

    # ---------------- vieses ----------------
    vies: list[int] = []
    for nome, _, n in CAMADAS_CONV:
        vies += ler_int32(MEM / f"{nome}_b.mem", n)
    for nome, _, _, n in CAMADAS_DENSE:
        vies += ler_int32(MEM / f"{nome}_b.mem", n)

    # ---------------- gravacao ----------------
    (SAIDA / "param_conv_w.mem").write_text(
        "".join(f"{v:02x}\n" for v in conv_w)
    )
    (SAIDA / "param_dense_w.mem").write_text(
        "".join(f"{v:032x}\n" for v in dense_w)
    )
    (SAIDA / "param_bias.mem").write_text(
        "".join(f"{v:08x}\n" for v in vies)
    )

    # ---------------- autoconferencia (le de volta o que gravou) ----------------
    conv_lido = [int(v, 16) for v in ler_mem(SAIDA / "param_conv_w.mem")]
    dense_lido = [int(v, 16) for v in ler_mem(SAIDA / "param_dense_w.mem")]
    vies_lido = [int(v, 16) for v in ler_mem(SAIDA / "param_bias.mem")]

    if conv_lido != conv_w:
        raise SystemExit("conferencia falhou: banco de convolucao")
    if vies_lido != vies:
        raise SystemExit("conferencia falhou: banco de vieses")

    # reconstroi os pesos densos a partir das palavras e compara com mem/
    if len(dense_lido) != len(dense_w):
        raise SystemExit("conferencia falhou: numero de palavras densas")
    base = 0
    preenchimentos = 0
    for nome, n_in, n_out, _ in CAMADAS_DENSE:
        pesos, _, _ = denso[nome]
        grupos = -(-n_out // N_MAC)
        for grupo in range(grupos):
            for k in range(n_in):
                palavra = dense_lido[base]
                base += 1
                for i in range(N_MAC):
                    neuronio = grupo * N_MAC + i
                    byte = (palavra >> (8 * i)) & 0xFF
                    if neuronio < n_out:
                        if byte != pesos[neuronio * n_in + k]:
                            raise SystemExit(
                                f"conferencia falhou: {nome} neuronio {neuronio} entrada {k}"
                            )
                    else:
                        preenchimentos += 1
                        if byte != 0:
                            raise SystemExit(
                                f"conferencia falhou: preenchimento {nome} grupo {grupo} byte {i}"
                            )

    if len(conv_w) != 150 + 2400:
        raise SystemExit("conferencia falhou: total de pesos de convolucao")
    if len(vies) != TOTAL_VIESES:
        raise SystemExit("conferencia falhou: total de vieses")

    bits_conv = len(conv_w) * 8
    bits_dense = len(dense_w) * 128
    bits_vies = len(vies) * 32
    print("Arquivos gerados em rtl/init/")
    print(f"  param_conv_w.mem   {len(conv_w):5d} palavras x  8 bits = {bits_conv:7d} bits")
    print(f"  param_dense_w.mem  {len(dense_w):5d} palavras x 128 bits = {bits_dense:7d} bits")
    print(f"  param_bias.mem     {len(vies):5d} palavras x 32 bits = {bits_vies:7d} bits")
    pesos_densos = sum(n_in * n_out for _, n_in, n_out, _ in CAMADAS_DENSE)
    print(f"  total de pesos: {len(conv_w) + pesos_densos} valores da rede")
    print(f"  preenchimento (zeros): {preenchimentos} bytes em palavras densas")
    print(f"  total de bits: {bits_conv + bits_dense + bits_vies}")
    print("Conferencia contra mem/: OK (pesos, vieses e preenchimento)")


if __name__ == "__main__":
    main()
