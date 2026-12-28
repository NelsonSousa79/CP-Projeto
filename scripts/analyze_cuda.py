#!/usr/bin/env python3
"""Análise da campanha CUDA (bench_cuda.sh full).

Uso: python3 scripts/analyze_cuda.py [pasta da campanha] [csv MPI]
Por omissão: benchmarks/cuda_2385372 e benchmarks/fase2_mpi.csv (ramo f2/mpi).
Usa medianas e só execuções validadas. Sem o CSV do MPI, salta a comparação com o ARM.
"""
import csv
import math
import os
import statistics
import sys
from collections import defaultdict

DIR = sys.argv[1] if len(sys.argv) > 1 else "benchmarks/cuda_2385372"
MPI = sys.argv[2] if len(sys.argv) > 2 else "benchmarks/fase2_mpi.csv"
SM = 108  # multiprocessadores da A100


def load(path, key, fields):
    data = defaultdict(list)
    skipped = 0
    with open(path) as f:
        for row in csv.DictReader(f):
            if row["validacao"] not in ("OK", "NV"):
                skipped += 1
                continue
            data[key(row)].append([float(row[c]) for c in fields])
    print(f"{path}: {sum(map(len, data.values()))} execuções, {skipped} excluídas")
    return {k: [statistics.median(col) for col in zip(*v)] for k, v in data.items()}


gpu = load(f"{DIR}/results.csv", lambda r: (r["versao"], int(r["N"])), ("t_ciclo", "t_total"))
phases = load(f"{DIR}/phases.csv", lambda r: (r["versao"], int(r["N"])),
              ("t_contexto", "t_forcas", "t_integracao", "t_reducao", "t_ciclo"))
Ns = sorted({n for _, n in gpu})
versions = sorted({v for v, _ in gpu})

print("\n=== Ciclo (s) por versão e N ===")
print(f"{'':14}" + "".join(f"{n:>9}" for n in Ns))
for v in versions:
    print(f"{v:14}" + "".join(f"{gpu[v, n][0]:9.3f}" if (v, n) in gpu else f"{'-':>9}" for n in Ns))

print("\n=== Fases (s) ===")
for (v, n), (ctx, force, integ, red, loop) in sorted(phases.items(), key=lambda x: (x[0][1], x[0][0])):
    print(f"N={n:<6} {v}: contexto={ctx:.3f} forças={force:.3f} ({100 * force / loop:.0f}% do ciclo) "
          f"integração={integ:.4f} redução={red:.4f}")

print(f"\n=== V4: ocupação dos {SM} multiprocessadores ===")
print("threads/SM  bloco       N  blocos  us de ciclo por átomo")
rows = []
for v, n in gpu:
    if v.startswith("cuda_v4_b"):
        bs = int(v.split("_b")[1])
        blocks = math.ceil(n / bs)
        rows.append((math.ceil(blocks / SM) * bs, bs, n, blocks, 1e6 * gpu[v, n][0] / n))
for r in sorted(rows):
    print("{:10d} {:6d} {:7d} {:7d}  {:.1f}".format(*r))

if not os.path.exists(MPI):
    print(f"\n{MPI} não existe: sem comparação com o ARM")
    sys.exit()

print()
arm = load(MPI, lambda r: (r["versao"], int(r["nos"]), int(r["threads"]), int(r["N"])), ("t_ciclo", "t_total"))
print("\n=== GPU (V4, bloco 128) contra ARM (M1, 48 threads por nó): ciclo ===")
for n in Ns:
    g = gpu.get(("cuda_v4_b128", n))
    a1, a8 = (arm.get(("mpi_m1", p, 48, n)) for p in (1, 8))
    if g and a1 and a8:
        print(f"N={n:<6} GPU={g[0]:.3f}s 1 nó={a1[0]:.3f}s ({a1[0] / g[0]:.1f}x) 8 nós={a8[0]:.3f}s ({a8[0] / g[0]:.2f}x)")
