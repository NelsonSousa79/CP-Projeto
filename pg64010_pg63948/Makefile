CC = gcc
SRC = src/

CFLAGS = -O3 -march=native -fopenmp

ifeq ($(shell uname -m),aarch64)
CFLAGS += -msve-vector-bits=512
endif

PROF_FLAGS = $(CFLAGS) -g -fno-omit-frame-pointer

.DEFAULT_GOAL = md

.PHONY: clean run

md: $(SRC)MD.cpp
	$(CC) $(CFLAGS) $(SRC)MD.cpp -lm -o md

prof: $(SRC)MD.cpp
	$(CC) $(PROF_FLAGS) $(SRC)MD.cpp -lm -o md_prof

clean:
	rm -f ./md ./md_prof *.dat *.xyz *_output.txt *_average.txt *_traj.xyz

export OMP_NUM_THREADS ?= 48

export OMP_PROC_BIND ?= close
export OMP_PLACES ?= cores

run: md
	./md < inputdata.txt
