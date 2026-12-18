#!/usr/bin/env python3
"""Confere os pinos da DE10-Standard do projeto do acelerador (M2.5, passo 1,
parte 2) contra o manual da placa e contra `rtl/top_de10.sv`.

Duas extracoes independentes do manual sao feitas com `pdftotext`:

  1. o documento inteiro com `pdftotext -layout`, dividido por pagina pelo
     caractere de quebra de pagina (\\f);
  2. pagina a pagina, com `pdftotext -f P -l P -layout`, para todas as paginas
     do manual.

De cada extracoes saem as linhas das tabelas 3-5 a 3-9 (sinal, pino, padrao
de I/O, tabela e pagina impressa no rodape). O script exige que as duas
extracoes sejam iguais (0 diferencas) e confere tambem:

  - `docs/pinos_de10.md`: uma linha por pino, com pino, tabela e pagina iguais
    as do manual;
  - `quartus/acelerador/acelerador.qsf`: numero de `set_location_assignment`
    igual ao numero de linhas da tabela e ao numero de bits das portas do topo,
    cada pino com `IO_STANDARD` coerente com o manual;
  - `rtl/top_de10.sv`: portas e larguras, somando os bits de porta.

Padrao de I/O das chaves: o manual (tabela 3-6) traz "Depend on JP3" e a
tabela 3-13 (secao 3.6.4) da 2.5 V como posicao de fabrica do JP3 (pinos 5 e 6
em curto); o .qsf usa "2.5 V" para SW.

Uso, na raiz do repositorio:
  python3 scripts/conferir_pinos_de10.py ~/Downloads/DE10-Standard_User_manual.pdf
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[1]
TABELAS = {"3-5", "3-6", "3-7", "3-8", "3-9"}
LINHA_PIN = re.compile(
    r"^\s*(\S+)\s+(PIN_[A-Z0-9]+)\s+(.*?)\s+(3\.3V|Depend on JP3)\s*$"
)
CABECALHO_TABELA = re.compile(r"^\s*Table\s+(3-\d+)\s+Pin Assignment")
RODAPE = re.compile(r"DE10-Standard\s+(\d+)\s+www\.terasic\.com")


def extrair_paginas(texto: str):
    """Devolve [(pagina_impressa, texto_da_pagina), ...] de uma extração."""
    paginas = []
    for bruto in texto.split("\f"):
        m = RODAPE.search(bruto)
        if not m:
            continue
        paginas.append((int(m.group(1)), bruto))
    return paginas


def extrair_pinos(paginas):
    """Le as tabelas 3-5 a 3-9, mantendo a tabela corrente entre paginas."""
    pinos = {}
    tabela = None
    for pagina_impressa, bruto in paginas:
        for linha in bruto.splitlines():
            m = CABECALHO_TABELA.match(linha)
            if m:
                tabela = m.group(1)
                continue
            if tabela not in TABELAS:
                continue
            m = LINHA_PIN.match(linha)
            if not m:
                continue
            sinal, pino, descricao, io = m.groups()
            if sinal in pinos:
                raise SystemExit(f"sinal repetido no manual: {sinal}")
            pinos[sinal] = {
                "pino": pino,
                "io_manual": io,
                "tabela": tabela,
                "pagina": pagina_impressa,
                "descricao": descricao.strip(),
            }
    return pinos


def pdftotext(*args: str) -> str:
    return subprocess.run(
        ["pdftotext", *args, "-"], check=True, capture_output=True, text=True
    ).stdout


def extrair_documento_inteiro(pdf: Path):
    return extrair_pinos(extrair_paginas(pdftotext("-layout", str(pdf))))


def extrair_pagina_a_pagina(pdf: Path, n_paginas: int):
    paginas = []
    for p in range(1, n_paginas + 1):
        texto = pdftotext("-f", str(p), "-l", str(p), "-layout", str(pdf))
        paginas.extend(extrair_paginas(texto))
    return extrair_pinos(paginas)


def contar_paginas(pdf: Path) -> int:
    saida = subprocess.run(
        ["pdfinfo", str(pdf)], check=True, capture_output=True, text=True
    ).stdout
    m = re.search(r"^Pages:\s+(\d+)", saida, re.MULTILINE)
    if not m:
        raise SystemExit("pdfinfo nao informou o numero de paginas")
    return int(m.group(1))


def sinais_do_topo() -> dict[str, int]:
    texto = (RAIZ / "rtl" / "top_de10.sv").read_text(encoding="utf-8")
    m = re.search(r"module\s+top_de10\b.*?\)\s*\((.*?)\);", texto, re.DOTALL)
    if not m:
        raise SystemExit("nao encontrei a lista de portas de top_de10")
    portas = {}
    for linha in m.group(1).splitlines():
        mp = re.match(
            r"\s*(?:input|output)\s+logic\s*(\[(\d+):(\d+)\])?\s*(\w+)\s*,?\s*$",
            linha,
        )
        if not mp:
            continue
        faixa, msb, lsb, nome = mp.groups()
        largura = 1 if faixa is None else abs(int(msb) - int(lsb)) + 1
        portas[nome] = largura
    return portas


def expandir_portas(portas: dict[str, int]) -> dict[str, str]:
    """Mapa sinal de pino -> porta do topo, na forma SW[0] -> SW."""
    sinais = {}
    for nome, largura in portas.items():
        if largura == 1:
            sinais[nome] = nome
        else:
            m = re.match(r"^([A-Z0-9]+)_?(\d*)$", nome)
            if m and m.group(2):
                # Nome da porta do manual, por exemplo HEX0 a HEX5.
                for bit in range(largura):
                    sinais[f"{nome}[{bit}]"] = nome
            else:
                for bit in range(largura):
                    sinais[f"{nome}[{bit}]"] = nome
    return sinais


def ler_docs(caminho: Path):
    linhas = caminho.read_text(encoding="utf-8").splitlines()
    pinos = {}
    duplicatas = []
    for linha in linhas:
        if not linha.startswith("|"):
            continue
        campos = [c.strip() for c in linha.strip().strip("|").split("|")]
        if len(campos) != 5:
            continue
        sinal, pino, io, tabela, pagina = campos
        sinal = sinal.strip("`")
        pino = pino.strip("`")
        if not re.match(r"^(CLOCK_50|KEY\[\d+\]|SW\[\d+\]|LEDR\[\d+\]|HEX\d\[\d\])$", sinal):
            continue
        if not pino.startswith("PIN_"):
            continue
        if not tabela.startswith("3-"):
            tabela = tabela.removeprefix("Tabela ").strip()
        if sinal in pinos:
            duplicatas.append(sinal)
            continue
        pinos[sinal] = {
            "pino": pino.strip("`"),
            "io_docs": io,
            "tabela": tabela,
            "pagina": int(pagina),
        }
    return pinos, duplicatas


def ler_qsf(caminho: Path):
    texto = caminho.read_text(encoding="utf-8")
    locais = {}
    locais_dup = []
    for m in re.finditer(
        r"^\s*set_location_assignment\s+(PIN_[A-Z0-9]+)\s+-to\s+(\S+)\s*$",
        texto,
        re.MULTILINE,
    ):
        pino, sinal = m.groups()
        if sinal in locais:
            locais_dup.append(sinal)
            continue
        locais[sinal] = pino
    padroes = {}
    padroes_dup = []
    for m in re.finditer(
        r'^\s*set_instance_assignment\s+-name\s+IO_STANDARD\s+"([^"]+)"\s+-to\s+(\S+)\s*$',
        texto,
        re.MULTILINE,
    ):
        padrao, sinal = m.groups()
        if sinal in padroes:
            padroes_dup.append(sinal)
            continue
        padroes[sinal] = padrao
    return locais, padroes, locais_dup, padroes_dup


def io_esperado(manual: str) -> str:
    return "3.3-V LVTTL" if manual == "3.3V" else "2.5 V"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("pdf", type=Path, help="caminho do manual da DE10-Standard")
    args = parser.parse_args()

    pdf = args.pdf.expanduser()
    if not pdf.is_file():
        raise SystemExit(f"manual nao encontrado: {pdf}")

    # Portas do topo primeiro, para separar os pinos usados dos demais das
    # tabelas 3-5 a 3-9 (os outros tres relogios de 50 MHz e os dois de 25 MHz).
    portas = sinais_do_topo()
    bits = sum(portas.values())
    print(f"manual: {pdf}")
    print(f"portas de top_de10.sv: {len(portas)} sinais, {bits} bits")
    esperados = expandir_portas(portas)
    usados = set(esperados)

    doc_todos = extrair_documento_inteiro(pdf)
    pag_todos = extrair_pagina_a_pagina(pdf, contar_paginas(pdf))
    extras = sorted(set(doc_todos) - usados)
    print(f"extracao 1 (documento inteiro, pdftotext -layout): {len(doc_todos)} pinos")
    print(f"extracao 2 (pagina a pagina, pdftotext -f P -l P -layout): {len(pag_todos)} pinos")
    if extras:
        print("pinos das tabelas fora do topo (nao usados): " + ", ".join(extras))

    erros = 0
    diferencas = 0
    for sinal in sorted(set(doc_todos) | set(pag_todos)):
        if doc_todos.get(sinal) != pag_todos.get(sinal):
            diferencas += 1
            print(f"DIFERENCA: {sinal}: {doc_todos.get(sinal)} != {pag_todos.get(sinal)}")
    print(f"diferencas entre as duas extracoes: {diferencas}")
    erros += diferencas

    doc = {s: v for s, v in doc_todos.items() if s in usados}
    pag = {s: v for s, v in pag_todos.items() if s in usados}
    if set(doc) != usados:
        erros += 1
        print(
            "ERRO: pinos do manual diferentes das portas do topo: "
            f"faltam={sorted(usados - set(doc))} "
            f"sobram={sorted(set(doc) - usados)}"
        )

    # Contagem por tabela.
    for tabela in sorted(TABELAS):
        n = sum(1 for v in doc.values() if v["tabela"] == tabela)
        print(f"tabela {tabela}: {n} pinos usados")
    print(f"pinos usados pelo topo nas tabelas 3-5 a 3-9: {len(doc)}")
    if len(doc) != bits:
        erros += 1
        print(f"ERRO: manual tem {len(doc)} pinos usados, topo tem {bits} bits")

    # Tabela de docs/pinos_de10.md.
    docs, docs_dup = ler_docs(RAIZ / "docs" / "pinos_de10.md")
    print(f"docs/pinos_de10.md: {len(docs) + len(docs_dup)} linhas de pino")
    for sinal in sorted(set(docs_dup)):
        erros += 1
        print(
            f"ERRO: sinal repetido em docs/pinos_de10.md: "
            f"{sinal} ({docs_dup.count(sinal) + 1} ocorrencias)"
        )
    if len(docs) != len(doc):
        erros += 1
        print(f"ERRO: docs tem {len(docs)} linhas, manual tem {len(doc)} pinos")
    for sinal, ref in doc.items():
        got = docs.get(sinal)
        if got is None:
            erros += 1
            print(f"ERRO: docs sem o sinal {sinal}")
            continue
        if (got["pino"], got["tabela"], got["pagina"]) != (
            ref["pino"],
            ref["tabela"],
            ref["pagina"],
        ):
            erros += 1
            print(f"ERRO: docs divergem no sinal {sinal}: {got} != {ref}")
        padrao = io_esperado(ref["io_manual"])
        if padrao not in got["io_docs"]:
            erros += 1
            print(f"ERRO: docs sem o padrao {padrao} em {sinal}: {got['io_docs']}")

    # QSF.
    locais, padroes, locais_dup, padroes_dup = ler_qsf(
        RAIZ / "quartus" / "acelerador" / "acelerador.qsf"
    )
    print(
        f"acelerador.qsf: {len(locais) + len(locais_dup)} set_location_assignment, "
        f"{len(padroes) + len(padroes_dup)} IO_STANDARD"
    )
    for sinal in sorted(set(locais_dup)):
        erros += 1
        print(
            f"ERRO: set_location_assignment repetido em acelerador.qsf: "
            f"{sinal} ({locais_dup.count(sinal) + 1} ocorrencias)"
        )
    for sinal in sorted(set(padroes_dup)):
        erros += 1
        print(
            f"ERRO: IO_STANDARD repetido em acelerador.qsf: "
            f"{sinal} ({padroes_dup.count(sinal) + 1} ocorrencias)"
        )
    if len(locais) != len(doc) or len(locais) != bits:
        erros += 1
        print(
            f"ERRO: contagens diferentes: qsf={len(locais)}, "
            f"manual={len(doc)}, bits do topo={bits}"
        )
    if set(locais) != set(doc):
        erros += 1
        print(
            "ERRO: sinais do qsf diferentes do manual: "
            f"faltam={sorted(set(doc) - set(locais))} "
            f"sobram={sorted(set(locais) - set(doc))}"
        )
    if set(padroes) != usados:
        erros += 1
        print(
            "ERRO: sinais de IO_STANDARD diferentes das portas do topo: "
            f"faltam={sorted(usados - set(padroes))} "
            f"sobram={sorted(set(padroes) - usados)}"
        )
    for sinal, ref in doc.items():
        if locais.get(sinal) != ref["pino"]:
            erros += 1
            print(f"ERRO: pino no qsf diverge em {sinal}: {locais.get(sinal)} != {ref['pino']}")
        esperado = io_esperado(ref["io_manual"])
        if padroes.get(sinal) != esperado:
            erros += 1
            print(
                f"ERRO: IO_STANDARD no qsf diverge em {sinal}: "
                f"{padroes.get(sinal)} != {esperado}"
            )

    if erros:
        print(f"*** CONFERENCIA FALHOU ({erros} erros) ***")
        return 1
    print(f"OK: {len(doc)} pinos conferidos nas duas extracoes, no docs e no .qsf")
    return 0


if __name__ == "__main__":
    sys.exit(main())
