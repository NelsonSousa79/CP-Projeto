CC = gcc
SRC = src/

CFLAGS = -O3 -march=native -fopenmp

ifeq ($(shell uname -m),aarch64)
CFLAGS += -msve-vector-bits=512
endif

PROF_FLAGS = $(CFLAGS) -g -fno-omit-frame-pointer

.DEFAULT_GOAL = md

NVCC = nvcc
VARIANT ?= 4
BS ?= 256
GPU_ARCH ?= sm_80
NVCCFLAGS = -O3 -arch=$(GPU_ARCH) -DVARIANT=$(VARIANT) -DBS=$(BS)

.PHONY: clean run run_cuda

md: $(SRC)MD.cpp
	$(CC) $(CFLAGS) $(SRC)MD.cpp -lm -o md

prof: $(SRC)MD.cpp
	$(CC) $(PROF_FLAGS) $(SRC)MD.cpp -lm -o md_prof

md_cuda: $(SRC)MD_cuda.cu
	$(NVCC) $(NVCCFLAGS) $(SRC)MD_cuda.cu -o md_cuda

clean:
	rm -f ./md ./md_prof ./md_cuda *.dat *.xyz *_output.txt *_average.txt *_traj.xyz

export OMP_NUM_THREADS ?= 48

export OMP_PROC_BIND ?= close
export OMP_PLACES ?= cores

run: md
	./md < inputdata.txt

run_cuda: md_cuda
	./md_cuda < inputdata.txt
