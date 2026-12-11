#!/usr/bin/env python3
"""Confere o vetor do pool1 exportado pela referencia em C (M2.4, passo 1).

Recalcula o pool1 das 100 imagens de mem/test_images.mem direto de mem/
(pesos, vies e parametros de quantizacao), sem usar o codigo do C, e compara
com sim/vetores/pool1_ref.mem, valor a valor. Serve para mostrar que o vetor
lido pelo testbench do caminho de dados nao depende de um unico caminho de
codigo.

Aritmetica identica a da especificacao numerica:
  acc = vies + soma(w * imagem)
  y   = limite((acc * M0 + 2^(R-1)) >> R, 0, 127)   (>> de Python = piso)
  pool1[c][y][x] = maior dos quatro valores da janela 2x2

Uso (na raiz do repositorio): python3 scripts/conferir_pool1.py
Saida: codigo 0 se o vetor coincidir, 1 se houver divergencia.
"""
import json
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
MEM = RAIZ / "mem"
VETOR = RAIZ / "sim" / "vetores" / "pool1_ref.mem"

N_IMG, LADO, K, PAD, P1 = 100, 28, 5, 2, 14
CANAIS = 6


def ler_mem(nome, largura):
    """Le um .mem hexadecimal, em complemento de dois, ignorando comentarios.

    Devolve (valores, largura_do_arquivo) conferindo a contagem esperada pelo
    chamador depois.
    """
    valores = []
    for linha in (MEM / nome).read_text().splitlines():
        linha = linha.strip()
        if not linha or linha.startswith("//"):
            continue
        v = int(linha, 16)
        if v >= 1 << (largura - 1):
            v -= 1 << largura
        valores.append(v)
    return valores


def requant(acc, m0, shift):
    y = (acc * m0 + (1 << (shift - 1))) >> shift
    if y < 0:
        return 0
    if y > 127:
        return 127
    return y


def main():
    q = json.loads((MEM / "quant_params.json").read_text())["camadas"]["conv1"]
    m0, shift = int(q["M0"]), int(q["shift"])

    pesos = ler_mem("conv1_w.mem", 8)          # [out][in][kh][kw], 150 valores
    vies = ler_mem("conv1_b.mem", 32)          # 6 valores
    imagens = ler_mem("test_images.mem", 8)    # 100 x 784
    assert len(pesos) == CANAIS * K * K, len(pesos)
    assert len(vies) == CANAIS, len(vies)
    assert len(imagens) == N_IMG * LADO * LADO, len(imagens)

    esperado = []
    for linha in VETOR.read_text().splitlines():
        linha = linha.strip()
        if linha and not linha.startswith("//"):
            esperado.append(int(linha, 16))
    assert len(esperado) == N_IMG * CANAIS * P1 * P1, len(esperado)

    conferidos = 0
    divergentes = 0
    primeiros = []

    for n in range(N_IMG):
        img = imagens[n * LADO * LADO:(n + 1) * LADO * LADO]

        # imagem 28 x 28 dentro da visao 32 x 32, com 2 pixels de zeros na borda
        pad = [[0] * (LADO + 2 * PAD) for _ in range(LADO + 2 * PAD)]
        for y in range(LADO):
            base = y * LADO
            for x in range(LADO):
                pad[y + PAD][x + PAD] = img[base + x]

        for c in range(CANAIS):
            w = pesos[c * K * K:(c + 1) * K * K]
            vies_c = vies[c]
            saida = [[0] * LADO for _ in range(LADO)]

            for y in range(LADO):
                linha_pad = pad[y:y + K]
                for x in range(LADO):
                    acc = vies_c
                    for ky in range(K):
                        janela = linha_pad[ky]
                        base_w = ky * K
                        for kx in range(K):
                            acc += w[base_w + kx] * janela[x + kx]
                    saida[y][x] = requant(acc, m0, shift)

            for py in range(P1):
                for px in range(P1):
                    y0, x0 = 2 * py, 2 * px
                    m = saida[y0][x0]
                    for dy in (0, 1):
                        for dx in (0, 1):
                            v = saida[y0 + dy][x0 + dx]
                            if v > m:
                                m = v
                    obtido = m
                    ref = esperado[n * CANAIS * P1 * P1 + c * P1 * P1 + py * P1 + px]
                    conferidos += 1
                    if obtido != ref:
                        divergentes += 1
                        if len(primeiros) < 10:
                            primeiros.append(
                                f"  img {n} canal {c} linha {py} col {px}: "
                                f"esperado {ref}, obtido {obtido}")

    print(f"imagens: {N_IMG}; canais: {CANAIS}; pool1 por imagem: {CANAIS * P1 * P1}")
    print(f"valores conferidos: {conferidos}")
    print(f"divergencias: {divergentes}")
    for texto in primeiros:
        print(texto)
    print("resultado:", "APROVADO" if divergentes == 0 else "REPROVADO")
    return 0 if divergentes == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
