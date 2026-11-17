#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:15:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --output=run_%j.out
#SBATCH --error=run_%j.err

echo "=========================================="
echo "Data: $(date)"
echo "Nó de Execução: $(hostname)"
echo "CPUs atribuídos: $SLURM_CPUS_PER_TASK"
echo "=========================================="

# Carregar ambiente de compilação GCC 15.2.0 no nó ARM
ml purge
ml GCC/15.2.0

# Compilar garantindo otimização nativa (-march=native no nó A64FX)
make clean
make md

# Executar simulação
make run

echo "Execução concluída com sucesso em $(date)."
