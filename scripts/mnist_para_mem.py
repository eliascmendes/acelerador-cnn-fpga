#!/usr/bin/env python3
"""Converte o conjunto de teste do MNIST para o formato de mem/test_*.mem.

Meta do Plano: M4.3 (exportar pesos, vetores de teste e referencia em
software).

Objetivo: gerar data/test_images_10000.mem e data/test_labels_10000.mem com as
10.000 imagens de teste do MNIST quantizadas pela mesma regra de
mem/quant_params.json ("pixel [0,1] -> round(x*127)", isto e,
round(pixel/255 * 127)), para calcular a acuracia INT8 completa com a
referencia em C (sw/lenet5_int8.c).

O script so usa a biblioteca padrao do Python 3.

Formato de saida (copiado dos cabecalhos de mem/test_images.mem e
mem/test_labels.mem):
  - um valor por linha, dois digitos hexadecimais, complemento de dois;
  - imagens na ordem [img][linha][coluna], 28 x 28 = 784 valores por imagem;
  - rotulos em hexadecimal.

Conferencia obrigatoria: as 100 imagens e os 100 rotulos de mem/ tem de
reaparecer identicos bit a bit no conjunto convertido; o script imprime os
indices e para com codigo 1 se nao reencontrar.

Uso (na raiz do repositorio):
  python3 scripts/mnist_para_mem.py [dir_data]
  (padrao: data; le os arquivos .gz baixados em dir_data)
"""
import gzip
import hashlib
import os
import struct
import sys

IMG = 28
N_IMG = IMG * IMG
QMAX = 127
URL_IMAGENS = "https://storage.googleapis.com/cvdf-datasets/mnist/t10k-images-idx3-ubyte.gz"
URL_ROTULOS = "https://storage.googleapis.com/cvdf-datasets/mnist/t10k-labels-idx1-ubyte.gz"


def ler_idx(caminho, esperado_magic):
    with open(caminho, "rb") as f:
        dados = gzip.decompress(f.read())
    magic, n = struct.unpack(">II", dados[:8])
    if magic != esperado_magic:
        raise ValueError("magic inesperado em %s: %#x" % (caminho, magic))
    if esperado_magic == 2051:
        linhas, colunas = struct.unpack(">II", dados[8:16])
        if (linhas, colunas) != (IMG, IMG):
            raise ValueError("dimensoes inesperadas em %s: %dx%d" % (caminho, linhas, colunas))
        return dados[16:], n
    return dados[8:], n


def quantizar(pixel):
    """Regra de mem/quant_params.json: x = pixel/255 em [0,1], round(x*127)."""
    return round((pixel / 255.0) * QMAX)


def ler_mem(caminho):
    valores = []
    with open(caminho, "r") as f:
        for linha in f:
            s = linha.strip()
            if not s or s.startswith("//"):
                continue
            v = int(s, 16)
            if v >= 128:
                v -= 256
            valores.append(v)
    return valores


def escrever_mem(caminho, cabecalho, valores):
    with open(caminho, "w") as f:
        for linha in cabecalho:
            f.write("// %s\n" % linha)
        for v in valores:
            f.write("%02x\n" % (v & 0xFF))


def sha256(caminho):
    h = hashlib.sha256()
    with open(caminho, "rb") as f:
        for bloco in iter(lambda: f.read(1 << 20), b""):
            h.update(bloco)
    return h.hexdigest()


def main():
    dir_data = sys.argv[1] if len(sys.argv) > 1 else "data"
    arq_imagens = os.path.join(dir_data, "t10k-images-idx3-ubyte.gz")
    arq_rotulos = os.path.join(dir_data, "t10k-labels-idx1-ubyte.gz")

    print("MNIST teste -> formato .mem")
    print("  imagens: %s  sha256 %s" % (arq_imagens, sha256(arq_imagens)))
    print("  rotulos: %s  sha256 %s" % (arq_rotulos, sha256(arq_rotulos)))

    pix, n_img = ler_idx(arq_imagens, 2051)
    rot, n_lab = ler_idx(arq_rotulos, 2049)
    if n_img != 10000 or n_lab != 10000 or len(pix) != n_img * N_IMG or len(rot) != n_lab:
        raise ValueError("tamanho inesperado do MNIST: %d imagens, %d rotulos" % (n_img, n_lab))

    quant = [quantizar(p) for p in pix]
    if any(v < 0 or v > QMAX for v in quant):
        raise ValueError("valor quantizado fora de [0,127]")

    # conferencia contra mem/ (fonte da verdade)
    mem_img = ler_mem(os.path.join("mem", "test_images.mem"))
    mem_lab = ler_mem(os.path.join("mem", "test_labels.mem"))
    if len(mem_img) != 100 * N_IMG or len(mem_lab) != 100:
        raise ValueError("mem/test_images.mem ou test_labels.mem com tamanho inesperado")

    # procura a sequencia de 100 rotulos no conjunto convertido e confere as imagens
    indices = None
    for pos in range(0, n_lab - 100 + 1):
        if rot[pos:pos + 100] == bytes(mem_lab):
            iguais = all(
                quant[(pos + i) * N_IMG:(pos + i + 1) * N_IMG] == mem_img[i * N_IMG:(i + 1) * N_IMG]
                for i in range(100)
            )
            if iguais:
                indices = (pos, pos + 99)
                break
    if indices is None:
        print("FALHA: as 100 imagens/rotulos de mem/ nao foram reencontrados bit a bit")
        return 1
    print("  as 100 imagens e os 100 rotulos de mem/ sao os indices %d a %d do teste (bit a bit)" % indices)

    arq_img_out = os.path.join(dir_data, "test_images_10000.mem")
    arq_lab_out = os.path.join(dir_data, "test_labels_10000.mem")
    escrever_mem(
        arq_img_out,
        ["10000 imagens MNIST de teste, 28x28 int8 [0,127], ordem [img][lin][col]",
         "%d valores, 8 bits com sinal (complemento de dois), hex" % len(quant),
         "gerado por scripts/mnist_para_mem.py a partir de t10k-images-idx3-ubyte.gz"],
        quant,
    )
    escrever_mem(
        arq_lab_out,
        ["rotulos verdadeiros das 10000 imagens de teste",
         "10000 valores, 8 bits com sinal (complemento de dois), hex",
         "gerado por scripts/mnist_para_mem.py a partir de t10k-labels-idx1-ubyte.gz"],
        list(rot),
    )
    print("  gravado: %s (%d valores)" % (arq_img_out, len(quant)))
    print("  gravado: %s (%d valores)" % (arq_lab_out, len(rot)))
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
