#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:10:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --job-name=md_omp
#SBATCH --output=bench_omp_%j.out
#SBATCH --error=bench_omp_%j.err
#
# Versão OpenMP da fase 1 num nó ARM com N pequeno, para ver a partir de que N compensa a GPU.
# Submeter a partir da raiz do repositório:
#   sbatch scripts/bench_omp_arm.sh
# Outros tamanhos: N_LIST="5000 10000" sbatch scripts/bench_omp_arm.sh

set -u
N_LIST=${N_LIST:-"2000 2500 3000 3500 4000 5000"}
REPS=${REPS:-5}

REPO="${SLURM_SUBMIT_DIR:-$(pwd)}"
SRC_DIR="$REPO/pg64010_pg63948"
WORK="$REPO/benchmarks/omp_${SLURM_JOB_ID:-local}"
CSV="$WORK/results.csv"

if [ ! -f "$SRC_DIR/src/MD.cpp" ]; then
    echo "ERRO: não encontrei $SRC_DIR/src/MD.cpp. Submeter a partir da raiz do repositório."
    exit 1
fi

ml purge
ml GCC/15.2.0

HOST=$(hostname -s)
COMMIT=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo unknown)
export OMP_NUM_THREADS=48 OMP_PROC_BIND=close OMP_PLACES=cores

# Compila na sua própria pasta, para não interferir com outros jobs
mkdir -p "$WORK/build"
cp -r "$SRC_DIR/src" "$SRC_DIR/Makefile" "$SRC_DIR/inputdata.txt" "$WORK/build/"
cd "$WORK/build" || exit 1
make md > build.log 2>&1 || { echo "ERRO a compilar:"; cat build.log; exit 1; }

echo "Data: $(date) | Nó: $HOST | Commit: $COMMIT | N: $N_LIST | Repetições: $REPS"
echo "versao,maquina,N,nos,processos,threads,rep,t_total,t_ciclo,commit,validacao" > "$CSV"

value() { grep -o "$1=[^ ]*" stdout.txt | tail -n 1 | cut -d= -f2; }

ERRORS=0
for r in $(seq 1 "$REPS"); do
    for n in $N_LIST; do
        rm -f cp_output.txt cp_average.txt cp_traj.xyz
        ref="$REPO/refs/N_$n"
        [ "$n" -eq 5000 ] && ref="$REPO/baseline_seq"

        if ! ./md "$n" < inputdata.txt > stdout.txt 2> stderr.txt; then
            VAL=RUN_FAIL; cat stderr.txt
        elif [ ! -d "$ref" ]; then
            VAL=SEM_REF
        elif python3 "$REPO/scripts/validate.py" "$ref" . > /dev/null 2>&1; then
            VAL=OK
        else
            VAL=FAIL
        fi
        [ "$VAL" = OK ] || ERRORS=$((ERRORS + 1))

        echo "omp_f1,$HOST,$n,1,1,48,$r,$(value total_s),$(value loop_s),$COMMIT,$VAL" >> "$CSV"
        printf "  [rep %d] N=%-6d total=%ss ciclo=%ss  %s\n" "$r" "$n" "$(value total_s)" "$(value loop_s)" "$VAL"
    done
done

echo "Concluído em $(date). Execuções sem validação OK: $ERRORS"
echo "Resultados: $CSV"
[ "$ERRORS" -eq 0 ]
