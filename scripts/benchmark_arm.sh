#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 02:00:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --output=bench_%j.out
#SBATCH --error=bench_%j.err

echo "=========================================="
echo "Início de Benchmark de Escalabilidade"
echo "Nó: $(hostname)"
echo "Data: $(date)"
echo "=========================================="

ml purge
ml GCC/15.2.0

make clean
make md

# Afinidade de threads recomendada para A64FX (distribuição limpa entre os 48 núcleos)
export OMP_PROC_BIND=close
export OMP_PLACES=cores

OUTPUT_DIR="benchmarks"
mkdir -p "$OUTPUT_DIR"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
CSV_FILE="$OUTPUT_DIR/scalability_${TIMESTAMP}.csv"

echo "threads,run,real_time_sec" > "$CSV_FILE"

# Lista de threads para avaliar escalabilidade forte
THREADS_LIST=(1 2 4 8 12 16 24 32 48)
REPS=5

for t in "${THREADS_LIST[@]}"; do
    export OMP_NUM_THREADS=$t
    echo ">>> Testando com OMP_NUM_THREADS=$t ($REPS repetições)..."
    for r in $(seq 1 $REPS); do
        START=$(date +%s.%N)
        ./md < inputdata.txt > /dev/null 2>&1
        STATUS=$?
        END=$(date +%s.%N)
        
        if [ $STATUS -ne 0 ]; then
            echo "ERRO: Execução falhou com código $STATUS para threads=$t, run=$r"
            continue
        fi

        ELAPSED=$(python3 -c "print(f'{$END - $START:.4f}')")
        echo "$t,$r,$ELAPSED" >> "$CSV_FILE"
        echo "  [Threads $t | Run $r/$REPS] Tempo: ${ELAPSED}s"
    done
done

echo "=========================================="
echo "Benchmark concluído com sucesso!"
echo "Resultados gravados em: $CSV_FILE"
echo "=========================================="
