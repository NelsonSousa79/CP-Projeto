// Diagnóstico: porque é que a versão OpenMP demora mais com N = 4000 do que com N = 5000 no A64FX?
//
// O GCC põe a cópia privada de a[], criada por reduction(+:a[:3n]), na pilha de cada thread,
// num endereço que depende de N. Aqui o mesmo ciclo de pares corre de duas formas:
//   pilha  igual a computeAccelerations() de src/MD.cpp, com a cópia na pilha
//   heap   cópia num buffer próprio, com o desvio D em relação a r[] escolhido por nós
// Com um segundo argumento ("fino") corre só o heap, com D de 0 a 4096 em passos de 128: o A64FX
// compara apenas os bits 11 a 0 dos endereços, por isso o efeito repete-se de 4 em 4 KiB.
// Saída: CSV com D, o tempo total e o tempo só dos pares (o resto é a soma das cópias).
#include <math.h>
#include <omp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const int MAXPART = 100001;
const int STEPS = 100;
double r[MAXPART][3];
double a[MAXPART][3];
int N;
double tPairs;
uintptr_t privAddr;   // da thread 1: a pilha da thread 0 é a do processo e fica noutro sítio

// Os átomos deslocam-se em cada passo, para r[] sair das caches das outras threads como em MD.cpp
static void move(int step) {
    const double d = (step % 2) ? 1e-9 : -1e-9;
#pragma omp parallel for schedule(static)
    for (int i = 0; i < N; i++)
        for (int k = 0; k < 3; k++) r[i][k] += d;
}

#define PAIRS(acc)                                                          \
    const double xi = r[i][0], yi = r[i][1], zi = r[i][2];                  \
    double axi = 0., ayi = 0., azi = 0.;                                    \
    _Pragma("omp simd reduction(+:axi, ayi, azi, pot)")                     \
    for (int j = i+1; j < n; j++) {                                         \
        const double dx = xi - r[j][0];                                     \
        const double dy = yi - r[j][1];                                     \
        const double dz = zi - r[j][2];                                     \
        const double inv2 = 1.0 / (dx*dx + dy*dy + dz*dz);                  \
        const double inv6 = inv2*inv2*inv2;                                 \
        const double f    = 24.0 * inv6 * inv2 * (2.0*inv6 - 1.0);          \
        axi += dx*f;  ayi += dy*f;  azi += dz*f;                            \
        acc[3*j]   -= dx*f;                                                 \
        acc[3*j+1] -= dy*f;                                                 \
        acc[3*j+2] -= dz*f;                                                 \
        pot += inv6 * (inv6 - 1.0);                                         \
    }                                                                       \
    acc[3*i] += axi;  acc[3*i+1] += ayi;  acc[3*i+2] += azi;

static double forcesStack() {
    const int n = N;
    double pot = 0.;
    double *af = &a[0][0];
    double tEnd = 0.;
    memset(af, 0, 3*n*sizeof(double));
    const double t0 = omp_get_wtime();
#pragma omp parallel reduction(+:af[:3*n], pot)
    {
#pragma omp for schedule(dynamic, 16)
        for (int i = 0; i < n-1; i++) { PAIRS(af) }
        if (omp_get_thread_num() == 1) privAddr = (uintptr_t)af;
#pragma omp master
        tEnd = omp_get_wtime();
    }
    tPairs += tEnd - t0;
    return pot;
}

static double forcesHeap(char *base, size_t stride) {
    const int n = N;
    double pot = 0.;
    double *af = &a[0][0];
    double tEnd = 0.;
    memset(af, 0, 3*n*sizeof(double));
    const double t0 = omp_get_wtime();
#pragma omp parallel reduction(+:pot)
    {
        double *my = (double *)(base + omp_get_thread_num() * stride);
        memset(my, 0, 3*n*sizeof(double));
#pragma omp for schedule(dynamic, 16)
        for (int i = 0; i < n-1; i++) { PAIRS(my) }
        if (omp_get_thread_num() == 1) privAddr = (uintptr_t)my;
#pragma omp master
        tEnd = omp_get_wtime();
#pragma omp critical
        for (int k = 0; k < 3*n; k++) af[k] += my[k];
    }
    tPairs += tEnd - t0;
    return pot;
}

static void init(int n) {
    N = n;
    srand(1);
    const int side = (int)ceil(cbrt((double)n));
    for (int i = 0; i < n; i++) {
        const int c[3] = {i / (side*side), (i / side) % side, i % side};
        for (int k = 0; k < 3; k++) r[i][k] = 1.2 * c[k] + 0.1 * rand() / RAND_MAX;
    }
}

static void run(const char *mode, int n, int rep, char *base, size_t stride) {
    init(n);
    if (base) forcesHeap(base, stride); else forcesStack();   // aquecimento
    tPairs = 0.;
    double pot = 0.;
    const double t0 = omp_get_wtime();
    for (int s = 0; s < STEPS; s++) {
        move(s);
        pot = base ? forcesHeap(base, stride) : forcesStack();
    }
    const double t = omp_get_wtime() - t0;
    printf("%s,%d,%d,%lu,%lu,%.6f,%.6f,%.10e\n", mode, n, rep,
           (unsigned long)((privAddr - (uintptr_t)r) % 65536), (unsigned long)(privAddr % 256), t, tPairs, pot);
    fflush(stdout);
}

int main(int argc, char *argv[]) {
    if (omp_get_max_threads() < 2) { fprintf(stderr, "são precisas 2 ou mais threads\n"); return 1; }
    const int reps = argc > 1 ? atoi(argv[1]) : 3;
    const bool fine = argc > 2;
    const size_t stride = 4u << 20;   // 4 MiB por thread
    char *mem = (char *)aligned_alloc(65536, (omp_get_max_threads() + 1) * stride);
    if (!mem) { fprintf(stderr, "sem memória\n"); return 1; }
    char *base = mem + (uintptr_t)r % 65536;   // desvio D = 0 em relação a r[]

    printf("modo,N,rep,desvio_64K,desvio_256,t_total,t_pares,energia\n");
    for (int rep = 1; rep <= reps; rep++) {
        if (fine) {
            for (int n = 4000; n <= 5000; n += 1000)
                for (int d = 0; d <= 4096; d += 128) run("heap", n, rep, base + d, stride);
            continue;
        }
        // 1. Pilha, com N em passos de 250: o problema repete-se de 64 em 64 KiB ou só aparece uma vez?
        for (int n = 2000; n <= 8000; n += 250) run("pilha", n, rep, NULL, 0);
        // 2. Heap, com N fixo: o tempo muda só por mudar D?
        for (int n = 4000; n <= 5000; n += 1000) {
            for (int d = 0; d < 65536; d += 4096) run("heap", n, rep, base + d, stride);
            for (int d = 32; d < 256; d += 32)    run("heap", n, rep, base + d, stride);
        }
    }
    free(mem);
    return 0;
}
