#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:15:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --job-name=diag_omp
#SBATCH --output=diag_omp_%j.out
#SBATCH --error=diag_omp_%j.err
#
# Diagnóstico da anomalia do OpenMP com N = 4000 (ver profiling/diag_reducao.cpp).
# Submeter a partir da raiz do repositório: sbatch scripts/diag_omp_arm.sh

set -eu
REPO="${SLURM_SUBMIT_DIR:-$(pwd)}"
WORK="$REPO/benchmarks/diag_${SLURM_JOB_ID:-local}"

ml purge
ml GCC/15.2.0
export OMP_NUM_THREADS=48 OMP_PROC_BIND=close OMP_PLACES=cores

SVE=""
[ "$(uname -m)" = aarch64 ] && SVE="-msve-vector-bits=512"

mkdir -p "$WORK/build"
g++ -O3 -march=native -fopenmp $SVE "$REPO/profiling/diag_reducao.cpp" -lm -o "$WORK/build/diag"
"$WORK/build/diag" "${REPS:-3}" > "$WORK/diag.csv"
echo "Concluído em $(date): $(($(wc -l < "$WORK/diag.csv") - 1)) medições em $WORK/diag.csv"
