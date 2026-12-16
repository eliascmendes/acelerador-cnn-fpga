/*
 * lenet5_int8.c - Referencia em software da inferencia INT8 da LeNet-5
 * TCC: Acelerador de Redes Neurais Quantizadas em FPGA
 *
 * Mesma aritmetica do golden model em Python (model/train_quant_lenet5.py):
 *   - pesos int8, vieses int32, ativacoes int8 em [0, 127] apos ReLU
 *   - acumulador int32 (somado em int64 com checagem de faixa)
 *   - requantizacao y = clamp((acc*M0 + 2^(shift-1)) >> shift, 0, 127),
 *     produto em 64 bits e deslocamento com arredondamento para baixo
 *   - max-pool 2x2; fc3 produz logits int32 (sem requantizacao)
 *
 * Valida as 100 imagens de mem/test_images.mem contra mem/test_logits_int8.mem
 * (bit a bit) e mem/test_pred_int8.mem, e mede a latencia por inferencia com
 * clock_gettime(CLOCK_MONOTONIC) em REPS repeticoes do conjunto.
 *
 * Uso:   lenet5_int8 [dir_mem] [repeticoes] [--exportar-pool1 ARQUIVO]
 *        [--exportar-pool2 ARQUIVO] [--exportar-fc1 ARQUIVO]
 *        [--exportar-fc2 ARQUIVO]   (padrao: mem 30)
 *
 * --acuracia ARQ_IMAGENS ARQ_ROTULOS N mede a acuracia INT8 em N imagens
 * (por exemplo, as 10.000 do MNIST convertidas por scripts/mnist_para_mem.py):
 * le o modelo em dir_mem, roda a inferencia so com inteiros em cada imagem e
 * compara a classe prevista com o rotulo. Nao altera a validacao padrao das
 * 100 imagens de mem/.
 *
 * --exportar-pool1 grava o mapa do pool1 das 100 imagens no formato $readmemh:
 *   um valor por linha, dois digitos hexadecimais, ordem [img][canal][linha][col],
 *   6 x 14 x 14 = 1.176 valores por imagem, 117.600 no total. Serve de vetor
 *   para o testbench do caminho de dados (tb/tb_conv1.sv). O arquivo fica fora
 *   de mem/, que nunca e alterado.
 *
 * --exportar-pool2 grava o mapa do pool2 das 100 imagens no mesmo formato:
 *   ordem [img][canal][linha][col], 16 x 5 x 5 = 400 valores por imagem,
 *   40.000 no total. Serve de vetor para o testbench da conv2 (tb/tb_conv2.sv).
 *   As duas opcoes de exportacao nao alteram a validacao padrao.
 *
 * --exportar-fc1 e --exportar-fc2 gravam as ativacoes das camadas densas no
 *   mesmo formato $readmemh: ordem [img][neuronio], 120 valores por imagem
 *   (12.000 no total) na fc1 e 84 por imagem (8.400 no total) na fc2. Servem
 *   de vetor para o testbench das camadas densas (tb/tb_fc12.sv). As quatro
 *   opcoes de exportacao nao alteram a saida padrao.
 *
 * Saida: codigo 0 se APROVADO, 1 se REPROVADO, 2 em erro de leitura ou escrita.
 */
#define _POSIX_C_SOURCE 199309L
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define N_IMG   100
#define IMG     28
#define QMAX    127

/* dimensoes */
#define C1 6
#define C2 16
#define K  5
#define P1 14          /* saida do pool1 */
#define O2 10          /* saida da conv2 */
#define P2 5           /* saida do pool2 */
#define F0 (C2 * P2 * P2)
#define F1 120
#define F2 84
#define F3 10

typedef struct {
    int8_t  w1[C1 * 1 * K * K];   int32_t b1[C1];
    int8_t  w2[C2 * C1 * K * K];  int32_t b2[C2];
    int8_t  w3[F1 * F0];          int32_t b3[F1];
    int8_t  w4[F2 * F1];          int32_t b4[F2];
    int8_t  w5[F3 * F2];          int32_t b5[F3];
    int64_t m0[4];
    int     shift[4];
} model_t;

static int g_range_error = 0;

/* ------------------------------------------------------------------ */
/* Leitura de arquivos                                                 */
/* ------------------------------------------------------------------ */
static int read_mem_path(const char *path, int width, int64_t *out, size_t n)
{
    char line[256];
    FILE *f = fopen(path, "r");
    if (!f) { fprintf(stderr, "erro: nao abriu %s\n", path); return -1; }
    size_t count = 0;
    while (fgets(line, sizeof line, f)) {
        char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '\0' || *p == '\n' || *p == '\r' || (p[0] == '/' && p[1] == '/')) continue;
        if (count >= n) { count++; break; }
        uint64_t v = strtoull(p, NULL, 16);
        int64_t s = (int64_t)v;
        if (v & (1ULL << (width - 1))) s -= (int64_t)(1ULL << width);   /* complemento de dois */
        out[count++] = s;
    }
    fclose(f);
    if (count != n) {
        fprintf(stderr, "erro: %s tem %zu valores, esperado %zu\n", path, count, n);
        return -1;
    }
    return 0;
}

static int read_mem(const char *dir, const char *name, int width, int64_t *out, size_t n)
{
    char path[1024];
    snprintf(path, sizeof path, "%s/%s", dir, name);
    return read_mem_path(path, width, out, n);
}

static int load_i8_path(const char *path, int8_t *dst, size_t n)
{
    int64_t *tmp = malloc(n * sizeof *tmp);
    if (!tmp || read_mem_path(path, 8, tmp, n)) { free(tmp); return -1; }
    for (size_t i = 0; i < n; i++) dst[i] = (int8_t)tmp[i];
    free(tmp);
    return 0;
}

static int load_i8(const char *dir, const char *name, int8_t *dst, size_t n)
{
    int64_t *tmp = malloc(n * sizeof *tmp);
    if (!tmp || read_mem(dir, name, 8, tmp, n)) { free(tmp); return -1; }
    for (size_t i = 0; i < n; i++) dst[i] = (int8_t)tmp[i];
    free(tmp);
    return 0;
}

static int load_i32(const char *dir, const char *name, int32_t *dst, size_t n)
{
    int64_t *tmp = malloc(n * sizeof *tmp);
    if (!tmp || read_mem(dir, name, 32, tmp, n)) { free(tmp); return -1; }
    for (size_t i = 0; i < n; i++) dst[i] = (int32_t)tmp[i];
    free(tmp);
    return 0;
}

/* Leitor minimo de quant_params.json: procura "M0" e "shift" dentro do
 * objeto de cada camada (os objetos nao tem chaves aninhadas). */
static int load_qparams(const char *dir, model_t *m)
{
    static const char *names[4] = { "conv1", "conv2", "fc1", "fc2" };
    char path[1024];
    snprintf(path, sizeof path, "%s/quant_params.json", dir);
    FILE *f = fopen(path, "rb");
    if (!f) { fprintf(stderr, "erro: nao abriu %s\n", path); return -1; }
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    char *buf = malloc((size_t)size + 1);
    if (!buf || fread(buf, 1, (size_t)size, f) != (size_t)size) { fclose(f); free(buf); return -1; }
    buf[size] = '\0';
    fclose(f);

    for (int l = 0; l < 4; l++) {
        char key[32];
        snprintf(key, sizeof key, "\"%s\": {", names[l]);
        char *obj = strstr(buf, key);
        char *end = obj ? strchr(obj, '}') : NULL;
        char *pm = obj ? strstr(obj, "\"M0\":") : NULL;
        char *ps = obj ? strstr(obj, "\"shift\":") : NULL;
        if (!obj || !end || !pm || !ps || pm > end || ps > end) {
            fprintf(stderr, "erro: M0/shift de %s nao encontrados em %s\n", names[l], path);
            free(buf);
            return -1;
        }
        m->m0[l] = strtoll(pm + 5, NULL, 10);
        m->shift[l] = (int)strtol(ps + 8, NULL, 10);
    }
    free(buf);
    return 0;
}

static int load_model(const char *dir, model_t *m)
{
    return load_i8(dir, "conv1_w.mem", m->w1, sizeof m->w1) || load_i32(dir, "conv1_b.mem", m->b1, C1) ||
           load_i8(dir, "conv2_w.mem", m->w2, sizeof m->w2) || load_i32(dir, "conv2_b.mem", m->b2, C2) ||
           load_i8(dir, "fc1_w.mem",   m->w3, sizeof m->w3) || load_i32(dir, "fc1_b.mem",   m->b3, F1) ||
           load_i8(dir, "fc2_w.mem",   m->w4, sizeof m->w4) || load_i32(dir, "fc2_b.mem",   m->b4, F2) ||
           load_i8(dir, "fc3_w.mem",   m->w5, sizeof m->w5) || load_i32(dir, "fc3_b.mem",   m->b5, F3) ||
           load_qparams(dir, m);
}

/* ------------------------------------------------------------------ */
/* Aritmetica                                                          */
/* ------------------------------------------------------------------ */
static inline int32_t to_acc32(int64_t s)
{
    if (s > INT32_MAX || s < INT32_MIN) g_range_error = 1;
    return (int32_t)s;
}

/* floor(v / 2^s) sem depender do >> em numeros negativos */
static inline int64_t floor_shift(int64_t v, int s)
{
    return v >= 0 ? (v >> s) : -(((-v) - 1) >> s) - 1;
}

static inline int8_t requant_relu(int32_t acc, int64_t m0, int shift)
{
    int64_t y = floor_shift((int64_t)acc * m0 + ((int64_t)1 << (shift - 1)), shift);
    if (y < 0) y = 0;
    if (y > QMAX) y = QMAX;
    return (int8_t)y;
}

static inline int8_t max4(int8_t a, int8_t b, int8_t c, int8_t d)
{
    int8_t m = a;
    if (b > m) m = b;
    if (c > m) m = c;
    if (d > m) m = d;
    return m;
}

static void fc_layer(const int8_t *x, int nin, const int8_t *w, const int32_t *b, int nout,
                     int32_t *acc_out)
{
    for (int o = 0; o < nout; o++) {
        int64_t s = b[o];
        const int8_t *wr = w + (size_t)o * nin;
        for (int i = 0; i < nin; i++) s += (int32_t)x[i] * wr[i];
        acc_out[o] = to_acc32(s);
    }
}

/* Inferencia de uma imagem 28x28 (int8 em [0,127]); devolve logits int32.
 * Se p1_out nao for NULL, recebe o mapa do pool1 em [canal][linha][col];
 * se p2_out nao for NULL, recebe o mapa do pool2 na mesma ordem; se h1_out
 * ou h2_out nao forem NULL, recebem as ativacoes da fc1 (120) e da fc2 (84). */
static void infer(const model_t *m, const int8_t *img, int32_t logits[F3],
                  int8_t *p1_out, int8_t *p2_out, int8_t *h1_out, int8_t *h2_out)
{
    int8_t a1[C1][IMG][IMG];
    int8_t p1[C1][P1][P1];
    int8_t a2[C2][O2][O2];
    int8_t p2[F0];
    int8_t h1[F1], h2[F2];
    int32_t acc[F1];

    /* conv1: 1 -> 6, 5x5, padding 2 */
    for (int c = 0; c < C1; c++)
        for (int y = 0; y < IMG; y++)
            for (int x = 0; x < IMG; x++) {
                int64_t s = m->b1[c];
                for (int ky = 0; ky < K; ky++) {
                    int iy = y + ky - 2;
                    if (iy < 0 || iy >= IMG) continue;
                    for (int kx = 0; kx < K; kx++) {
                        int ix = x + kx - 2;
                        if (ix < 0 || ix >= IMG) continue;
                        s += (int32_t)m->w1[(c * K + ky) * K + kx] * img[iy * IMG + ix];
                    }
                }
                a1[c][y][x] = requant_relu(to_acc32(s), m->m0[0], m->shift[0]);
            }
    /* pool1 2x2 */
    for (int c = 0; c < C1; c++)
        for (int y = 0; y < P1; y++)
            for (int x = 0; x < P1; x++)
                p1[c][y][x] = max4(a1[c][2*y][2*x], a1[c][2*y][2*x+1], a1[c][2*y+1][2*x], a1[c][2*y+1][2*x+1]);
    if (p1_out) memcpy(p1_out, p1, sizeof p1);

    /* conv2: 6 -> 16, 5x5, sem padding */
    for (int c = 0; c < C2; c++)
        for (int y = 0; y < O2; y++)
            for (int x = 0; x < O2; x++) {
                int64_t s = m->b2[c];
                for (int ci = 0; ci < C1; ci++)
                    for (int ky = 0; ky < K; ky++)
                        for (int kx = 0; kx < K; kx++)
                            s += (int32_t)m->w2[((c * C1 + ci) * K + ky) * K + kx] * p1[ci][y + ky][x + kx];
                a2[c][y][x] = requant_relu(to_acc32(s), m->m0[1], m->shift[1]);
            }
    /* pool2 2x2 + flatten na ordem [c][y][x] (igual a torch.flatten) */
    for (int c = 0; c < C2; c++)
        for (int y = 0; y < P2; y++)
            for (int x = 0; x < P2; x++)
                p2[(c * P2 + y) * P2 + x] =
                    max4(a2[c][2*y][2*x], a2[c][2*y][2*x+1], a2[c][2*y+1][2*x], a2[c][2*y+1][2*x+1]);
    if (p2_out) memcpy(p2_out, p2, sizeof p2);

    fc_layer(p2, F0, m->w3, m->b3, F1, acc);
    for (int i = 0; i < F1; i++) h1[i] = requant_relu(acc[i], m->m0[2], m->shift[2]);
    if (h1_out) memcpy(h1_out, h1, sizeof h1);
    fc_layer(h1, F1, m->w4, m->b4, F2, acc);
    for (int i = 0; i < F2; i++) h2[i] = requant_relu(acc[i], m->m0[3], m->shift[3]);
    if (h2_out) memcpy(h2_out, h2, sizeof h2);
    fc_layer(h2, F2, m->w5, m->b5, F3, logits);
}

static int argmax10(const int32_t v[F3])
{
    int best = 0;                       /* primeiro maximo, como torch.argmax */
    for (int i = 1; i < F3; i++) if (v[i] > v[best]) best = i;
    return best;
}

static double now_s(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

/* ------------------------------------------------------------------ */
int main(int argc, char **argv)
{
    const char *dir = "mem";
    const char *exportar_pool1 = NULL;
    const char *exportar_pool2 = NULL;
    const char *exportar_fc1 = NULL;
    const char *exportar_fc2 = NULL;
    const char *arq_imagens = NULL;
    const char *arq_rotulos = NULL;
    int acuracia_n = 0;
    int reps = 30;
    int posicionais = 0;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--exportar-pool1") == 0) {
            if (i + 1 >= argc) {
                fprintf(stderr, "erro: --exportar-pool1 exige o nome do arquivo\n");
                return 2;
            }
            exportar_pool1 = argv[++i];
        } else if (strcmp(argv[i], "--exportar-pool2") == 0) {
            if (i + 1 >= argc) {
                fprintf(stderr, "erro: --exportar-pool2 exige o nome do arquivo\n");
                return 2;
            }
            exportar_pool2 = argv[++i];
        } else if (strcmp(argv[i], "--exportar-fc1") == 0) {
            if (i + 1 >= argc) {
                fprintf(stderr, "erro: --exportar-fc1 exige o nome do arquivo\n");
                return 2;
            }
            exportar_fc1 = argv[++i];
        } else if (strcmp(argv[i], "--exportar-fc2") == 0) {
            if (i + 1 >= argc) {
                fprintf(stderr, "erro: --exportar-fc2 exige o nome do arquivo\n");
                return 2;
            }
            exportar_fc2 = argv[++i];
        } else if (strcmp(argv[i], "--acuracia") == 0) {
            if (i + 3 >= argc) {
                fprintf(stderr, "erro: --acuracia exige ARQ_IMAGENS ARQ_ROTULOS N\n");
                return 2;
            }
            arq_imagens = argv[++i];
            arq_rotulos = argv[++i];
            acuracia_n = atoi(argv[++i]);
            if (acuracia_n <= 0) {
                fprintf(stderr, "erro: --acuracia exige N > 0\n");
                return 2;
            }
        } else if (posicionais == 0) {
            dir = argv[i];
            posicionais = 1;
        } else if (posicionais == 1) {
            reps = atoi(argv[i]);
            posicionais = 2;
        } else {
            fprintf(stderr, "erro: argumento inesperado: %s\n", argv[i]);
            return 2;
        }
    }
    if (reps < 2) reps = 2;

    static model_t m;
    static int8_t  images[N_IMG * IMG * IMG];
    static int32_t ref_logits[N_IMG * F3];
    static int8_t  labels[N_IMG], ref_pred[N_IMG];
    if (load_model(dir, &m))
        return 2;

#if defined(__aarch64__)
    const char *arch = "aarch64";
#elif defined(__arm__)
    const char *arch = "arm";
#elif defined(__x86_64__)
    const char *arch = "x86_64";
#else
    const char *arch = "desconhecida";
#endif
    printf("lenet5_int8: referencia em C da inferencia INT8 (so inteiros)\n");
    printf("arquitetura do binario: %s | compilador: %s\n", arch, __VERSION__);
    printf("requantizacao: M0/shift = conv1 %lld/%d, conv2 %lld/%d, fc1 %lld/%d, fc2 %lld/%d\n",
           (long long)m.m0[0], m.shift[0], (long long)m.m0[1], m.shift[1],
           (long long)m.m0[2], m.shift[2], (long long)m.m0[3], m.shift[3]);

    /* ---------------- acuracia em N imagens (opcional) ---------------- */
    if (arq_imagens && arq_rotulos) {
        int8_t *imgs = malloc((size_t)acuracia_n * IMG * IMG);
        int8_t *labs = malloc((size_t)acuracia_n);
        if (!imgs || !labs || load_i8_path(arq_imagens, imgs, (size_t)acuracia_n * IMG * IMG) ||
            load_i8_path(arq_rotulos, labs, (size_t)acuracia_n)) {
            free(imgs); free(labs);
            return 2;
        }
        int acertos = 0;
        for (int n = 0; n < acuracia_n; n++) {
            int32_t lg[F3];
            infer(&m, imgs + (size_t)n * IMG * IMG, lg, NULL, NULL, NULL, NULL);
            if (argmax10(lg) == labs[n]) acertos++;
        }
        printf("\nacuracia INT8 no conjunto de imagens de teste:\n");
        printf("  imagens: %d\n", acuracia_n);
        printf("  acertos: %d\n", acertos);
        printf("  erros: %d\n", acuracia_n - acertos);
        printf("  acuracia: %.2f%% (%d de %d)\n", 100.0 * acertos / acuracia_n, acertos, acuracia_n);
        if (g_range_error) printf("ATENCAO: algum acumulador excedeu a faixa de 32 bits\n");
        free(imgs); free(labs);
        return g_range_error ? 1 : 0;
    }

    if (load_i8(dir, "test_images.mem", images, sizeof images) ||
        load_i32(dir, "test_logits_int8.mem", ref_logits, N_IMG * F3) ||
        load_i8(dir, "test_labels.mem", labels, N_IMG) ||
        load_i8(dir, "test_pred_int8.mem", ref_pred, N_IMG))
        return 2;

    /* ---------------- exportacao do pool1 e do pool2 (opcional) ---------------- */
    static int8_t p1_buf[C1 * P1 * P1];
    static int8_t p2_buf[F0];
    static int8_t h1_buf[F1];
    static int8_t h2_buf[F2];
    FILE *f_pool1 = NULL;
    FILE *f_pool2 = NULL;
    FILE *f_fc1 = NULL;
    FILE *f_fc2 = NULL;
    unsigned long pool1_soma = 0;
    unsigned long pool2_soma = 0;
    unsigned long fc1_soma = 0;
    unsigned long fc2_soma = 0;
    if (exportar_pool1) {
        f_pool1 = fopen(exportar_pool1, "w");
        if (!f_pool1) {
            fprintf(stderr, "erro: nao criou %s\n", exportar_pool1);
            return 2;
        }
        fprintf(f_pool1, "// pool1 da referencia em C, 100 imagens MNIST de teste\n");
        fprintf(f_pool1, "// 6 canais x 14 x 14 = 1176 valores por imagem, 117600 no total\n");
        fprintf(f_pool1, "// ordem [img][canal][linha][col], 8 bits com sinal (complemento de dois), hex\n");
        fprintf(f_pool1, "// gerado por: sw/lenet5_int8 mem 2 --exportar-pool1 %s\n", exportar_pool1);
    }
    if (exportar_pool2) {
        f_pool2 = fopen(exportar_pool2, "w");
        if (!f_pool2) {
            fprintf(stderr, "erro: nao criou %s\n", exportar_pool2);
            return 2;
        }
        fprintf(f_pool2, "// pool2 da referencia em C, 100 imagens MNIST de teste\n");
        fprintf(f_pool2, "// 16 canais x 5 x 5 = 400 valores por imagem, 40000 no total\n");
        fprintf(f_pool2, "// ordem [img][canal][linha][col], 8 bits com sinal (complemento de dois), hex\n");
        fprintf(f_pool2, "// gerado por: sw/lenet5_int8 mem 2 --exportar-pool2 %s\n", exportar_pool2);
    }
    if (exportar_fc1) {
        f_fc1 = fopen(exportar_fc1, "w");
        if (!f_fc1) {
            fprintf(stderr, "erro: nao criou %s\n", exportar_fc1);
            return 2;
        }
        fprintf(f_fc1, "// fc1 da referencia em C, 100 imagens MNIST de teste\n");
        fprintf(f_fc1, "// 120 neuronios por imagem, 12000 no total\n");
        fprintf(f_fc1, "// ordem [img][neuronio], 8 bits com sinal (complemento de dois), hex\n");
        fprintf(f_fc1, "// gerado por: sw/lenet5_int8 mem 2 --exportar-fc1 %s\n", exportar_fc1);
    }
    if (exportar_fc2) {
        f_fc2 = fopen(exportar_fc2, "w");
        if (!f_fc2) {
            fprintf(stderr, "erro: nao criou %s\n", exportar_fc2);
            return 2;
        }
        fprintf(f_fc2, "// fc2 da referencia em C, 100 imagens MNIST de teste\n");
        fprintf(f_fc2, "// 84 neuronios por imagem, 8400 no total\n");
        fprintf(f_fc2, "// ordem [img][neuronio], 8 bits com sinal (complemento de dois), hex\n");
        fprintf(f_fc2, "// gerado por: sw/lenet5_int8 mem 2 --exportar-fc2 %s\n", exportar_fc2);
    }

    /* ---------------- validacao bit a bit ---------------- */
    int img_logit_div = 0, logit_div = 0, pred_div = 0, correct = 0;
    for (int n = 0; n < N_IMG; n++) {
        int32_t lg[F3];
        infer(&m, images + (size_t)n * IMG * IMG, lg,
              f_pool1 ? p1_buf : NULL, f_pool2 ? p2_buf : NULL,
              f_fc1 ? h1_buf : NULL, f_fc2 ? h2_buf : NULL);
        if (f_pool1) {
            for (int k = 0; k < C1 * P1 * P1; k++) {
                fprintf(f_pool1, "%02x\n", (unsigned)(uint8_t)p1_buf[k]);
                pool1_soma += (unsigned)(uint8_t)p1_buf[k];
            }
        }
        if (f_pool2) {
            for (int k = 0; k < F0; k++) {
                fprintf(f_pool2, "%02x\n", (unsigned)(uint8_t)p2_buf[k]);
                pool2_soma += (unsigned)(uint8_t)p2_buf[k];
            }
        }
        if (f_fc1) {
            for (int k = 0; k < F1; k++) {
                fprintf(f_fc1, "%02x\n", (unsigned)(uint8_t)h1_buf[k]);
                fc1_soma += (unsigned)(uint8_t)h1_buf[k];
            }
        }
        if (f_fc2) {
            for (int k = 0; k < F2; k++) {
                fprintf(f_fc2, "%02x\n", (unsigned)(uint8_t)h2_buf[k]);
                fc2_soma += (unsigned)(uint8_t)h2_buf[k];
            }
        }
        int bad = 0;
        for (int k = 0; k < F3; k++)
            if (lg[k] != ref_logits[n * F3 + k]) { bad = 1; logit_div++; }
        img_logit_div += bad;
        int p = argmax10(lg);
        if (p != ref_pred[n]) pred_div++;
        if (p == labels[n]) correct++;
        if (bad && img_logit_div <= 5)
            printf("  divergencia na imagem %d: logit[0] C=%ld esperado=%ld\n",
                   n, (long)lg[0], (long)ref_logits[n * F3]);
    }
    if (f_pool1) {
        if (fclose(f_pool1) != 0) {
            fprintf(stderr, "erro: falha ao fechar %s\n", exportar_pool1);
            return 2;
        }
        printf("\nexportacao do pool1 (vetor do testbench do caminho de dados):\n");
        printf("  arquivo: %s\n", exportar_pool1);
        printf("  valores: %d (%d imagens x %d canais x %d x %d)\n",
               N_IMG * C1 * P1 * P1, N_IMG, C1, P1, P1);
        printf("  soma de controle: %lu\n", pool1_soma);
    }
    if (f_pool2) {
        if (fclose(f_pool2) != 0) {
            fprintf(stderr, "erro: falha ao fechar %s\n", exportar_pool2);
            return 2;
        }
        printf("\nexportacao do pool2 (vetor do testbench do caminho de dados):\n");
        printf("  arquivo: %s\n", exportar_pool2);
        printf("  valores: %d (%d imagens x %d canais x %d x %d)\n",
               N_IMG * F0, N_IMG, C2, P2, P2);
        printf("  soma de controle: %lu\n", pool2_soma);
    }
    if (f_fc1) {
        if (fclose(f_fc1) != 0) {
            fprintf(stderr, "erro: falha ao fechar %s\n", exportar_fc1);
            return 2;
        }
        printf("\nexportacao da fc1 (vetor do testbench das camadas densas):\n");
        printf("  arquivo: %s\n", exportar_fc1);
        printf("  valores: %d (%d imagens x %d neuronios)\n", N_IMG * F1, N_IMG, F1);
        printf("  soma de controle: %lu\n", fc1_soma);
    }
    if (f_fc2) {
        if (fclose(f_fc2) != 0) {
            fprintf(stderr, "erro: falha ao fechar %s\n", exportar_fc2);
            return 2;
        }
        printf("\nexportacao da fc2 (vetor do testbench das camadas densas):\n");
        printf("  arquivo: %s\n", exportar_fc2);
        printf("  valores: %d (%d imagens x %d neuronios)\n", N_IMG * F2, N_IMG, F2);
        printf("  soma de controle: %lu\n", fc2_soma);
    }
    if (g_range_error) printf("ATENCAO: algum acumulador excedeu a faixa de 32 bits\n");
    int ok = (img_logit_div == 0 && pred_div == 0 && !g_range_error);
    printf("\nvalidacao contra o golden model (Python):\n");
    printf("  imagens: %d\n", N_IMG);
    printf("  imagens com logits divergentes: %d (logits divergentes: %d de %d)\n",
           img_logit_div, logit_div, N_IMG * F3);
    printf("  predicoes divergentes: %d\n", pred_div);
    printf("  acertos contra o rotulo verdadeiro: %d de %d\n", correct, N_IMG);
    printf("  resultado: %s\n", ok ? "APROVADO" : "REPROVADO");

    /* ---------------- medicao de tempo ---------------- */
    volatile int checksum = 0;
    int32_t lg[F3];
    for (int n = 0; n < N_IMG; n++) {             /* aquecimento, nao medido */
        infer(&m, images + (size_t)n * IMG * IMG, lg, NULL, NULL, NULL, NULL);
        checksum += argmax10(lg);
    }
    double *t_us = malloc((size_t)reps * sizeof *t_us);
    if (!t_us) return 2;
    for (int r = 0; r < reps; r++) {
        double t0 = now_s();
        for (int n = 0; n < N_IMG; n++) {
            infer(&m, images + (size_t)n * IMG * IMG, lg, NULL, NULL, NULL, NULL);
            checksum += argmax10(lg);
        }
        t_us[r] = (now_s() - t0) * 1e6 / N_IMG;
    }
    double mean = 0, var = 0, mn = t_us[0], mx = t_us[0];
    for (int r = 0; r < reps; r++) {
        mean += t_us[r];
        if (t_us[r] < mn) mn = t_us[r];
        if (t_us[r] > mx) mx = t_us[r];
    }
    mean /= reps;
    for (int r = 0; r < reps; r++) var += (t_us[r] - mean) * (t_us[r] - mean);
    double sd = sqrt(var / (reps - 1));
    printf("\nlatencia por inferencia (%d repeticoes de %d imagens, CLOCK_MONOTONIC):\n", reps, N_IMG);
    printf("  media:         %.2f us\n", mean);
    printf("  desvio padrao: %.2f us (amostral, n-1)\n", sd);
    printf("  minimo:        %.2f us\n", mn);
    printf("  maximo:        %.2f us\n", mx);
    printf("  checksum das predicoes: %d\n", checksum);
    free(t_us);
    return ok ? 0 : 1;
}
