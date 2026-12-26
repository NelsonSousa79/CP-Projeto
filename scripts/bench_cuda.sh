#!/bin/bash
#SBATCH -p normal-a100-40
#SBATCH -t 01:00:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --gpus=1
#SBATCH --cpus-per-task=32
#SBATCH --job-name=md_cuda
#SBATCH --output=bench_cuda_%j.out
#SBATCH --error=bench_cuda_%j.err
#
# Campanha da versão CUDA. Submeter a partir da raiz do repositório:
#   sbatch -A <conta terminada em g> scripts/bench_cuda.sh quick   # 1 repetição, N = 5000
#   sbatch -A <conta terminada em g> scripts/bench_cuda.sh full    # campanha completa
#
# Mede três coisas:
#   1. versões 1 a 4 com blocos de 256 threads  -> efeito de cada otimização
#   2. versão 4 com blocos de 64, 128 e 512     -> efeito do tamanho do bloco
#   3. versões 1 e 4 com GPU_PROFILE            -> tempo por fase (phases.csv)
# As execuções com GPU_PROFILE esperam por cada kernel, por isso não entram em results.csv.

set -u
MODE=${1:-quick}
if [ "$MODE" = "full" ]; then
    N_LIST=${N_LIST:-"5000 7071 10000 14142 20000 40000"}
    REPS=${REPS:-5}
else
    N_LIST=${N_LIST:-"5000"}
    REPS=${REPS:-1}
fi

REPO="${SLURM_SUBMIT_DIR:-$(pwd)}"
SRC_DIR="$REPO/pg64010_pg63948"
WORK="$REPO/benchmarks/cuda_${SLURM_JOB_ID:-local}"
CSV="$WORK/results.csv"
PHASES="$WORK/phases.csv"

if [ ! -f "$SRC_DIR/src/MD_cuda.cu" ]; then
    echo "ERRO: não encontrei $SRC_DIR/src/MD_cuda.cu. Submeter a partir da raiz do repositório."
    exit 1
fi

ml purge
ml "${CUDA_MODULE:-CUDA/11.8.0}"

HOST=$(hostname -s)
COMMIT=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo unknown)
[ -z "$(git -C "$REPO" status --porcelain -- pg64010_pg63948 2>/dev/null)" ] || COMMIT="${COMMIT}+"

echo "Data: $(date) | Nó: $HOST | Commit: $COMMIT ('+' = código por gravar em commit)"
echo "Modo: $MODE | N: $N_LIST | Repetições: $REPS"
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv
nvcc --version | tail -n 2

mkdir -p "$WORK"
echo "versao,maquina,N,nos,processos,threads,rep,t_total,t_ciclo,commit,validacao" > "$CSV"
echo "versao,maquina,N,rep,t_contexto,t_envio,t_forcas,t_integracao,t_reducao,t_ciclo,commit,validacao" > "$PHASES"

# build <nome> <versão> <bloco> [flags]: compila na sua própria pasta
build() {
    local dir="$WORK/$1"
    mkdir -p "$dir"
    cp -r "$SRC_DIR/src" "$SRC_DIR/Makefile" "$SRC_DIR/inputdata.txt" "$dir/"
    if ! make -C "$dir" md_cuda VARIANT="$2" BS="$3" NVCC="nvcc ${4:-}" > "$dir/build.log" 2>&1; then
        echo "ERRO a compilar $1:"; cat "$dir/build.log"; exit 1
    fi
    echo "Compilada: $1"
}

# value <nome>: valor de "nome=valor" na saída da última execução
value() { grep -o "$1=[^ ]*" stdout.txt | tail -n 1 | cut -d= -f2; }

# run <nome> <N>: executa, valida e deixa o veredicto em VAL
run() {
    cd "$WORK/$1" || exit 1
    rm -f cp_output.txt cp_average.txt cp_traj.xyz
    local ref="$REPO/refs/N_$2"
    [ "$2" -eq 5000 ] && ref="$REPO/baseline_seq"

    if ! ./md_cuda "$2" < inputdata.txt > stdout.txt 2> stderr.txt; then
        VAL=RUN_FAIL; cat stderr.txt
    elif [ ! -d "$ref" ]; then
        VAL=SEM_REF
    elif [ "$(wc -l < cp_output.txt)" -eq "$(wc -l < "$ref/cp_output.txt")" ] &&
         python3 "$REPO/scripts/validate.py" "$ref" . | grep -q APROVADA; then
        VAL=OK
    else
        VAL=FAIL
    fi
    [ "$VAL" = OK ] || ERRORS=$((ERRORS + 1))
}

ERRORS=0
RUNS=""
for v in 1 2 3 4; do build "cuda_v${v}_b256" $v 256; RUNS="$RUNS cuda_v${v}_b256"; done
for b in 64 128 512; do build "cuda_v4_b$b" 4 $b; RUNS="$RUNS cuda_v4_b$b"; done
for v in 1 4; do build "prof_v$v" $v 256 -DGPU_PROFILE; done

# As versões alternam dentro de cada repetição, para que variações do nó as afetem por igual
for r in $(seq 1 "$REPS"); do
    for n in $N_LIST; do
        for name in $RUNS; do
            run "$name" "$n"
            echo "$name,$HOST,$n,1,1,1,$r,$(value total_s),$(value loop_s),$COMMIT,$VAL" >> "$CSV"
            printf "  [rep %d] %-14s N=%-6d ciclo=%ss  %s\n" "$r" "$name" "$n" "$(value loop_s)" "$VAL"
        done
        for v in 1 4; do
            run "prof_v$v" "$n"
            echo "cuda_v${v}_b256,$HOST,$n,$r,$(value context_s),$(value send_s),$(value forces_s),$(value integ_s),$(value reduce_s),$(value loop_s),$COMMIT,$VAL" >> "$PHASES"
        done
    done
done

echo "Concluído em $(date). Execuções sem validação OK: $ERRORS"
echo "Resultados: $CSV e $PHASES"
[ "$ERRORS" -eq 0 ]
