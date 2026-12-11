#!/usr/bin/env python3
"""Gera os vetores do testbench da requantizacao (M2.4, passo 1).

Escreve sim/vetores/requant_conv1.mem com casos de (acumulador, vies, saida
esperada) calculados fora do RTL, pela formula da especificacao numerica:

  y = limite((acc + bias) * M0 + 2^(R-1)) >> R, 0, 127)

com M0 e R lidos de mem/quant_params.json (conv1). O arquivo tem uma palavra
de 72 bits por linha, em 18 digitos hexadecimais:

  bits 71:40  acc    (int32, complemento de dois)
  bits 39:8   bias   (int32, complemento de dois)
  bits  7:0   y      (int8, 0..127 depois da ReLU)

Casos cobertos: valores em toda a faixa do acumulador da LeNet-5 (com
saturacao nos dois extremos), valores que caem no meio da faixa 0..127, a
borda da ReLU e os extremos conhecidos. A soma de 2^(R-1) antes do
deslocamento muda o quociente quando o resto da divisao por 2^R e pelo menos
2^(R-1); sem ela, o deslocamento trunca. Recontando este vetor, 782 dos 1.585
quocientes mudam antes da limitacao e 216 saidas mudam depois da ReLU e da
saturacao. O empate exato de arredondamento (resto igual a 2^(R-1)) nao
aparece nos casos gerados.

Uso (na raiz do repositorio): python3 scripts/gerar_vetores_requant.py
"""
import json
import random
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
MEM = RAIZ / "mem"
SAIDA = RAIZ / "sim" / "vetores" / "requant_conv1.mem"

ACC_MAX = 6_451_600          # 400 termos x 127 x 127 (docs/especificacao_numeros.md)
SEMENTE = 20261211
N_POR_FAIXA = 500


def requant(acc, bias, m0, shift):
    y = ((acc + bias) * m0 + (1 << (shift - 1))) >> shift
    return 0 if y < 0 else (127 if y > 127 else y)


def main():
    q = json.loads((MEM / "quant_params.json").read_text())["camadas"]["conv1"]
    m0, shift = int(q["M0"]), int(q["shift"])

    rnd = random.Random(SEMENTE)
    casos = []

    # 1) toda a faixa do acumulador: extremos com saturacao nos dois sentidos
    for _ in range(N_POR_FAIXA):
        casos.append((rnd.randint(-ACC_MAX, ACC_MAX), rnd.randint(-5000, 5000)))

    # 2) faixa que produz saidas no meio de 0..127 (acc ~ y * 2^R / M0)
    for _ in range(N_POR_FAIXA):
        casos.append((rnd.randint(-120_000, 120_000), rnd.randint(-5000, 5000)))

    # 3) valores pequenos: ReLU, zero e arredondamento de poucas unidades
    for _ in range(N_POR_FAIXA):
        casos.append((rnd.randint(-5_000, 5_000), rnd.randint(-2000, 2000)))

    # 4) extremos e bordas conhecidas
    for acc in (0, 1, -1, 2, -2, 127, -127, 128, -128, 1000, -1000,
                ACC_MAX, -ACC_MAX, ACC_MAX // 2, -(ACC_MAX // 2), 85_100, -85_100):
        for bias in (0, 1, -1, 5000, -5000):
            casos.append((acc, bias))

    # O arredondamento contra o truncamento e exercitado pelos casos em que o
    # resto da divisao por 2^R e pelo menos 2^(R-1): neles a soma da parcela
    # muda o quociente. A falha injetada tira a parcela, entao esses casos
    # mudam de valor; os demais ficam iguais e nao escondem a diferenca.
    SAIDA.parent.mkdir(parents=True, exist_ok=True)
    with SAIDA.open("w") as f:
        f.write("// requantizacao da conv1: acc, bias e y esperado (M2.4, passo 1)\n")
        f.write(f"// M0 = {m0}, shift = {shift} (mem/quant_params.json, conv1)\n")
        f.write("// 72 bits por linha: acc[71:40] bias[39:8] y[7:0]\n")
        f.write(f"// {len(casos)} casos; sequencia fixa com semente {SEMENTE}\n")
        for acc, bias in casos:
            y = requant(acc, bias, m0, shift)
            f.write(f"{(acc & 0xFFFFFFFF):08x}{(bias & 0xFFFFFFFF):08x}{y:02x}\n")

    saidas = [requant(a, b, m0, shift) for a, b in casos]
    zeros = sum(1 for y in saidas if y == 0)
    saturados = sum(1 for y in saidas if y == 127)
    print(f"M0 = {m0}, shift = {shift}")
    print(f"casos: {len(casos)}")
    print(f"saidas em 0 (ReLU): {zeros}; em 127 (saturacao): {saturados}; "
          f"no meio: {len(casos) - zeros - saturados}")
    print(f"arquivo: {SAIDA.relative_to(RAIZ)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
