# Projeto de Computação Paralela (MEI - UMinho) - Fase 1
**Simulação de Dinâmica Molecular com OpenMP no Cluster Deucalion (ARM A64FX)**

---

## 👥 Divisão de Responsabilidades
- **Elemento 1 (E1)**: Profiling, infraestrutura experimental, validação independente, benchmarking de escalabilidade e análise de métricas no relatório IEEE.
- **Elemento 2 (E2)**: Mapeamento de dependências, implementação paralela com OpenMP (prevenção de data races), otimização sequencial e explicação técnica no relatório IEEE.

---

## 🌿 Organização de Branches no Git
- `main`: Código estável, validado e pronto para entrega.
- `e1/infra-bench`: Trabalho do E1 (scripts de benchmarking, Makefile, relatórios de profiling).
- `e2/openmp-opt`: Trabalho do E2 (código C++/OpenMP em `src/`).

---

## 🛠️ Compilação e Execução (Makefile)

O `Makefile` segue estritamente as regras do Anexo B do enunciado:

```bash
# Compilar versão de produção
make md

# Compilar e executar com 48 threads por omissão (lê de inputdata.txt)
make run

# Executar com outro número de threads (ex: 8 threads)
OMP_NUM_THREADS=8 make run

# Executar com outro número de átomos (por omissão 5000, máximo 100000)
./md 20000 < inputdata.txt

# Compilar a versão CUDA (precisa do nvcc; ver docs/cuda.md)
make md_cuda

# Compilar com símbolos para profiling (perf)
make prof

# Limpar executáveis e ficheiros gerados
make clean
```

No fim, o programa escreve uma linha com o tempo total e o tempo do ciclo de simulação, em segundos:

```
TIMING N=5000 total_s=1.288512 loop_s=1.269841
```

---

## 🚀 Execução no Cluster Deucalion (Nós ARM A64FX)

> ⚠️ **Importante**: As medições devem ser executadas nos nós de computação (`normal-arm` ou `dev-arm`), **nunca no nó de login**!

### 1. Execução de teste única (Job Batch)
```bash
sbatch scripts/job_arm.sh
```

### 2. Profiling com `perf` (Hotspots)
```bash
sbatch scripts/profile_arm.sh
```
Gera o relatório `perf_report.txt` com o ranking percentual do tempo gasto por função.

### 3. Campanha de Escalabilidade (1 a 48 threads, 5 repetições)
```bash
sbatch scripts/benchmark_arm.sh
```
Gera um ficheiro CSV em `benchmarks/scalability_YYYYMMDD_HHMMSS.csv` com todos os tempos para alimentar os gráficos de Speedup e Eficiência do relatório.

---

## 🔍 Validação Numérica e Ground Truth
Para validar se as otimizações do E2 mantêm os resultados físicos corretos:
```bash
python3 scripts/validate.py baseline_seq/ pasta_teste/
```
Compara `average.dat` e `output.dat` calculando o erro absoluto e relativo.

---

## 📦 Empacotamento para Submissão
Quando o código e o relatório estiverem prontos:
```bash
./scripts/package_submission.sh pg64010_pg63948 caminho/relatorio.pdf
```
Gera o ficheiro `pg64010_pg63948.zip` com a estrutura estritamente requerida.
