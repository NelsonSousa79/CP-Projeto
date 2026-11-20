#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:15:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --exclusive
#SBATCH --job-name=md_variants
#SBATCH --output=bench_variants_%j.out
#SBATCH --error=bench_variants_%j.err
#
# Benchmark das variantes do kernel (E2): V1 triangular+redução, V2 ciclo completo,
# V3 blocos por rondas. Compila no nó ARM (o login é x86: -march=native lá não serve).
#
# Submeter a partir da RAIZ do repositório, dentro de /projects (não da /home):
#   sbatch scripts/bench_variants_arm.sh quick                 # teste curto (~minutos)
#   sbatch -t 01:00:00 scripts/bench_variants_arm.sh full      # campanha completa
#
# Modos:
#   quick : 1 repetição, threads {1, 48}          -> confirma correção e estima tempos
#   full  : 5 repetições, threads {1..48}         -> dados para speedup/eficiência
#
# Cada variante é compilada na sua própria pasta (benchmarks/variants_<jobid>/vN),
# por isso os binários e os ficheiros de saída nunca se misturam.

MODE=${1:-quick}
# NOTA: desde a limpeza final o MD.cpp só tem a V1 (MD_VARIANT foi removido).
# Para voltar a medir V2/V3/V4 é preciso um commit anterior (ex.: git checkout 4941570).
VARIANTS=${VARIANTS:-"1"}

if [ "$MODE" = "full" ]; then
    THREADS_LIST=(1 2 4 8 12 16 24 32 48)
    REPS=5
else
    THREADS_LIST=(1 48)
    REPS=1
fi
# Permite substituir pela variável THREADS (ex.: THREADS="1 4" para um teste local)
[ -n "$THREADS" ] && THREADS_LIST=($THREADS)

REPO="${SLURM_SUBMIT_DIR:-$(pwd)}"
SRC_DIR="$REPO/pg64010_pg63948"
BASE_DIR="$REPO/baseline_seq"
VALIDATE="$REPO/scripts/validate.py"
WORK="$REPO/benchmarks/variants_${SLURM_JOB_ID:-local}"
CSV="$WORK/results_${MODE}.csv"

if [ ! -f "$SRC_DIR/src/MD.cpp" ]; then
    echo "ERRO: não encontrei $SRC_DIR/src/MD.cpp — submete a partir da raiz do repositório."
    exit 1
fi

ml purge
ml GCC/15.2.0

# Afinidade: uma thread por núcleo, threads consecutivas em núcleos vizinhos
export OMP_PROC_BIND=close
export OMP_PLACES=cores

echo "=========================================="
echo " Benchmark de variantes (modo: $MODE)"
echo " Nó:      $(hostname)"
echo " Data:    $(date)"
echo " Commit:  $(git -C "$REPO" rev-parse --short HEAD 2>/dev/null) $(git -C "$REPO" diff --quiet 2>/dev/null || echo '(com alterações locais)')"
echo " GCC:     $(gcc --version | head -1)"
echo " Threads: ${THREADS_LIST[*]} | Repetições: $REPS | Variantes: $VARIANTS"
echo " Pasta:   $WORK"
echo "=========================================="

mkdir -p "$WORK"
COMMIT=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo unknown)
echo "commit,node,variant,threads,rep,time_s,validation" > "$CSV"

# 1) Compilar cada variante na sua pasta
for V in $VARIANTS; do
    D="$WORK/v$V"
    mkdir -p "$D"
    cp -r "$SRC_DIR/src" "$SRC_DIR/Makefile" "$SRC_DIR/inputdata.txt" "$D/"
    ( cd "$D" && make md VARIANT=$V > build.log 2>&1 ) || { echo "ERRO a compilar V$V:"; cat "$D/build.log"; exit 1; }
    echo "V$V compilada: $(grep -E '^gcc' "$D/build.log")"
done

# 2) Executar: repetição -> threads -> variante (intercalado, para que variações
#    do nó ao longo do tempo afetem todas as variantes por igual)
for r in $(seq 1 $REPS); do
    for t in "${THREADS_LIST[@]}"; do
        for V in $VARIANTS; do
            D="$WORK/v$V"
            cd "$D"
            rm -f cp_output.txt cp_average.txt cp_traj.xyz
            START=$(date +%s.%N)
            OMP_NUM_THREADS=$t ./md < inputdata.txt > /dev/null 2>&1
            STATUS=$?
            END=$(date +%s.%N)
            ELAPSED=$(awk -v s="$START" -v e="$END" 'BEGIN{printf "%.4f", e-s}')

            if [ $STATUS -ne 0 ]; then
                VAL="RUN_FAIL($STATUS)"
            elif command -v python3 > /dev/null; then
                if python3 "$VALIDATE" "$BASE_DIR" "$D" | grep -q "APROVADA"; then VAL=OK; else VAL=FAIL; fi
            else
                VAL=NO_PYTHON
            fi
            rm -f cp_traj.xyz

            echo "$COMMIT,$(hostname),$V,$t,$r,$ELAPSED,$VAL" >> "$CSV"
            printf "  [rep %d | V%s | %2d threads] %8.3f s  %s\n" "$r" "$V" "$t" "$ELAPSED" "$VAL"
        done
    done
done

echo "=========================================="
echo " Concluído em $(date)"
echo " Resultados: $CSV"
echo "=========================================="
