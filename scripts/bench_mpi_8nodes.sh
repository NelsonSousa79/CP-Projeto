#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:30:00
#SBATCH --nodes=8
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=48
#SBATCH --output=bench_mpi_8n_%j.out
#SBATCH --error=bench_mpi_8n_%j.err

# Completa a campanha MPI M1 na Deucalion:
#   - 2 nós, N=40000 (completa a tabela de escalabilidade forte)
#   - 8 nós, N=5000, 10000, 20000, 40000 (escalabilidade forte)
#   - 8 nós, N=14142 (escalabilidade fraca: N ~ sqrt(p))

set -euo pipefail

echo "=========================================="
echo "Benchmark MPI M1 (8 nós) - Job $SLURM_JOB_ID"
echo "Nós: $SLURM_JOB_NODELIST"
echo "Data: $(date)"
echo "=========================================="

ml purge
ml GCC/15.2.0 OpenMPI/5.0.10-GCC-15.2.0

ROOT_DIR="${SLURM_SUBMIT_DIR:-$(pwd)}"
APP_DIR="$ROOT_DIR/pg64010_pg63948"
CSV_FILE="$ROOT_DIR/benchmarks/fase2_mpi_v2.csv"
BRK_FILE="$ROOT_DIR/benchmarks/fase2_mpi_v2_breakdown.csv"
COMMIT=$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo "unknown")
REPS=5
ERRORS=0

# v2: t_total inclui o MPI_Init e todas as repetições são validadas
mkdir -p "$(dirname "$CSV_FILE")"
[ -f "$CSV_FILE" ] || echo "versao,maquina,N,nos,processos,threads,rep,t_total,t_ciclo,commit,validacao" > "$CSV_FILE"
[ -f "$BRK_FILE" ] || echo "versao,maquina,N,nos,processos,threads,rep,t_total,t_ciclo,calc_s,comm_s,init_s,merge_s,integ_s,commit,validacao" > "$BRK_FILE"

cd "$APP_DIR"
mpicxx -O3 -march=native -fopenmp -msve-vector-bits=512 src/MD_mpi.cpp -lm -o md_mpi

export OMP_NUM_THREADS=48
export OMP_PROC_BIND=close
export OMP_PLACES=cores

ref_dir_for_n() {
    local n="$1"
    if [ "$n" = "5000" ]; then
        echo "$ROOT_DIR/baseline_seq"
    else
        echo "$ROOT_DIR/refs/N_${n}"
    fi
}

run_case() {
    local versao="$1" N="$2" nodes="$3"
    local ref
    ref=$(ref_dir_for_n "$N")

    echo ">>> [$versao] N=$N | nos=$nodes | procs=$nodes | threads=48 ($REPS reps)"
    for rep in $(seq 1 "$REPS"); do
        local out val=""
        rm -f cp_output.txt cp_average.txt cp_traj.xyz
        out=$(srun --nodes="$nodes" --ntasks="$nodes" --ntasks-per-node=1 --cpus-per-task=48 \
              ./md_mpi "$N" < inputdata.txt) || val="FALHA"
        local tline bline t_total t_ciclo calc_s comm_s init_s merge_s integ_s
        tline=$(echo "$out" | grep "^[[:space:]]*TIMING " | tail -n 1 || true)
        bline=$(echo "$out" | grep "^[[:space:]]*MPI_BREAKDOWN " | tail -n 1 || true)
        t_total=$(echo "$tline" | sed -n 's/.*total_s=\([^ ]*\).*/\1/p')
        t_ciclo=$(echo "$tline" | sed -n 's/.*loop_s=\([^ ]*\).*/\1/p')
        calc_s=$(echo "$bline" | sed -n 's/.*calc_s=\([^ ]*\).*/\1/p')
        comm_s=$(echo "$bline" | sed -n 's/.*comm_s=\([^ ]*\).*/\1/p')
        init_s=$(echo "$bline" | sed -n 's/.*init_s=\([^ ]*\).*/\1/p')
        merge_s=$(echo "$bline" | sed -n 's/.*merge_s=\([^ ]*\).*/\1/p')
        integ_s=$(echo "$bline" | sed -n 's/.*integ_s=\([^ ]*\).*/\1/p')

        # Cada repetição é validada com a sua própria saída
        if [ -z "$val" ]; then
            if [ ! -d "$ref" ]; then
                val="NOREF"
            elif python3 "$ROOT_DIR/scripts/validate.py" "$ref" "$APP_DIR" > /dev/null 2>&1; then
                val="OK"
            else
                val="FALHA"
            fi
        fi
        [ "$val" = "OK" ] || ERRORS=$((ERRORS + 1))

        echo "    rep $rep/$REPS: total=${t_total:-NA}s loop=${t_ciclo:-NA}s calc=${calc_s:-NA}s comm=${comm_s:-NA}s val=$val"
        echo "${versao},deucalion_arm,${N},${nodes},${nodes},48,${rep},${t_total:-NA},${t_ciclo:-NA},${COMMIT},${val}" >> "$CSV_FILE"
        echo "${versao},deucalion_arm,${N},${nodes},${nodes},48,${rep},${t_total:-NA},${t_ciclo:-NA},${calc_s:-NA},${comm_s:-NA},${init_s:-NA},${merge_s:-NA},${integ_s:-NA},${COMMIT},${val}" >> "$BRK_FILE"
    done
}

# Completar 2 nós com N=40000
run_case "mpi_m1" 40000 2

# Escalabilidade forte 8 nós
for N in 5000 10000 20000 40000; do
    run_case "mpi_m1" "$N" 8
done

# Escalabilidade fraca 8 nós (N ~ sqrt(8) * 5000 = 14142)
run_case "mpi_m1_weak" 14142 8

echo "=========================================="
echo "Benchmark 8 nós concluído!"
echo "CSV: $CSV_FILE"
echo "Breakdown: $BRK_FILE"
echo "Execuções sem validação OK: $ERRORS"
echo "=========================================="
[ "$ERRORS" -eq 0 ]
