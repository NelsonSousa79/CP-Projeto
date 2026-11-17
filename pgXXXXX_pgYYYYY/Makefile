CC = gcc
SRC = src/

# Flags de otimização para nó ARM A64FX da Deucalion com OpenMP
CFLAGS = -O3 -march=native -fopenmp

# Flags para profiling detalhado (ex: perf record / gprof)
PROF_FLAGS = -O3 -march=native -fopenmp -g -fno-omit-frame-pointer

.DEFAULT_GOAL = md

# Alvo principal de produção
md: $(SRC)MD.cpp
	$(CC) $(CFLAGS) $(SRC)MD.cpp -lm -o md

# Alvo para profiling
prof: $(SRC)MD.cpp
	$(CC) $(PROF_FLAGS) $(SRC)MD.cpp -lm -o md_prof

# Limpeza de binários e ficheiros gerados pela simulação
clean:
	rm -f ./md ./md_prof *.dat *.xyz output.dat average.dat trajectory.xyz

# Número de threads OpenMP por defeito (48 cores no nó ARM da Deucalion)
# O operador ?= permite substituir o valor via variável de ambiente (ex: OMP_NUM_THREADS=16 make run)
export OMP_NUM_THREADS ?= 48

# Execução da simulação (depende de md, cumprindo os requisitos do enunciado)
run: md
	./md < inputdata.txt
