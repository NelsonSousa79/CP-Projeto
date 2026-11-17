#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:30:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --output=profile_%j.out
#SBATCH --error=profile_%j.err

echo "=========================================="
echo "Profiling com perf no nó ARM"
echo "Nó: $(hostname)"
echo "Data: $(date)"
echo "=========================================="

ml purge
ml GCC/15.2.0

# Compilar com flags de profiling (-g -fno-omit-frame-pointer)
make clean
make prof

# Correr perf record na versão md_prof
echo "A gravar perf.data..."
perf record -F 99 -g -- ./md_prof < inputdata.txt

echo "A gerar relatório de hotspots (perf_report.txt)..."
perf report --stdio --sort comm,dso,symbol > perf_report.txt

echo "Top 30 funções mais pesadas:"
grep -A 35 "Overhead" perf_report.txt | head -n 35

echo "Profiling concluído! Consulta perf_report.txt para os detalhes."
