#!/usr/bin/env python3
"""Análise e gráficos da Fase 2 (MPI + OpenMP).

Uso: python3 scripts/analyze_mpi.py [breakdown.csv]
Sem argumento usa a campanha v2 (fase2_mpi_v2_breakdown.csv), se existir, senão a primeira.
Validação: OK = saída verificada; NV = não verificada (repetições 2 a 5 da primeira campanha).
"""
import csv
import os
import statistics
import sys
from collections import defaultdict

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

CSV_V1 = "benchmarks/fase2_mpi_breakdown.csv"
CSV_V2 = "benchmarks/fase2_mpi_v2_breakdown.csv"
CSV_PATH = sys.argv[1] if len(sys.argv) > 1 else (CSV_V2 if os.path.exists(CSV_V2) else CSV_V1)
OUT_DIR = "relatorio/figuras_f2"
os.makedirs(OUT_DIR, exist_ok=True)

groups = defaultdict(list)
n_nv = 0
with open(CSV_PATH, "r") as f:
    for row in csv.DictReader(f):
        if row["validacao"] not in ("OK", "NV"):
            continue
        n_nv += row["validacao"] == "NV"
        key = (row["versao"], int(row["N"]), int(row["nos"]), int(row["processos"]), int(row["threads"]))
        groups[key].append({
            "loop": float(row["t_ciclo"]),
            "total": float(row["t_total"]),
            "calc": float(row["calc_s"]),
            "comm": float(row["comm_s"]),
            # Só existem na campanha v2, e merge/integ só na M1
            "extra": {k: float(row[k]) for k in ("init_s", "merge_s", "integ_s")
                      if row.get(k) not in (None, "", "NA")},
        })
print(f"Dados: {CSV_PATH}")
if n_nv:
    print(f"AVISO: {n_nv} execuções não foram validadas individualmente (NV)")
print()

def stats(key):
    vals = groups.get(key, [])
    if not vals:
        return None
    return {
        "loop_med": statistics.median(v["loop"] for v in vals),
        "loop_mean": statistics.mean(v["loop"] for v in vals),
        "calc_med": statistics.median(v["calc"] for v in vals),
        "comm_med": statistics.median(v["comm"] for v in vals),
        "n": len(vals),
    }

# 1) Escalabilidade forte M1 (1, 2, 4, 8 nós x 48 threads)
print("=== ESCALABILIDADE FORTE M1 (mediana de loop_s, calc_s, comm_s) ===")
Ns = [5000, 10000, 20000, 40000]
nodes_list = [1, 2, 4, 8]

plt.figure(figsize=(6.4, 3.8))
for N in Ns:
    t1 = stats(("mpi_m1", N, 1, 1, 48))
    if not t1:
        continue
    xs, ys = [], []
    print(f"\nN = {N}:")
    for nd in nodes_list:
        s = stats(("mpi_m1", N, nd, nd, 48))
        if not s:
            continue
        sp = t1["loop_med"] / s["loop_med"]
        ef = 100.0 * sp / nd
        kf = ((1.0 / sp) - (1.0 / nd)) / (1.0 - (1.0 / nd)) if nd > 1 else 0.0
        xs.append(nd)
        ys.append(sp)
        print(f"  nos={nd} ({nd*48:3d} cores) | loop={s['loop_med']:.4f}s | calc={s['calc_med']:.4f}s | comm={s['comm_med']:.4f}s | S={sp:.2f}x | E={ef:.1f}% | KF={kf:.4f}")
    plt.plot(xs, ys, "o-", linewidth=1.8, markersize=5, label=f"N={N}")

plt.plot(nodes_list, nodes_list, "k--", alpha=0.6, label="Ideal")
plt.xticks(nodes_list)
plt.xlabel("Número de nós ARM (48 cores/nó)")
plt.ylabel("Speedup face a 1 nó")
plt.title("Escalabilidade Forte MPI M1 (loop_s)")
plt.grid(True, linestyle=":", alpha=0.6)
plt.legend()
plt.tight_layout()
plt.savefig(os.path.join(OUT_DIR, "mpi_forte.png"), dpi=300)
plt.close()

# 1b) Porque é que não escala: calc = A/p + B, ajustado por mínimos quadrados relativos.
# calc_s e comm_s incluem o cálculo inicial, fora do ciclo: 202 chamadas contra 201 passos.
print("\n=== O QUE NÃO ESCALA NA M1 (calc = A/p + B; resto = loop - calc - comm) ===")
for N in Ns:
    pts = [(nd, stats(("mpi_m1", N, nd, nd, 48))) for nd in nodes_list]
    pts = [(nd, s) for nd, s in pts if s]
    if len(pts) < 3:
        continue
    w = [1.0 / s["calc_med"] ** 2 for _, s in pts]
    mx = sum(wi / nd for wi, (nd, _) in zip(w, pts)) / sum(w)
    my = sum(wi * s["calc_med"] for wi, (_, s) in zip(w, pts)) / sum(w)
    A = (sum(wi * (1.0 / nd - mx) * (s["calc_med"] - my) for wi, (nd, s) in zip(w, pts))
         / sum(wi * (1.0 / nd - mx) ** 2 for wi, (nd, _) in zip(w, pts)))
    B = my - A * mx
    err = max(abs(A / nd + B - s["calc_med"]) / s["calc_med"] for nd, s in pts)
    print(f"\nN = {N}: A={A:.3f}s B={B:.3f}s (erro máx. {100 * err:.1f}%)")
    for nd, s in pts:
        rest = s["loop_med"] - (s["calc_med"] + s["comm_med"]) * 201 / 202
        line = f"  nos={nd} | comm={s['comm_med']:.3f}s | resto={rest:.3f}s ({100 * rest / s['loop_med']:.0f}% do ciclo)"
        runs = groups[("mpi_m1", N, nd, nd, 48)]
        for k in ("init_s", "merge_s", "integ_s"):
            vals = [v["extra"][k] for v in runs if k in v["extra"]]
            if vals:
                line += f" | {k[:-2]}={statistics.median(vals):.3f}s"
        print(line)

# 2) Escalabilidade fraca M1
print("\n=== ESCALABILIDADE FRACA M1 (N ~ sqrt(p)) ===")
weak_cases = [(1, 5000, "mpi_m1"), (2, 7071, "mpi_m1_weak"), (4, 10000, "mpi_m1_weak"), (8, 14142, "mpi_m1_weak")]
wx, w_calc, w_comm, w_loop, w_labels = [], [], [], [], []
for nd, N, ver in weak_cases:
    s = stats((ver, N, nd, nd, 48))
    if not s:
        continue
    wx.append(nd)
    w_calc.append(s["calc_med"])
    w_comm.append(s["comm_med"])
    w_loop.append(s["loop_med"])
    w_labels.append(f"{nd} nós\nN={N}")
    print(f"  nos={nd} N={N:5d} | loop={s['loop_med']:.4f}s | calc={s['calc_med']:.4f}s | comm={s['comm_med']:.4f}s")

if wx:
    plt.figure(figsize=(6.0, 3.6))
    plt.bar(range(len(wx)), w_calc, label="Cálculo (calc_s)", color="#2b6cb0")
    plt.bar(range(len(wx)), w_comm, bottom=w_calc, label="Comunicação (comm_s)", color="#e53e3e")
    plt.xticks(range(len(wx)), w_labels)
    plt.ylabel("Tempo mediano (s)")
    plt.title("Escalabilidade Fraca MPI M1 (trabalho por nó constante)")
    plt.grid(True, axis="y", linestyle=":", alpha=0.6)
    plt.legend()
    plt.tight_layout()
    plt.savefig(os.path.join(OUT_DIR, "mpi_fraca.png"), dpi=300)
    plt.close()

# 3) M1 vs M2 (2 nós)
print("\n=== M1 vs M2 (2 nós x 48 threads) ===")
m_Ns = [5000, 10000, 20000]
m1_vals, m2_vals = [], []
for N in m_Ns:
    s1 = stats(("mpi_m1", N, 2, 2, 48))
    s2 = stats(("mpi_m2", N, 2, 2, 48))
    if s1 and s2:
        m1_vals.append(s1["loop_med"])
        m2_vals.append(s2["loop_med"])
        print(f"  N={N:5d} | M1={s1['loop_med']:.4f}s (comm={s1['comm_med']:.4f}s) | M2={s2['loop_med']:.4f}s (comm={s2['comm_med']:.4f}s) | razão M2/M1={s2['loop_med']/s1['loop_med']:.2f}x")

if m1_vals:
    x = list(range(len(m_Ns)))
    w = 0.35
    plt.figure(figsize=(6.0, 3.6))
    plt.bar([i - w/2 for i in x], m1_vals, width=w, label="M1 (triangular + Allreduce)", color="#2f855a")
    plt.bar([i + w/2 for i in x], m2_vals, width=w, label="M2 (completo + Allgatherv)", color="#dd6b20")
    plt.xticks(x, [f"N={N}" for N in m_Ns])
    plt.ylabel("Tempo mediano loop_s (s)")
    plt.title("M1 vs M2 em 2 nós ARM (96 cores)")
    plt.grid(True, axis="y", linestyle=":", alpha=0.6)
    plt.legend()
    plt.tight_layout()
    plt.savefig(os.path.join(OUT_DIR, "mpi_m1_vs_m2.png"), dpi=300)
    plt.close()

# 4) Híbrido (1 nó: 1x48 vs 4x12)
print("\n=== HÍBRIDO 1 NÓ: 1x48 vs 4x12 (1 proc/CMG) ===")
h1_vals, h4_vals = [], []
for N in Ns:
    s1 = stats(("mpi_m1", N, 1, 1, 48))
    s4 = stats(("mpi_m1", N, 1, 4, 12))
    if s1 and s4:
        h1_vals.append(s1["loop_med"])
        h4_vals.append(s4["loop_med"])
        print(f"  N={N:5d} | 1x48={s1['loop_med']:.4f}s (comm={s1['comm_med']:.4f}s) | 4x12={s4['loop_med']:.4f}s (comm={s4['comm_med']:.4f}s)")

if h1_vals:
    x = list(range(len(Ns)))
    w = 0.35
    plt.figure(figsize=(6.2, 3.6))
    plt.bar([i - w/2 for i in x], h1_vals, width=w, label="1 proc × 48 threads", color="#3182ce")
    plt.bar([i + w/2 for i in x], h4_vals, width=w, label="4 procs × 12 threads (1/CMG)", color="#805ad5")
    plt.xticks(x, [f"N={N}" for N in Ns])
    plt.ylabel("Tempo mediano loop_s (s)")
    plt.title("Configuração Híbrida em 1 nó A64FX")
    plt.grid(True, axis="y", linestyle=":", alpha=0.6)
    plt.legend()
    plt.tight_layout()
    plt.savefig(os.path.join(OUT_DIR, "mpi_hibrido.png"), dpi=300)
    plt.close()

print(f"\nGráficos guardados em {OUT_DIR}/")
