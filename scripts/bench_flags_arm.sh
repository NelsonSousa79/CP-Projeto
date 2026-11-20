#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:25:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --exclusive
#SBATCH --job-name=md_flags
#SBATCH --output=bench_flags_%j.out
#SBATCH --error=bench_flags_%j.err
#
# Investigação do custo por par no A64FX (E2): vetorização (omp simd), divisão e
# flags de compilação. Cada configuração é compilada na sua pasta, com:
#   - relatório de vetorização do GCC para o kernel  (vec_report.txt)
#   - contagem de instruções relevantes no binário   (fdiv, fadda, frecpe, SVE, ...)
# e depois executada com 1 thread (custo por par) e 48 threads (tempo final),
# validando cada execução contra baseline_seq/.
#
# Submeter a partir da RAIZ do repositório, dentro de /projects:
#   sbatch scripts/bench_flags_arm.sh
#   REPS48=5 sbatch -t 00:40:00 scripts/bench_flags_arm.sh     # mais repetições

# NOTA: usa as macros MD_VARIANT/MD_SIMD, removidas na limpeza final do MD.cpp.
# Para repetir esta investigação é preciso um commit anterior (ex.: git checkout 4941570).
REPS48=${REPS48:-3}

REPO="${SLURM_SUBMIT_DIR:-$(pwd)}"
SRC="$REPO/pg64010_pg63948/src/MD.cpp"
INPUT="$REPO/pg64010_pg63948/inputdata.txt"
BASE_DIR="$REPO/baseline_seq"
VALIDATE="$REPO/scripts/validate.py"
WORK="$REPO/benchmarks/flags_${SLURM_JOB_ID:-local}"
CSV="$WORK/results.csv"

[ -f "$SRC" ] || { echo "ERRO: $SRC não existe — submete a partir da raiz do repositório."; exit 1; }

ml purge
ml GCC/15.2.0
export OMP_PROC_BIND=close
export OMP_PLACES=cores

# nome | variante | MD_SIMD | flags extra (além de -O3 -fopenmp)
CONFIGS=(
  "v4_nosimd|4|0|-march=native"
  "v4_simd|4|1|-march=native"
  "v4_simd_sve512|4|1|-march=native -msve-vector-bits=512"
  "v4_simd_a64fx|4|1|-mcpu=a64fx"
  "v4_simd_lpdiv|4|1|-march=native -mlow-precision-div"
  "v4_simd_fastmath|4|1|-march=native -ffast-math"
  "v1_simd|1|1|-march=native"
  "v2_simd|2|1|-march=native"
)

COMMIT=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo unknown)
echo "=========================================="
echo " Investigação de flags / vetorização"
echo " Nó: $(hostname) | $(date)"
echo " Commit: $COMMIT $(git -C "$REPO" diff --quiet 2>/dev/null || echo '(com alterações locais)')"
echo " GCC: $(gcc --version | head -1)"
echo " Repetições com 48 threads: $REPS48"
echo "=========================================="

mkdir -p "$WORK"
echo "commit,node,config,variant,simd,flags,threads,rep,time_s,validation,max_rel_E" > "$CSV"

# 1) Compilar + relatórios
for c in "${CONFIGS[@]}"; do
    IFS='|' read -r NAME V S FLAGS <<< "$c"
    D="$WORK/$NAME"; mkdir -p "$D"; cp "$INPUT" "$D/"
    CMD="gcc -O3 -fopenmp $FLAGS -DMD_VARIANT=$V -DMD_SIMD=$S $SRC -lm -o $D/md"
    echo "$CMD" > "$D/build_cmd.txt"
    if ! $CMD -fopt-info-vec-optimized -fopt-info-vec-missed > "$D/vec_report.txt" 2>&1; then
        echo "[$NAME] ERRO de compilação:"; tail -20 "$D/vec_report.txt"; continue
    fi
    # instruções no código do kernel (função principal + funções OpenMP geradas)
    objdump -d --no-show-raw-insn "$D/md" | awk '/^[0-9a-f]+ <.*computeAccelerations.*>:/{f=1;next} /^[0-9a-f]+ <.*>:/{f=0} f' > "$D/kernel.asm"
    cnt() { grep -cE "$1" "$D/kernel.asm"; }
    echo "[$NAME] $FLAGS -DMD_VARIANT=$V -DMD_SIMD=$S"
    echo "        asm: fdiv=$(cnt '\sfdiv\s') fadda=$(cnt '\sfadda\s') faddv=$(cnt '\sfaddv\s') frecpe=$(cnt '\sfrecpe\s') frecps=$(cnt '\sfrecps\s') instr_SVE(z-regs)=$(cnt '\sz[0-9]+\.') st3/ld3=$(cnt '\s(st3|ld3)')"
    echo "        vec: $(grep -E 'MD.cpp' "$D/vec_report.txt" | grep -cE 'optimized: loop vectorized') ciclos vetorizados no ficheiro"
done

# 2) Executar
run() {  # $1=NAME $2=V $3=S $4=FLAGS $5=threads $6=rep
    local D="$WORK/$1"; [ -x "$D/md" ] || return
    cd "$D"; rm -f cp_output.txt cp_average.txt cp_traj.xyz
    local s=$(date +%s.%N)
    OMP_NUM_THREADS=$5 ./md < inputdata.txt > /dev/null 2>&1; local st=$?
    local e=$(date +%s.%N)
    local t=$(awk -v s="$s" -v e="$e" 'BEGIN{printf "%.4f", e-s}')
    local val rel="NA"
    if [ $st -ne 0 ]; then val="RUN_FAIL($st)"
    elif command -v python3 > /dev/null; then
        local out=$(python3 "$VALIDATE" "$BASE_DIR" "$D")
        echo "$out" | grep -q APROVADA && val=OK || val=FAIL
        rel=$(echo "$out" | grep "Relativa Máx" | awk '{print $NF}')
    else val=NO_PYTHON; fi
    rm -f cp_traj.xyz; cd "$REPO"
    echo "$COMMIT,$(hostname),$1,$2,$3,\"$4\",$5,$6,$t,$val,$rel" >> "$CSV"
    printf "  %-18s %2d thr rep %d: %8.3f s  %s  (erro rel. máx. E: %s)\n" "$1" "$5" "$6" "$t" "$val" "$rel"
}

echo; echo "--- 1 thread (custo por par) ---"
for c in "${CONFIGS[@]}"; do IFS='|' read -r NAME V S FLAGS <<< "$c"; run "$NAME" "$V" "$S" "$FLAGS" 1 1; done

echo; echo "--- 48 threads ---"
for r in $(seq 1 $REPS48); do
    for c in "${CONFIGS[@]}"; do IFS='|' read -r NAME V S FLAGS <<< "$c"; run "$NAME" "$V" "$S" "$FLAGS" 48 "$r"; done
done

echo "=========================================="
echo " Concluído em $(date)"
echo " Resultados: $CSV"
echo " Relatórios: $WORK/<config>/vec_report.txt e kernel.asm"
echo "=========================================="
