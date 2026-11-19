CC = gcc
SRC = src/

# Flags de otimização para nó ARM A64FX da Deucalion com OpenMP
CFLAGS = -O3 -march=native -fopenmp

# No A64FX os vetores SVE têm 512 bits. Dizê-lo ao compilador permite-lhe gerar
# código SVE de comprimento fixo para o ciclo de pares: na Deucalion o kernel
# passou de 1.138 s para 0.736 s com 48 threads (job 2251910), com a mesma
# validação. Só se aplica em aarch64 (a opção não existe em x86) e o binário
# só é válido em CPUs com SVE de 512 bits, como o A64FX dos nós ARM.
ifeq ($(shell uname -m),aarch64)
CFLAGS += -msve-vector-bits=512
endif

# Flags para profiling detalhado (ex: perf record / gprof)
PROF_FLAGS = $(CFLAGS) -g -fno-omit-frame-pointer

# Variante do kernel de interações (só durante o desenvolvimento; sai na versão final)
#   1 = ciclo triangular i<j + redução de arrays (por omissão)
#   2 = ciclo completo j!=i por partícula
#   3 = blocos por rondas ("calendário de campeonato")
#   4 = como a 1, com redução manual em paralelo
# Ex.: make md VARIANT=2   ou   VARIANT=2 sbatch scripts/benchmark_arm.sh
VARIANT ?= 1

.DEFAULT_GOAL = md

# Ficheiro-carimbo com a variante da última compilação: força a recompilação
# quando VARIANT muda (sem isto, "make md VARIANT=2" reutilizava o binário antigo)
.variant: FORCE
	@echo $(VARIANT) | cmp -s - $@ || echo $(VARIANT) > $@

.PHONY: FORCE clean run

# Alvo principal de produção
md: $(SRC)MD.cpp .variant
	$(CC) $(CFLAGS) -DMD_VARIANT=$(VARIANT) $(SRC)MD.cpp -lm -o md

# Alvo para profiling
prof: $(SRC)MD.cpp .variant
	$(CC) $(PROF_FLAGS) -DMD_VARIANT=$(VARIANT) $(SRC)MD.cpp -lm -o md_prof

# Limpeza de binários e ficheiros gerados pela simulação
clean:
	rm -f ./md ./md_prof .variant *.dat *.xyz *_output.txt *_average.txt *_traj.xyz

# Número de threads OpenMP por defeito (48 cores no nó ARM da Deucalion)
# O operador ?= permite substituir o valor via variável de ambiente (ex: OMP_NUM_THREADS=16 make run)
export OMP_NUM_THREADS ?= 48

# Afinidade de threads para o A64FX: distribuição limpa entre os 48 núcleos
export OMP_PROC_BIND ?= close
export OMP_PLACES ?= cores

# Execução da simulação (depende de md, cumprindo os requisitos do enunciado)
run: md
	./md < inputdata.txt
