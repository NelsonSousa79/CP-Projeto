#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:30:00
#SBATCH --nodes=2
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=48
#SBATCH --output=test_mpi_m1_%j.out
#SBATCH --error=test_mpi_m1_%j.err

# Compila e valida a versão M1 (src/MD_mpi.cpp) em 2 nós ARM da Deucalion.
# Executa N=5000 (valida contra baseline_seq) e N=10000 (valida contra refs/N_10000).

set -euo pipefail

echo "=========================================="
echo "Teste MPI M1 - Job $SLURM_JOB_ID"
echo "Nós: $SLURM_JOB_NODELIST"
echo "Data: $(date)"
echo "=========================================="

ml purge
ml GCC/15.2.0 OpenMPI/5.0.10-GCC-15.2.0

ROOT_DIR="${SLURM_SUBMIT_DIR:-$(pwd)}"
APP_DIR="$ROOT_DIR/pg64010_pg63948"

cd "$APP_DIR"

echo ">>> Compilador: $(mpicxx --version | head -n 1)"
echo ">>> Compilando src/MD_mpi.cpp..."
mpicxx -O3 -march=native -fopenmp -msve-vector-bits=512 src/MD_mpi.cpp -lm -o md_mpi

export OMP_NUM_THREADS=48
export OMP_PROC_BIND=close
export OMP_PLACES=cores

# Garantir que srun usa o binding correto por nó
echo ""
echo ">>> [1/2] Executando M1: 2 nós x 1 proc x 48 threads | N=5000"
srun --nodes=2 --ntasks=2 --cpus-per-task=48 ./md_mpi 5000 < inputdata.txt | grep -E "TIMING|MPI_BREAKDOWN|AVERAGE|NUMBER OF"
echo ">>> Validando N=5000 contra baseline_seq..."
python3 "$ROOT_DIR/scripts/validate.py" "$ROOT_DIR/baseline_seq" "$APP_DIR"

if [ -d "$ROOT_DIR/refs/N_10000" ]; then
    echo ""
    echo ">>> [2/2] Executando M1: 2 nós x 1 proc x 48 threads | N=10000"
    srun --nodes=2 --ntasks=2 --cpus-per-task=48 ./md_mpi 10000 < inputdata.txt | grep -E "TIMING|MPI_BREAKDOWN|AVERAGE|NUMBER OF"
    echo ">>> Validando N=10000 contra refs/N_10000..."
    python3 "$ROOT_DIR/scripts/validate.py" "$ROOT_DIR/refs/N_10000" "$APP_DIR"
else
    echo ""
    echo "AVISO: $ROOT_DIR/refs/N_10000 não encontrado; saltada validação N=10000."
fi

echo ""
echo "=========================================="
echo "Teste MPI M1 concluído com sucesso!"
echo "=========================================="
