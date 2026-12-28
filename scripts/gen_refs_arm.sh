#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 01:00:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --output=gen_refs_%j.out
#SBATCH --error=gen_refs_%j.err

# Gera ficheiros de referência (cp_average.txt e cp_output.txt) para N > 5000
# usando a versão OpenMP da Fase 1, e regista tempos no formato único de CSV.

set -euo pipefail

ml purge
ml GCC/15.2.0

ROOT_DIR="${SLURM_SUBMIT_DIR:-$(pwd)}"
APP_DIR="$ROOT_DIR/pg64010_pg63948"
REFS_DIR="$ROOT_DIR/refs"
CSV_FILE="$ROOT_DIR/benchmarks/fase2_refs.csv"

NODE=$(hostname -s)
COMMIT=$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo "unknown")

mkdir -p "$REFS_DIR" "$(dirname "$CSV_FILE")"
if [ ! -f "$CSV_FILE" ]; then
    echo "versao,maquina,N,nos,processos,threads,rep,t_total,t_ciclo,commit,validacao" > "$CSV_FILE"
fi

cd "$APP_DIR"
make clean
make md

export OMP_NUM_THREADS=48
export OMP_PROC_BIND=close
export OMP_PLACES=cores

# Tamanhos necessários para escalabilidade forte e fraca
N_LIST=(7071 10000 14142 20000 40000)

for N in "${N_LIST[@]}"; do
    OUT_DIR="$REFS_DIR/N_${N}"
    mkdir -p "$OUT_DIR"
    echo ">>> A gerar referência para N=${N}..."
    RUN_OUT=$(./md "$N" < inputdata.txt)
    echo "$RUN_OUT" | tail -n 20

    # Extrair linha TIMING N=... total_s=... loop_s=... (pode ter espaços à esquerda)
    TIMING_LINE=$(echo "$RUN_OUT" | grep "^[[:space:]]*TIMING " | tail -n 1 || true)
    T_TOTAL=$(echo "$TIMING_LINE" | sed -n 's/.*total_s=\([^ ]*\).*/\1/p')
    T_CICLO=$(echo "$TIMING_LINE" | sed -n 's/.*loop_s=\([^ ]*\).*/\1/p')

    cp cp_average.txt cp_output.txt "$OUT_DIR/"
    echo "omp_f1,${NODE},${N},1,1,48,1,${T_TOTAL:-NA},${T_CICLO:-NA},${COMMIT},REF" >> "$CSV_FILE"
    echo "    Guardado em $OUT_DIR (total=${T_TOTAL:-NA}s, loop=${T_CICLO:-NA}s)"
done

echo "Concluído! Referências em $REFS_DIR e tempos em $CSV_FILE"
