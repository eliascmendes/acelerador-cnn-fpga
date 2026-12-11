"""
Cronograma da conv1 e da conv2 para as duas ordens de saida da M2.4.

Objetivo: montar, grupo a grupo e ciclo a ciclo, o cronograma das convolucoes
com o pooling 2x2 fundido nas duas ordens de saida descritas em
docs/buffers_ativacao.md ("Decisao pendente"):

  Hipotese 1, grupo linear: 16 saidas consecutivas na enumeracao linear do mapa
  antes do pooling, dentro do mesmo canal.
  Hipotese 2, grupos alinhados a linha: ceil(largura/16) grupos por linha, com
  as pistas excedentes desabilitadas.

Meta do Plano: M2.4 (caminho de dados completo e equivalencia em simulacao).
Este script so faz a conta analitica; nao executa RTL.

Premissas (as mesmas do modelo de ciclos, Secao 6.3):
  - 16 MACs em paralelo, output-stationary: cada MAC acumula uma saida inteira,
    e um grupo de 16 saidas e calculado de uma vez; grupos nao atravessam canal.
  - Relogio de 50 MHz (periodo de 20 ns).
  - A porta do act_buf entrega 1 leitura de 16 posicoes consecutivas de uma
    linha por ciclo, sem esperas de memoria: toda leitura ocupa um ciclo.
  - Consequencia da premissa anterior: um termo do kernel que precise de
    entradas de mais de uma linha do mapa de entrada custa 1 ciclo por linha,
    porque a porta serve uma linha por ciclo. Em cada um desses ciclos, so as
    pistas cujas saidas estao naquela linha fazem trabalho util; as demais
    ficam ociosas. E esse cronograma, ciclo a ciclo, que o script monta.
  - A linha de cada ciclo e a linha de ENTRADA servida pela porta rd16, no
    endereco plano do buffer de ativacao: canal de entrada x altura do mapa
    (com preenchimento) + linha do mapa + deslocamento vertical do termo. Na
    conv1, o mapa tem 32 linhas com 2 de preenchimento acima; na conv2, o
    pool1 tem 6 canais de 14 linhas. A faixa de pistas uteis de cada ciclo e
    o intervalo de MACs que acumulam naquele ciclo.
  - A latencia de 1 ciclo por grupo nao entra, como na Secao 6.3, que a trata
    separadamente (28.575 ciclos com ela).
  - As camadas fc1, fc2 e fc3 nao dependem da ordem das saidas das convolucoes
    e entram com os valores da Secao 6.3, sem mudanca.

Uso:
  python3 scripts/cronograma_saidas.py
  python3 scripts/cronograma_saidas.py --ciclos 12   # primeiros 12 ciclos de cada camada e ordem
  python3 scripts/cronograma_saidas.py --exportar-h2 sim/vetores/ctrl_conv_h2.mem
  make cronograma      # grava docs/logs/cronograma_saidas.log
  make vetores-ctrl    # grava sim/vetores/ctrl_conv_h2.mem

A opcao --exportar-h2 grava, ciclo a ciclo, o rastro da hipotese 2 (grupos
alinhados a linha) da conv1 e da conv2 no formato que tb/tb_ctrl_conv.sv le com
$readmemh. Cada linha e uma palavra de 48 bits em 12 digitos hexadecimais:

  bits 47:45  camada            0 = conv1, 1 = conv2 (codigo de 'layer' em param_mem)
  bits 44:33  addr_w            endereco do peso RELATIVO a camada em param_mem:
                                canal_de_saida * K + termo, com K = 25 na conv1 e
                                150 na conv2; o absoluto no banco de convolucao e
                                addr_w (conv1) ou 150 + addr_w (conv2)
  bits 32:30  rd16_map          mapa lido em act_buf (0 = IMG, 1 = POOL1)
  bits 29:23  rd16_row          linha global servida pela porta de 16 (canal*altura
                                + linha do mapa + deslocamento vertical do termo)
  bits 22:16  rd16_col          coluna inicial da faixa de 16 posicoes
  bits 15:0   mascara           pistas ativas (bit i = MAC i acumula neste ciclo)

A exportacao nao escreve nada na saida padrao e encerra o script: o log de
`make cronograma` continua identico.

Codigo de saida: 0 se a conferencia com os 28.154 ciclos da Secao 6.3 der OK e
as contagens de grupos que cruzam linha baterem com docs/buffers_ativacao.md;
1 caso contrario.
"""

from __future__ import annotations

import argparse
import math
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

P = 16                     # MACs em paralelo
F_HZ = 50_000_000          # relogio
PERIODO_NS = 20            # 1 / 50 MHz

BASE_TOTAL = 28_154
BASE_CONV = [7_350, 16_800]        # Secao 6.3
BASE_FC = [3_200, 720, 84]
DOC_CRUZAM = [126, 96]             # docs/buffers_ativacao.md


@dataclass(frozen=True)
class Conv:
    nome: str
    c: int                 # canais de saida
    h: int                 # altura de saida
    w: int                 # largura de saida
    k: int                 # termos do kernel por saida
    cin: int               # canais de entrada
    h_in: int              # linhas por canal do mapa de entrada (com preenchimento)
    k_canal: int           # termos do kernel por canal de entrada (5 x 5 = 25)

    def __post_init__(self) -> None:
        assert self.k == self.cin * self.k_canal, (self.nome, self.k, self.cin, self.k_canal)
        assert self.k_canal == 25, self.k_canal       # kernel 5 x 5

    @property
    def hw(self) -> int:
        return self.h * self.w


CONVS = [
    Conv("conv1", c=6, h=28, w=28, k=25, cin=1, h_in=32, k_canal=25),
    Conv("conv2", c=16, h=10, w=10, k=150, cin=6, h_in=14, k_canal=25),
]

# camadas densas: nome, saidas, K, grupos e ciclos da Secao 6.3, sem mudanca
FCS = [("fc1", 120, 400, 8, 3_200), ("fc2", 84, 120, 6, 720), ("fc3", 10, 84, 1, 84)]


def n(v: float, dec: int = 0) -> str:
    """Formato pt-BR (R5): ponto no milhar, virgula decimal: 28.154 ; 563,08"""
    s = f"{v:,.{dec}f}"
    return s.replace(",", "\x00").replace(".", ",").replace("\x00", ".")


def us(cycles: int) -> str:
    return f"{n(cycles / F_HZ * 1e6, 2)} µs"


def linha(char: str = "=") -> None:
    print(char * 74)


def faixa(a: int, b: int) -> str:
    return f"{a}" if a == b else f"{a}-{b}"


def imprime_ciclos(pares: list[tuple[int, Ciclo]], titulo: str) -> None:
    print(f"    {titulo}")
    print("      ciclo  grupo  termo  linha  pistas      uteis  ociosas")
    for k, q in pares:
        print(f"      {k:5d}  {q.grupo:5d}  {q.termo:5d}  {q.linha:5d}  "
              f"{faixa(q.pista_ini, q.pista_fim):>10}  {q.uteis:5d}  {P - q.uteis:7d}")


# ---------------------------------------------------------------------------
# Montagem dos grupos

Grupos = list[tuple[int, list[tuple[int, int]]]]


def grupos_linear(layer: Conv) -> Grupos:
    """Hipotese 1: blocos de P saidas consecutivas na enumeracao linear."""
    out: Grupos = []
    total = layer.hw
    for _ch in range(layer.c):
        for g in range(math.ceil(total / P)):
            pos = [(p // layer.w, p % layer.w)
                   for p in range(g * P, min(g * P + P, total))]
            out.append((_ch, pos))
    return out


def grupos_linha(layer: Conv) -> Grupos:
    """Hipotese 2: ceil(w/P) grupos por linha, alinhados a coluna 0."""
    out: Grupos = []
    por_linha = math.ceil(layer.w / P)
    for ch in range(layer.c):
        for r in range(layer.h):
            for g in range(por_linha):
                c0 = g * P
                out.append((ch, [(r, col) for col in range(c0, min(c0 + P, layer.w))]))
    return out


# ---------------------------------------------------------------------------
# Estatistica de um conjunto de grupos

@dataclass(frozen=True)
class Ciclo:
    """Um ciclo de leitura: grupo, termo, linha de entrada servida e faixa de pistas.

    A linha e o endereco plano do buffer de ativacao (canal de entrada x altura
    do mapa + linha do mapa + deslocamento vertical do termo). A faixa de pistas
    vai da primeira a ultima MAC do grupo que acumula naquele ciclo, na ordem do
    grupo; `uteis` e o tamanho da faixa e entra na conta da ociosidade.
    """
    grupo: int
    termo: int
    linha: int
    pista_ini: int
    pista_fim: int
    uteis: int


def agenda(layer: Conv, grupos: Grupos) -> list[Ciclo]:
    """Monta o cronograma ciclo a ciclo: 1 ciclo por linha de entrada, por termo."""
    ciclos: list[Ciclo] = []
    for gi, (_ch, pos) in enumerate(grupos):
        por_linha: dict[int, list[int]] = {}
        for lane, (r, _col) in enumerate(pos):
            por_linha.setdefault(r, []).append(lane)
        for termo in range(layer.k):
            canal = termo // layer.k_canal
            ky = (termo % layer.k_canal) // 5      # kernel 5 x 5, ordem [kh][kw]
            base = canal * layer.h_in
            for r in sorted(por_linha):
                lanes = por_linha[r]
                assert lanes == list(range(lanes[0], lanes[-1] + 1))
                ciclos.append(Ciclo(gi, termo, base + r + ky,
                                    lanes[0], lanes[-1], len(lanes)))
    return ciclos


@dataclass
class Custo:
    n_grupos: int = 0
    leituras: int = 0
    ociosas: int = 0
    ociosas_vazias: int = 0      # posicoes de grupo sem saida valida
    por_linhas: dict[int, int] = field(default_factory=dict)
    pico_pooling: int = 0
    fronteiras: int = 0

    @property
    def ciclos(self) -> int:
        return self.leituras      # 1 leitura por ciclo, sem espera

    @property
    def ociosas_extras(self) -> int:
        return self.ociosas - self.ociosas_vazias

    @property
    def cruzando(self) -> int:
        return sum(v for q, v in self.por_linhas.items() if q > 1)


def avalia(layer: Conv, grupos: Grupos, c: int) -> tuple[Custo, list[Ciclo]]:
    """Leituras, ciclos, pistas ociosas e parciais de pooling de uma camada."""
    st = Custo(n_grupos=len(grupos))
    pendentes: dict[tuple[int, int], set[int]] = {}
    for ch, pos in grupos:
        assert ch < c
        linhas = len({r for r, _col in pos})
        st.por_linhas[linhas] = st.por_linhas.get(linhas, 0) + 1
        st.leituras += linhas * layer.k
        st.ociosas_vazias += (P - len(pos)) * layer.k
        # pooling 2x2 fundido: cada saida entra na janela (r//2, c//2)
        for r, col in pos:
            pendentes.setdefault((r // 2, col // 2), set()).add(r)
        for jan in [j for j, rs in pendentes.items() if len(rs) == 2]:
            del pendentes[jan]
        if pendentes:
            st.fronteiras += 1
            st.pico_pooling = max(st.pico_pooling, len(pendentes))
    ciclos = agenda(layer, grupos)
    # cada ciclo serve 1 linha; as pistas uteis sao as saidas do grupo nessa linha;
    # as ociosas, as demais: posicoes vazias do grupo e ciclos de leitura extra.
    assert all(1 <= q.uteis <= P for q in ciclos)
    assert len(ciclos) == st.leituras
    st.ociosas = sum(P - q.uteis for q in ciclos)
    return st, ciclos


def contas(layer: Conv, st: Custo, alinhado: bool) -> tuple[str, str]:
    """Duas equacoes por canal: leituras por termo e ciclos da camada."""
    if alinhado:
        por_linha = math.ceil(layer.w / P)
        plural = "s" if por_linha > 1 else ""
        return (f"{layer.h} linhas x {por_linha} grupo{plural}/linha x {layer.k} termos = "
                f"{n(layer.h * por_linha * layer.k)} leituras/canal",
                f"{n(layer.h * por_linha)} grupos x {n(layer.k)} termos = "
                f"{n(layer.h * por_linha * layer.k)}")
    partes = []
    total = 0
    for q in sorted(st.por_linhas):
        g = st.por_linhas[q] // layer.c
        total += g * q
        partes.append(f"{n(g)} x {q}")
    return (f"(⌈{n(layer.hw)}/{P}⌉ = {n(st.n_grupos // layer.c)} grupos) "
            + " + ".join(partes) + f" = {n(total)} leituras por termo",
            f"{n(total)} leituras/termo x {n(layer.k)} termos = {n(total * layer.k)}")


# ---------------------------------------------------------------------------
# Rastro da hipotese 2 para o controlador (rtl/ctrl_conv.sv)

def rastro_h2(camada: Conv, codigo: int) -> list[tuple[int, int, int, int, int, int]]:
    """Ciclo a ciclo da hipotese 2: (camada, addr_w, mapa, linha, coluna, mascara).

    O endereco do peso e RELATIVO a camada e comeca no primeiro termo do filtro
    do canal de saida: addr_w = canal_de_saida * K + termo, com K = 25 na conv1 e
    150 na conv2. E a ordem [out][in][kh][kw] de mem/ e a organizacao do banco
    conv_w de param_mem (base 150 da conv2 somada dentro da ROM). Dentro do
    filtro a ordem e [in][kh][kw]. A linha e a da porta de 16 do act_buf (canal
    de entrada x altura do mapa mais a linha de saida e o deslocamento vertical
    ky). A coluna inicial e a borda esquerda do grupo mais o deslocamento
    horizontal kx, porque a pista i le a posicao coluna + i. A mascara cobre as
    pistas do grupo, alinhado a linha.
    """
    mapa = 0 if codigo == 0 else 1          # act_buf: 0 = IMG, 1 = POOL1
    registros = []
    for ch, pos in grupos_linha(camada):
        col0 = pos[0][1]
        linha_saida = pos[0][0]
        mascara = (1 << len(pos)) - 1
        for termo in range(camada.k):
            canal = termo // camada.k_canal
            ky = (termo % camada.k_canal) // 5
            kx = termo % 5
            registros.append((codigo, ch * camada.k + termo, mapa,
                              canal * camada.h_in + linha_saida + ky,
                              col0 + kx, mascara))
    return registros


def exporta_h2(caminho: Path) -> int:
    """Grava o rastro da hipotese 2 no formato documentado no topo do arquivo."""
    registros = rastro_h2(CONVS[0], 0) + rastro_h2(CONVS[1], 1)
    # 8.400 = 6 x 28 x 2 x 25 e 24.000 = 16 x 10 x 1 x 150
    esperado = sum(layer.c * layer.h * math.ceil(layer.w / P) * layer.k for layer in CONVS)
    if len(registros) != esperado:
        print(f"rastro com {len(registros)} ciclos, esperado {esperado}", file=sys.stderr)
        return 1
    for cod, addr, mapa, linha, col, masc in registros:
        if not (addr < 4096 and mapa < 8 and linha < 128 and col < 128):
            print(f"campo fora da largura: {cod} {addr} {mapa} {linha} {col}", file=sys.stderr)
            return 1
    caminho.parent.mkdir(parents=True, exist_ok=True)
    cabecalho = (
        "// Rastro do controlador das convolucoes, hipotese 2 (grupos alinhados a linha)\n"
        "// Gerado por scripts/cronograma_saidas.py --exportar-h2; NAO editar a mao.\n"
        "// Uma palavra de 48 bits por ciclo, 12 digitos hexadecimais, conv1 (8.400\n"
        "// ciclos) e depois conv2 (24.000 ciclos):\n"
        "//   bits 47:45 camada (0 conv1, 1 conv2)    bits 44:33 addr_w = canal*K + termo (relativo a camada)\n"
        "//   bits 32:30 rd16_map (0 IMG, 1 POOL1)    bits 29:23 rd16_row\n"
        "//   bits 22:16 rd16_col                     bits 15:0  mascara das pistas\n"
    )
    corpo = "".join(
        f"{(cod << 45) | (addr << 33) | (mapa << 30) | (linha << 23) | (col << 16) | masc:012x}\n"
        for cod, addr, mapa, linha, col, masc in registros
    )
    caminho.write_text(cabecalho + corpo)
    print(f"  rastro da hipotese 2: {len(registros)} ciclos em {caminho}", file=sys.stderr)
    return 0


# ---------------------------------------------------------------------------
# Impressao

def premissas() -> None:
    linha()
    print("Cronograma da conv1 e da conv2 nas duas ordens de saida (M2.4)")
    print(f"{P} MACs | {n(F_HZ / 1e6)} MHz | 1 leitura de 16 posicoes por ciclo | sem esperas")
    linha()
    print("Premissas:")
    print(f"  - {P} MACs output-stationary, 1 saida por MAC; grupos nao atravessam canal.")
    print(f"  - 50 MHz: 1 ciclo = {PERIODO_NS} ns.")
    print("  - Preenchimento de 2 pixels da conv1 feito no enderecamento do act_buf")
    print("    (linha de entrada da conv1 tem 32 posicoes; a da conv2, 14).")
    print("  - Toda leitura de 16 posicoes de uma linha ocupa 1 ciclo. Um termo do")
    print("    kernel que precise de entradas de mais de uma linha custa 1 ciclo por")
    print("    linha, porque a porta serve uma linha por ciclo.")
    print("  - Latencia de 1 ciclo por grupo fora da conta, como na Secao 6.3.")
    print("  - fc1, fc2 e fc3 entram com os valores da Secao 6.3, sem mudanca.")
    print()


def base() -> int:
    print("[1] Conferencia do modelo base da Secao 6.3 (1 leitura por termo)")
    conv = []
    for layer in CONVS:
        g = math.ceil(layer.hw / P)
        conv.append(layer.c * g * layer.k)
        print(f"  {layer.nome}: {layer.c} canais x {g} grupos x {layer.k} termos = "
              f"{n(conv[-1])}")
    for (nome, _n_out, k, g, ciclos) in FCS:
        print(f"  {nome}: {g} grupo{'s' if g > 1 else ''} x {n(k)} = {n(ciclos)}")
    total = sum(conv) + sum(f[4] for f in FCS)
    print("  total = " + " + ".join(n(v) for v in [*conv, *(f[4] for f in FCS)])
          + f" = {n(total)}")
    print(f"  tempo a 50 MHz = {us(total)}")
    ok = total == BASE_TOTAL
    print(f"  conferencia com {n(BASE_TOTAL)} ciclos da Secao 6.3: "
          f"{'OK' if ok else 'FALHOU'} ({n(total)} ciclos)")
    print()
    return 0 if ok else 1


def hipotese(secao: str, titulo: str, monta: Callable[[Conv], Grupos],
             alinhado: bool, rastro: str, rastro_ciclos: int = 0) -> tuple[dict, list[int]]:
    print(f"[{secao}] {titulo}")
    print(f"  {rastro}")
    tot_leituras = 0
    tot_ciclos = 0
    cruzados = []
    for i, layer in enumerate(CONVS):
        st, ciclos = avalia(layer, monta(layer), layer.c)
        tot_leituras += st.leituras
        tot_ciclos += st.ciclos
        cruzados.append(st.cruzando)
        dist = ", ".join(f"{q} linha{'s' if q > 1 else ''}: {n(v)}"
                         for q, v in sorted(st.por_linhas.items()))
        por_termo, ciclos_conta = contas(layer, st, alinhado)
        print(f"  {layer.nome}:")
        print(f"    grupos: {n(st.n_grupos)} ({layer.c} canais x "
              f"{n(st.n_grupos // layer.c)} grupos/canal); grupos que cruzam linha: "
              f"{n(st.cruzando)} de {n(st.n_grupos)}; por linhas tocadas: {dist}")
        print(f"    leituras: {por_termo}")
        print(f"    ciclos: {ciclos_conta} por canal; x {layer.c} canais = {n(st.ciclos)}")
        if st.cruzando and not alinhado:
            extra = st.leituras - BASE_CONV[i]
            pares = [(q, st.por_linhas[q] // layer.c) for q in sorted(st.por_linhas) if q > 1]
            desc = " + ".join(f"{n(g)} grupo{'s' if g > 1 else ''} de {q} linha{'s' if q > 1 else ''}"
                              for q, g in pares)
            mult = " + ".join(f"{n(g)} x {q - 1}" for q, g in pares)
            por_termo = sum(g * (q - 1) for q, g in pares)
            print(f"    leituras extras dos grupos que cruzam linha: {n(extra)} = "
                  f"({desc}: {mult} = {n(por_termo)} leituras extras por termo/canal) x "
                  f"{n(layer.k)} termos x {layer.c} canais")
        elif not alinhado:
            print("    leituras extras dos grupos que cruzam linha: 0")
        else:
            print(f"    leituras a mais que o modelo base: {n(st.leituras - BASE_CONV[i])}, "
                  f"todas de grupos de linha com pistas desabilitadas")
        print(f"    pistas ociosas (MAC sem saida util): {n(st.ociosas)} de "
              f"{n(st.ciclos * P)} MAC-ciclos "
              f"({n(100 * st.ociosas / (st.ciclos * P), 2)} %) = "
              f"{n(st.ociosas_vazias)} das posicoes vazias dos grupos + "
              f"{n(st.ociosas_extras)} dos ciclos de leitura extra")
        print(f"    pooling 2x2: pico de {n(st.pico_pooling)} parciais guardados entre "
              f"grupos ({n(st.pico_pooling)} registradores de 8 bits); "
              f"{n(st.fronteiras)} fronteiras de grupo com parcial pendente")
        if rastro_ciclos:
            imprime_ciclos(
                list(enumerate(ciclos))[:rastro_ciclos],
                f"cronograma, primeiros {n(min(rastro_ciclos, len(ciclos)))} de "
                f"{n(len(ciclos))} ciclos (grupo, termo, linha de entrada, "
                f"faixa de pistas, uteis, ociosas):")
        else:
            termos = sorted({0, min(10, layer.k - 1)}
                            | ({layer.k_canal} if layer.cin > 1 else set()))
            amostra = [(i, q) for i, q in enumerate(ciclos)
                       if q.grupo < 2 and q.termo in termos]
            imprime_ciclos(
                amostra,
                "amostra do cronograma (grupos 0 e 1; termos "
                + ", ".join(str(t) for t in termos)
                + "): grupo, termo, linha de entrada, faixa de pistas, uteis, ociosas:")
    fc = sum(f[4] for f in FCS)
    total = tot_ciclos + fc
    macs = 117_600 + 240_000 + 48_000 + 10_080 + 840
    print(f"  totais da hipotese: conv1 + conv2 = {n(tot_ciclos)}; "
          f"fc1 + fc2 + fc3 = {n(fc)}")
    print(f"  total cronometrado: {n(tot_ciclos)} + {n(fc)} = {n(total)} ciclos = "
          f"{us(total)}")
    print(f"  diferenca sobre o modelo base: {n(total - BASE_TOTAL)} ciclos "
          f"({n(100 * (total - BASE_TOTAL) / BASE_TOTAL, 2)} %)")
    print(f"  leituras nas convolucoes: {n(tot_leituras)}; uso medio das MACs: "
          f"{n(100 * macs / (total * P), 2)} %")
    print(f"  desempenho a 50 MHz: {n(2 * macs / (total / F_HZ) / 1e9, 2)} GOPS")
    print()
    return dict(leituras=tot_leituras, total=total), cruzados


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        description="Cronograma da conv1 e da conv2 nas duas ordens de saida (M2.4).")
    ap.add_argument("--ciclos", type=int, nargs="?", const=12, default=0,
                    metavar="N", help="imprime os primeiros N ciclos de cada camada e "
                    "ordem, com grupo, termo, linha de entrada e faixa de pistas "
                    "(padrao: 12); sem a opcao, imprime so uma amostra de dois grupos")
    ap.add_argument("--exportar-h2", metavar="ARQUIVO", default=None,
                    help="grava o rastro ciclo a ciclo da hipotese 2 (conv1 e conv2) "
                    "no arquivo indicado, no formato lido por tb/tb_ctrl_conv.sv; "
                    "nao altera a saida padrao")
    args = ap.parse_args(argv)

    if args.exportar_h2:
        return exporta_h2(Path(args.exportar_h2))

    premissas()
    codigo = base()

    h1, cruz1 = hipotese(
        "2", "Hipotese 1: grupo linear",
        grupos_linear, False,
        "16 saidas consecutivas na enumeracao linear do canal antes do pooling.",
        args.ciclos)
    h2, cruz2 = hipotese(
        "3", "Hipotese 2: grupos alinhados a linha",
        grupos_linha, True,
        "ceil(largura/16) grupos por linha, pistas excedentes desabilitadas; "
        "todo grupo cabe em uma linha.",
        args.ciclos)

    print("[4] Comparacao e recomendacao")
    print(f"  hipotese 1: {n(h1['total'])} ciclos = {us(h1['total'])}; "
          f"{n(h1['leituras'])} leituras nas convolucoes")
    print(f"  hipotese 2: {n(h2['total'])} ciclos = {us(h2['total'])}; "
          f"{n(h2['leituras'])} leituras nas convolucoes")
    dif = h1["total"] - h2["total"]
    print(f"  a hipotese 2 gasta {n(dif)} ciclos a menos ({us(dif)}), "
          f"{n(100 * dif / h1['total'], 2)} % do total da hipotese 1")
    print(f"  e {n(h1['leituras'] - h2['leituras'])} leituras a menos")
    print("  recomendacao: hipotese 2 (grupos alinhados a linha). Toda leitura serve")
    print("  exatamente uma linha, sem leitura extra; o custo das pistas ociosas e")
    print("  menor que o das leituras extras da hipotese 1.")
    print(f"  estimativa analitica desta ordem: {n(h2['total'])} ciclos = {us(h2['total'])};")
    print(f"  o modelo de {n(BASE_TOTAL)} ciclos da Secao 6.3 continua sendo o numero de")
    print("  referencia do texto, sem substituicao.")
    print()

    ok_cruz = cruz1 == DOC_CRUZAM and cruz2 == [0, 0]
    print(f"[5] Conferencia com docs/buffers_ativacao.md")
    print(f"  grupos que cruzam linha, hipotese 1: conv1 {n(cruz1[0])}, conv2 {n(cruz1[1])}; "
          f"documento: {n(DOC_CRUZAM[0])}, {n(DOC_CRUZAM[1])}")
    print(f"  grupos que cruzam linha, hipotese 2: conv1 {n(cruz2[0])}, conv2 {n(cruz2[1])} "
          f"(por construcao)")
    print(f"  conferencia das contagens do documento: {'OK' if ok_cruz else 'FALHOU'}")
    return codigo if ok_cruz else 1


if __name__ == "__main__":
    raise SystemExit(main())
