#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
combina_tsw.py - Combina as 4 execucoes de T_SW medidas na DE10-Standard
TCC: Acelerador de Redes Neurais Quantizadas em FPGA
Meta do Plano: M5.2 (linha de base em software no ARM Cortex-A9)

Le os quatro logs sw/logs/sw_arm_execN.log (saida literal de medir_arm.sh na
placa) e confere, em cada um, comparando a linha inteira:
  - arquitetura do binario "arm";
  - "imagens com logits divergentes: 0 (logits divergentes: 0 de 1000)";
  - "predicoes divergentes: 0";
  - resultado "APROVADO";
  - "checksum das predicoes: 13454";
  - codigo de saida 0;
  - 30 repeticoes de 100 imagens.
Se alguma conferencia falhar, o script termina com codigo 1 e nao grava o
resumo.

Criterio do T_SW (fixado em 15/12/2026): o T_SW e
a media das 120 repeticoes das 4 execucoes (4 x 30), com o desvio-padrao
combinado das 120; nenhuma execucao e descartada. Como cada execucao tem o
mesmo n (30), a media das 120 e a media das 4 medias. O desvio-padrao
combinado usa a decomposicao exata a partir das medias m_i e dos desvios
amostrais (n-1) s_i de cada execucao:

    M = (1/N) * soma n_i * m_i
    s^2 = [soma (n_i - 1) * s_i^2 + soma n_i * (m_i - M)^2] / (N - 1)

Tambem calcula o minimo e o maximo globais, os ciclos do processador por
inferencia a 925 MHz (T * 925.000.000 Hz) e os ciclos por MAC (/ 416.520).

Uso:
    python3 scripts/combina_tsw.py
        Le sw/logs, confere e grava sw/logs/tsw_arm_resumo.log.
    python3 scripts/combina_tsw.py --verificar
        So confere e devolve o codigo de saida, sem gravar o resumo.
    python3 scripts/combina_tsw.py --dir PASTA --saida ARQUIVO
        Usa outra pasta de logs e outro arquivo de saida (para conferir com
        copias alteradas em pasta temporaria).

Saida: codigo 0 se as 4 execucoes passam nas conferencias, 1 se alguma falha.

Fonte da verdade. Script proprio, so biblioteca padrao do Python 3.
"""
import argparse
import math
import os
import re
import sys

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR_PADRAO = os.path.join(RAIZ, "sw", "logs")
SAIDA_PADRAO = os.path.join(RAIZ, "sw", "logs", "tsw_arm_resumo.log")

N_EXECUCOES = 4
REPS_POR_EXECUCAO = 30
FREQ_HZ = 925_000_000
MACS_POR_INFERENCIA = 416_520
CHECKSUM_ESPERADO = "13454"


def num_br(valor, casas=2):
    """Formata no padrao brasileiro: ponto de milhar e virgula decimal."""
    texto = f"{valor:,.{casas}f}"
    return texto.replace(",", "X").replace(".", ",").replace("X", ".")


def int_br(valor):
    """Inteiro no padrao brasileiro: ponto de milhar."""
    return f"{int(round(valor)):,}".replace(",", ".")


def ler_execucao(caminho):
    """Le um log e devolve (dados, erros). dados fica None se faltar algo."""
    with open(caminho, "r", encoding="utf-8") as f:
        texto = f.read()
    erros = []

    def contem_linha(padrao):
        return re.search(padrao, texto, re.MULTILINE) is not None

    if not contem_linha(r"^arquitetura do binario: arm \|"):
        erros.append('nao encontrei "arquitetura do binario: arm"')
    if not contem_linha(
            r"^  imagens com logits divergentes: 0 "
            r"\(logits divergentes: 0 de 1000\)$"):
        erros.append('nao encontrei "logits divergentes: 0 de 1000" completo')
    if not contem_linha(r"^  predicoes divergentes: 0$"):
        erros.append('nao encontrei "predicoes divergentes: 0"')
    if not contem_linha(r"^  resultado: APROVADO$"):
        erros.append('nao encontrei "resultado: APROVADO"')
    if not contem_linha(rf"^\s*checksum das predicoes: {CHECKSUM_ESPERADO}$"):
        erros.append(f'nao encontrei "checksum das predicoes: {CHECKSUM_ESPERADO}"')
    if not contem_linha(r"^# codigo de saida: 0$"):
        erros.append("codigo de saida diferente de 0 ou ausente")

    m = re.search(
        r"^latencia por inferencia \((\d+) repeticoes de 100 imagens, "
        r"CLOCK_MONOTONIC\):$", texto, re.MULTILINE)
    n = int(m.group(1)) if m else None
    if n != REPS_POR_EXECUCAO:
        erros.append(f"repeticoes encontradas: {n}; esperado {REPS_POR_EXECUCAO}")

    def campo(rotulo):
        m = re.search(rotulo, texto, re.MULTILINE)
        return float(m.group(1)) if m else None

    media = campo(r"^\s*media:\s+([0-9]+\.[0-9]+) us$")
    desvio = campo(r"^\s*desvio padrao:\s+([0-9]+\.[0-9]+) us(?:\s+\(.*\))?$")
    minimo = campo(r"^\s*minimo:\s+([0-9]+\.[0-9]+) us$")
    maximo = campo(r"^\s*maximo:\s+([0-9]+\.[0-9]+) us$")
    for nome, valor in (("media", media), ("desvio padrao", desvio),
                        ("minimo", minimo), ("maximo", maximo)):
        if valor is None:
            erros.append(f"campo {nome} ausente")

    if erros:
        return None, erros
    return {"n": n, "media": media, "desvio": desvio,
            "minimo": minimo, "maximo": maximo}, []


def combina(dados):
    """Media e desvio-padrao combinados de N repeticoes a partir de cada grupo."""
    n_total = sum(d["n"] for d in dados)
    media = sum(d["n"] * d["media"] for d in dados) / n_total
    dentro = sum((d["n"] - 1) * d["desvio"] ** 2 for d in dados)
    entre = sum(d["n"] * (d["media"] - media) ** 2 for d in dados)
    variancia = (dentro + entre) / (n_total - 1)
    return media, math.sqrt(variancia), n_total


def main(argv=None):
    ap = argparse.ArgumentParser(description="Combina as 4 execucoes de T_SW.")
    ap.add_argument("--dir", default=DIR_PADRAO, help="pasta com sw_arm_execN.log")
    ap.add_argument("--saida", default=SAIDA_PADRAO, help="arquivo do resumo")
    ap.add_argument("--verificar", action="store_true",
                    help="so confere os logs, sem gravar o resumo")
    args = ap.parse_args(argv)

    dados = []
    falhas = 0
    for i in range(1, N_EXECUCOES + 1):
        caminho = os.path.join(args.dir, f"sw_arm_exec{i}.log")
        if not os.path.isfile(caminho):
            print(f"exec{i}: arquivo nao encontrado: {caminho}", file=sys.stderr)
            falhas += 1
            continue
        d, erros = ler_execucao(caminho)
        if erros:
            falhas += 1
            print(f"exec{i}: REPROVADO ({caminho})", file=sys.stderr)
            for e in erros:
                print(f"  - {e}", file=sys.stderr)
        else:
            dados.append((i, d))
            print(f"exec{i}: OK ({os.path.basename(caminho)})")

    if falhas:
        print(f"Total: {len(dados)} de {N_EXECUCOES} execucoes aprovadas.",
              file=sys.stderr)
        return 1

    lista = [d for _, d in dados]
    media, desvio, n_total = combina(lista)
    minimo = min(d["minimo"] for d in lista)
    maximo = max(d["maximo"] for d in lista)
    ciclos = media * 1e-6 * FREQ_HZ
    ciclos_mac = ciclos / MACS_POR_INFERENCIA

    linhas = []
    linhas.append("# Combinacao das 4 execucoes de T_SW no ARM Cortex-A9 (DE10-Standard)")
    linhas.append("# Comando: python3 scripts/combina_tsw.py")
    linhas.append("# Criterio: media das 120 repeticoes (4 execucoes x 30), com desvio-padrao")
    linhas.append("# combinado; nenhuma execucao descartada (criterio fixado em 15/12/2026).")
    linhas.append(f"# Frequencia do Cortex-A9: {FREQ_HZ} Hz; MACs por inferencia: {MACS_POR_INFERENCIA}.")
    linhas.append("")
    linhas.append("Conferencias por execucao:")
    for i, d in dados:
        linhas.append(
            f"  exec{i}: 0 de 1000 logits divergentes, APROVADO, checksum {CHECKSUM_ESPERADO}, "
            f"codigo 0; n = {d['n']}; media {num_br(d['media'])} us; "
            f"desvio {num_br(d['desvio'])} us (n-1); minimo {num_br(d['minimo'])} us; "
            f"maximo {num_br(d['maximo'])} us")
    linhas.append(f"Execucoes aprovadas: {len(dados)} de {N_EXECUCOES}")
    linhas.append("")
    linhas.append(f"Resultado combinado (N = {n_total}):")
    linhas.append(f"  media T_SW: {num_br(media)} us")
    linhas.append(f"  desvio padrao combinado: {num_br(desvio)} us (amostral, N-1)")
    linhas.append(f"  minimo global: {num_br(minimo)} us")
    linhas.append(f"  maximo global: {num_br(maximo)} us")
    linhas.append(
        f"  ciclos do processador por inferencia (media, 925 MHz): {int_br(ciclos)} ciclos "
        f"({num_br(ciclos / 1e6)} milhoes)")
    linhas.append(
        f"  ciclos por MAC (media): {num_br(ciclos_mac)} "
        f"({int_br(ciclos)} / {int_br(MACS_POR_INFERENCIA)})")
    linhas.append("")
    linhas.append("# codigo de saida: 0")
    conteudo = "\n".join(linhas) + "\n"

    if not args.verificar:
        with open(args.saida, "w", encoding="utf-8") as f:
            f.write(conteudo)
        print(f"Resumo gravado em {os.path.relpath(args.saida, RAIZ)}")
    else:
        print("Conferencia OK; resumo nao gravado (--verificar).")
    print(conteudo, end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
