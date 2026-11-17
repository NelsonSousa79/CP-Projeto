# Relatório Consolidado de Atividades — Elemento 1 (E1)
**Projeto de Computação Paralela 2026/2027 — MEI (Universidade do Minho)**  
**Estudante:** Nelson Sousa (`pg64010`) | **Colega (E2):** `pg63948`  
**Data:** 17 de Novembro de 2026  
**Repositório GitHub:** `https://github.com/NelsonSousa79/CP-Projeto.git`

---

## 1. Visão Geral do Papel do Elemento 1

O Elemento 1 é responsável pela **infraestrutura comum, protocolo de medição, validação independente da simulação física, análise de hotspots (profiling) e estudo de escalabilidade na Deucalion (ARM A64FX)**. 

O trabalho inicial dividiu-se em duas etapas essenciais que já se encontram **100% concluídas**:
- **Parte 1:** Preparação da infraestrutura, repositório Git, `Makefile`, scripts SLURM e baseline de validação física (*ground truth*).
- **Parte 2:** Profiling da simulação sequencial (Passo *i* do enunciado), caracterização dos gargalos e estimativa teórica via Lei de Amdahl.

---

## 2. Parte 1 — Infraestrutura, Compilação e Validação

### 2.1 Repositório Git e Fluxo de Trabalho
- **Inicialização e Autoria:** Repositório Git configurado e ligado ao GitHub remoto com autoria associada a `Nelson Sousa <nelsondanielsousa79@gmail.com>`.
- **Estratégia de Branches:**
  - `main`: Código estável, validado e pronto a submeter.
  - `e1/infra-bench`: Ramo de trabalho do Elemento 1 (scripts, benchmarks, profiling).
  - `e2/openmp-opt`: Ramo de trabalho do Elemento 2 (otimizações de código e OpenMP em `src/`).
- **Proteção do Repositório (`.gitignore`):** Ignora binários (`md`, `md_prof`), logs do SLURM (`slurm-*.out`, `bench_*.out`), dados de profiling (`perf.data*`, `gmon.out`) e saídas volumosas da simulação (`*.xyz`, `*.dat`, `*_output.txt`). A pasta `baseline_seq/` foi explicitamente protegida para garantir a referência partilhada.

### 2.2 Estrutura da Pasta de Submissão (`pg64010_pg63948/`)
A pasta do projeto foi formalmente renomeada com os identificadores dos dois alunos conforme as regras de entrega do enunciado:
```text
pg64010_pg63948/
├── Makefile
├── inputdata.txt
└── src/
    └── MD.cpp
```

### 2.3 `Makefile` Único (Aprimorado a partir do Anexo B)
Ficheiro localizado em `pg64010_pg63948/Makefile`:
- **Dependência estrita:** O alvo `run` depende formalmente de `md` (`run: md`).
- **Flags de produção:** `CFLAGS = -O3 -march=native -fopenmp` (com ligação matemática `-lm`).
- **Alvo para Profiling:** `make prof` compila `md_prof` com `-g -fno-omit-frame-pointer` sem penalizar a build padrão.
- **Gestão dinâmica de threads:** `export OMP_NUM_THREADS ?= 48`, permitindo substituição externa (ex: `OMP_NUM_THREADS=8 make run`).
- **Alvo `clean` robusto:** Remove executáveis e ficheiros de saída gerados (`*_output.txt`, `*_average.txt`, `*_traj.xyz`).

### 2.4 Scripts SLURM e Automação na Deucalion (`scripts/`)
1. `scripts/job_arm.sh`: Execução batch nos nós ARM A64FX (`#SBATCH -A f202500010hpcvlabuminhoa`, `#SBATCH -p normal-arm`, 48 CPUs).
2. `scripts/benchmark_arm.sh`: Bateria de testes de escalabilidade forte ($p \in \{1, 2, 4, 8, 12, 16, 24, 32, 48\}$ threads com 5 repetições cada), calculando mediana e gerando CSV pronto para gráficos.
3. `scripts/profile_arm.sh`: Script de amostragem com `perf record` para extração de eventos de hardware e call-graphs no nó ARM.
4. `scripts/package_submission.sh`: Script de validação e criação do ficheiro `pg64010_pg63948.zip`, garantindo que nenhum binário ou ficheiro proibido é empacotado.

### 2.5 Baseline Sequencial e Ground Truth Físico
- Executada a simulação completa ($N=5000$ partículas, 200 passos temporais) no código sequencial original.
- **Tempo medido:** `3m 44.31s`.
- Ficheiros de referência guardados em `baseline_seq/` (`cp_average.txt`, `cp_output.txt`, `cp_traj.xyz`).
  - Temperatura Média: $131.45506\text{ K}$
  - Pressão Média: $1.31001 \times 10^8\text{ Pa}$
  - Energia Total Inicial: $-40383.026\text{ n.u.}$
- **Script de Validação:** `scripts/validate.py` compara automaticamente qualquer versão de teste com a baseline e valida desvios numéricos:
  ```bash
  python3 scripts/validate.py baseline_seq pg64010_pg63948
  # Saída: RESULTADO: VALIDAÇÃO APROVADA ✅
  ```

---

## 3. Parte 2 — Profiling Inicial e Análise de Hotspots (Passo *i*)

### 3.1 Identificação dos Hotspots
A simulação foi analisada com o `gprof` recorrendo à parametrização condicional de partículas (`#ifndef N_PARTICLES`). 

Os resultados revelaram que **95.75% do tempo computacional total é absorvido por apenas duas funções**:

| Função | Chamadas | % Tempo Total | Complexidade | Diagnóstico do Gargalo |
| :--- | :---: | :---: | :---: | :--- |
| **`Potential()`** | 201 | **67.92%** | $O(N^2)$ | Ciclo $N \times N$ redundante (duplicação de pares) + chamadas lentas a `pow(quot, 12.)` e `pow(quot, 6.)`. |
| **`computeAccelerations()`** | 202 | **27.83%** | $O(N^2)$ | Ciclo triangular de pares com cálculo de forças de Lennard-Jones via `pow()` e escritas concorrentes em $a[i]$ e $a[j]$. |
| **Overhead (`_init`)** | — | 4.25% | — | Inicialização de bibliotecas de sistema. |
| **`VelocityVerlet()`** | 201 | **< 0.01%** | $O(N)$ | Atualização de posições e colisões elásticas com paredes. |
| **`Kinetic()`** | 201 | **< 0.01%** | $O(N)$ | Redução da energia cinética das partículas. |
| **`MeanSquaredVelocity()`** | 201 | **< 0.01%** | $O(N)$ | Média das velocidades quadráticas. |

### 3.2 Implicações e Recomendações para o Elemento 2 (E2)
1. **Otimização Crítica em `Potential()`:**
   - Explorar a simetria da interação ($V_{ij} = V_{ji}$) reduzindo o ciclo para triangular ($j = i+1 \dots N-1$) e multiplicando por 2 no fim (corta 50% das operações).
   - Eliminar os `pow()` lentos através de multiplicações explícitas (`q2 = q*q`, `q6 = q2*q2*q2`, `q12 = q6*q6`).
   - Paralelizar com `#pragma omp parallel for reduction(+:Pot)`.
2. **Paralelização em `computeAccelerations()`:**
   - Substituir `pow(rSqd, -7)` e `-4` por cálculo de inversos.
   - Resolver o conflito de concorrência nos acumuladores de força através de buffers privados por thread (privatização) em vez de diretivas `critical` (que destruiriam o paralelismo).
3. **Lei de Amdahl:**
   - Fração paralelizável inicial: $f \approx 0.9575$.
   - Speedup teórico máximo com 48 threads (sem otimizar o resto): $S(48) \approx 16.0\times$.
   - Ao paralelizar também as rotinas $O(N)$, a fração atinge $f > 0.995$, permitindo speedups teóricos superiores a $35\times$ na Deucalion.

O documento formal detalhado encontra-se registado em `profiling/relatorio_profiling.md`.

---

## 4. Estado da Ligação à Deucalion

- **Chave SSH:** A chave pública do teu computador (`C:\Users\nelso\.ssh\id_ed25519.pub`) foi atualizada no Portal de Utilizador da Deucalion (`mei.2026.pg64010`).
- **Sincronização:** O portal indica que o ciclo de propagação para os nós de login (`ln01`) pode demorar até 1 hora.
- Assim que o ciclo terminar, o comando de acesso no PowerShell/WSL é:
  ```bash
  ssh mei.2026.pg64010@ln01.deucalion.macc.fccn.pt
  ```

---

## 5. Próximos Passos no Projeto

```
   [E1: Partes 1 e 2 Concluídas]
                 │
                 ▼
     [E2: Otimização Sequencial] ────► Remove pow() e simplifica Potential()
                 │
                 ▼
     [E1: Validação Intermédia] ─────► Corre validate.py na versão do E2
                 │
                 ▼
      [E2: Implementação OpenMP] ────► Adiciona diretivas e buffers privados
                 │
                 ▼
     [E1: Benchmarks na Deucalion] ──► Submete benchmark_arm.sh (1..48 threads)
                 │
                 ▼
     [E1 + E2: Relatório IEEE Final] ─► Gráficos de Speedup/Eficiência + Entrega ZIP
```
