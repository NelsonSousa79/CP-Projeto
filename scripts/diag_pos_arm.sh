#!/bin/bash
#SBATCH -A f202500010hpcvlabuminhoa
#SBATCH -p normal-arm
#SBATCH -t 00:15:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=48
#SBATCH --job-name=diag_pos
#SBATCH --output=diag_pos_%j.out
#SBATCH --error=diag_pos_%j.err
#
# Confirma no programa real a causa da anomalia do OpenMP com N = 4000 (ver docs/cuda.md):
#   pos.csv   src/MD.cpp com r[] deslocado PAD bytes dentro de uma página de 4 KiB. O resto do código não muda.
#   fino.csv  diag_reducao com a cópia privada em D = 0 a 4096 bytes de r[]
# Submeter a partir da raiz do repositório: sbatch scripts/diag_pos_arm.sh

set -eu
REPO="${SLURM_SUBMIT_DIR:-$(pwd)}"
WORK="$REPO/benchmarks/diag_${SLURM_JOB_ID:-local}"
REPS=${REPS:-3}
PADS=${PADS:-$(seq 0 256 3840)}

ml purge
ml GCC/15.2.0
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-48} OMP_PROC_BIND=close OMP_PLACES=cores

FLAGS="-O3 -march=native -fopenmp"
[ "$(uname -m)" = aarch64 ] && FLAGS="$FLAGS -msve-vector-bits=512"

mkdir -p "$WORK/build"
cd "$WORK/build"
cp "$REPO/pg64010_pg63948/inputdata.txt" .

# r[] passa a ser definido em r.s, onde se escolhe a posição
sed 's/^double r\[MAXPART\]\[3\];/extern double r[MAXPART][3];/' "$REPO/pg64010_pg63948/src/MD.cpp" > MD_pos.cpp
grep -q '^extern double r\[' MD_pos.cpp || { echo "ERRO: não encontrei a declaração de r[] em MD.cpp"; exit 1; }
g++ $FLAGS -c MD_pos.cpp -o MD_pos.o
g++ $FLAGS "$REPO/pg64010_pg63948/src/MD.cpp" -lm -o md_original
for pad in $PADS; do
    cat > r.s <<ASM
    .bss
    .balign 65536
    .skip $pad
    .globl r
    .type r, %object
    .size r, 2400024
r:  .skip 2400024
    .section .note.GNU-stack,"",%progbits
ASM
    g++ $FLAGS MD_pos.o r.s -lm -o "md_$pad"
done

ERRORS=0
echo "pad,N,rep,t_total,t_ciclo,validacao" > "$WORK/pos.csv"
for rep in $(seq 1 "$REPS"); do
    for n in 4000 5000; do
        ref="$REPO/refs/N_$n"
        [ "$n" -eq 5000 ] && ref="$REPO/baseline_seq"
        for pad in original $PADS; do
            rm -f cp_*
            VAL=FALHA
            if "./md_$pad" "$n" < inputdata.txt > stdout.txt &&
               python3 "$REPO/scripts/validate.py" "$ref" . > /dev/null 2>&1; then VAL=OK; fi
            [ "$VAL" = OK ] || ERRORS=$((ERRORS + 1))
            echo "$pad,$n,$rep,$(sed -n 's/.*total_s=\([^ ]*\) loop_s=\([^ ]*\).*/\1,\2/p' stdout.txt),$VAL" >> "$WORK/pos.csv"
        done
    done
done

g++ $FLAGS "$REPO/profiling/diag_reducao.cpp" -lm -o diag
./diag "$REPS" fino > "$WORK/fino.csv"

echo "Concluído em $(date): $(($(wc -l < "$WORK/pos.csv") - 1)) + $(($(wc -l < "$WORK/fino.csv") - 1)) medições em $WORK"
echo "Execuções sem validação OK: $ERRORS"
[ "$ERRORS" -eq 0 ]
