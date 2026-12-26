#!/bin/bash
# Uso, na raiz do projeto: sbatch -A <conta terminada em g> scripts/job_gpu.sh [N]
#SBATCH -p dev-a100-40
#SBATCH -t 00:10:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --gpus=1
#SBATCH --cpus-per-task=32
#SBATCH --output=gpu_%j.out
#SBATCH --error=gpu_%j.err

set -e
N="${1:-5000}"

ml purge
ml CUDA/11.8.0

echo "Data: $(date) | Nó: $(hostname) | N = $N"
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv
nvcc --version | tail -n 2

cd pg64010_pg63948
make clean
make md_cuda
./md_cuda "$N" < inputdata.txt

# A baseline só existe para N = 5000. O validate.py não verifica o número de passos.
if [ "$N" -eq 5000 ]; then
    cd ..
    LINHAS=$(wc -l < pg64010_pg63948/cp_output.txt)
    echo "Linhas em cp_output.txt: $LINHAS (esperado: 202)"
    [ "$LINHAS" -eq 202 ]
    python3 scripts/validate.py baseline_seq pg64010_pg63948
fi
