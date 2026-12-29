# Resultados de benchmark (Deucalion, nós ARM A64FX)

Cada CSV tem uma coluna `commit` com a versão do código medida. O histórico da
branch `e2/openmp-opt` foi reescrito a 20/11/2026 (só as mensagens dos commits;
o código é idêntico), por isso os hashes registados nos CSV correspondem aos
seguintes commits atuais:

| Hash nos CSV / mensagens | Commit atual | Conteúdo |
|:--|:--|:--|
| `281db79` | `c426c2f` | V1/V2/V3 + script de benchmark de variantes |
| `2735c67` | `4032e1a` | + V4 (redução manual em paralelo) |
| `5462025` | `51489f7` | + `omp simd` e job de flags |
| `d26cb8f` | `1f362fd` | + `-msve-vector-bits=512` no Makefile |
| `f1beb82` | `4941570` | último commit com as variantes V1–V4 |
| `7a41ef0` | `fc49209` | código final (só V1) |

| Pasta | Job | Conteúdo |
|:--|:--|:--|
| `variants_2251685/` | 2251685 | V1 vs V2, 1..48 threads, 5 repetições |
| `v1_vs_v4/` | — | V1 vs V4, 1..48 threads, 5 repetições |
| `flags_2251910/` | 2251910 | flags/vetorização (simd, SVE 512, a64fx, ...) |
| `final_v1_v4_sve/` | — | V1 vs V4 com simd + SVE 512, 1..48 threads, 5 repetições |
| `cuda_2385346/` | 2385346 | CUDA, teste curto: V1–V4 e 4 tamanhos de bloco, N = 5000, 1 repetição |
| `cuda_2385372/` | 2385372 | CUDA, campanha completa: 6 valores de N, 5 repetições (ver `docs/cuda.md`) |
| `cuda_2385487/` | 2385487 | CUDA com N de 2000 a 5000, 5 repetições |
| `omp_2385488/` | 2385488 | OpenMP da fase 1, 48 threads, N de 2000 a 5000, 5 repetições |
| `diag_2386384/` | 2386384 | Diagnóstico da anomalia do OpenMP com N = 4000 (ver `docs/cuda.md`) |
| `diag_2386465/` | 2386465 | Confirmação da causa: `r[]` deslocado no programa real (`pos.csv`) e cópia no heap a várias distâncias (`fino.csv`) |
