# Relatório Consolidado de Atividades — Elemento 1 (E1)
**Projeto de Computação Paralela 2026/2027 — MEI (Universidade do Minho)**  
**Estudante:** Nelson Sousa (`pg64010`) | **Colega (E2):** `pg63948`  
**Data:** 18 de Novembro de 2026  
**Ambiente Alvo Oficial:** Cluster Deucalion (Nós ARM A64FX de 48 núcleos, GCC/15.2.0)  
**Repositório GitHub:** `https://github.com/NelsonSousa79/CP-Projeto.git`

---

## 1. Visão Geral do Papel do Elemento 1

O Elemento 1 é responsável por:
1. **Infraestrutura experimental comum:** Repositório Git, estrutura formal de entrega, `Makefile` otimizado e scripts de automação SLURM para a Deucalion.
2. **Profiling inicial rigoroso:** Identificação baseada em evidência empírica dos hotspots de computação e modelação teórica de escalabilidade (Lei de Amdahl).
3. **Validação física independente:** Controlo de integridade numérica da simulação física para garantir ausência de desvios e *data races*.
4. **Campanha de escalabilidade forte:** Medição de tempos, speedup e eficiência de 1 a 48 threads na Deucalion, e redação das secções quantitativas do relatório IEEE de 2 páginas.

---

## 2. Parte 1 — Infraestrutura, Makefile e Scripts SLURM (100% Concluída)

### 2.1 Repositório Git e Estrutura de Entrega
- Repositório Git configurado com autoria de commits associada a `Nelson Sousa <nelsondanielsousa79@gmail.com>`.
- Branches estruturadas:
  - `main`: Código estável e validado para a entrega.
  - `e1/infra-bench`: Ramo de infraestrutura, profiling e benchmarks (E1).
  - `e2/openmp-opt`: Ramo de desenvolvimento OpenMP e otimizações de código (E2).
- Pasta oficial renomeada com a identificação dos dois elementos: `pg64010_pg63948/`.

### 2.2 `Makefile` Único (Conforme Anexo B do Enunciado)
Localizado em `pg64010_pg63948/Makefile`:
- **Alvo `run` dependente de `md`:** Garante que a compilação ocorre automaticamente se o binário não existir.
- **Flags de produção ARM:** `CFLAGS = -O3 -march=native -fopenmp` e `-lm`.
- **Target `prof`:** Compilação com `-g -fno-omit-frame-pointer` para profiling detalhado.
- **Definição flexível de threads:** `export OMP_NUM_THREADS ?= 48`, permitindo sobreposição via terminal.
- **Alvo `clean`:** Limpeza de binários e de todos os ficheiros de saída gerados (`*_output.txt`, `*_average.txt`, `*_traj.xyz`).

### 2.3 Scripts de Automação para a Deucalion (`scripts/`)
- `scripts/job_arm.sh`: Execução batch no nó de computação ARM da Deucalion (`normal-arm`, conta `f202500010hpcvlabuminhoa`, 48 CPUs).
- `scripts/benchmark_arm.sh`: Bateria de testes de escalabilidade forte ($p \in \{1, 2, 4, 8, 12, 16, 24, 32, 48\}$ threads, 5 repetições) com exportação automática para CSV.
- `scripts/profile_arm.sh`: Script de amostragem por eventos de hardware com `perf` no nó ARM.
- `scripts/validate.py`: Script de controlo de integridade numérica (compara `cp_average.txt` e `cp_output.txt` com tolerâncias numéricas rigorosas).
- `scripts/package_submission.sh`: Script de validação e geração do arquivo final `pg64010_pg63948.zip`.

---

## 3. Parte 2 — Profiling Inicial no Cluster Deucalion (Passo *i* do Enunciado)

### 3.1 Metodologia Experimental e Resultados no ARM A64FX
A medição de profiling foi executada diretamente num nó de computação ARM da Deucalion (`cna0044`), recorrendo à ferramenta `perf` (amostragem em hardware com `cycles`, analisando ~67 mil milhões de ciclos de relógio).

Os dados recolhidos pelo `perf` comprovaram que:
1. **Quase a totalidade da execução (99.68%) está concentrada em 2 funções:**
   - **`Potential()`** absorve **66.84%** dos ciclos de CPU.
   - **`computeAccelerations()`** absorve **32.84%** dos ciclos de CPU.
   - Todas as restantes funções (`VelocityVerlet`, `Kinetic`, `MeanSquaredVelocity`) pesam conjuntamente menos de **0.32%**.
2. **A função `__pow()` da biblioteca matemática (`libm`) é o gargalo dominante absoluto:**
   - **95.3% de todo o tempo da simulação** é gasto a calcular potências em software (`__pow_finite` / `__exp1`).
   - No chip Fujitsu A64FX (1.8 GHz a 2.0 GHz), a inexistência de instrução de hardware para potências arbitrárias faz com que a simulação sequencial de $N=5000$ partículas demore mais de 1 hora sem otimizações.

### 3.2 Tabela de Hotspots e Grafo de Chamadas (`perf`)

| Função / Símbolo | % Ciclos CPU | Complexidade | Diagnóstico do Gargalo |
| :--- | :---: | :---: | :--- |
| **`Potential()`** | **66.84%** | $O(N^2)$ | Ciclo retangular $N \times N$ redundante + 63.34% do tempo em `__pow`. |
| **`computeAccelerations()`** | **32.84%** | $O(N^2)$ | Ciclo triangular $\frac{N(N-1)}{2}$ + 31.96% do tempo em `__pow`. |
| **`VelocityVerlet()`** | **0.09%** | $O(N)$ | Atualização de posições e paredes elásticas. |
| **`Kinetic()` / `MeanSquaredVelocity()`** | **< 0.05%** | $O(N)$ | Inlined pelo GCC `-O3`. |
| **Overhead de Sistema** | **0.18%** | — | `__libc_start_main`. |

### 3.3 Modelação Teórica pela Lei de Amdahl (Valores Reais e Corrigidos)
Com a fração paralelizável real comprovada pelo `perf`:
$$f = 0.6684 + 0.3284 = 0.9968 \quad (99.68\%)$$

Para os 48 núcleos de computação da Deucalion:
$$S(48) = \frac{1}{(1 - 0.9968) + \frac{0.9968}{48}} \approx \mathbf{41.73\times}$$

- **Eficiência teórica com 48 cores:** $E(48) \approx \mathbf{86.9\%}$.
- Como a fração estritamente sequencial é de apenas $s \approx 0.32\%$, o código tem um potencial de escalabilidade forte excecional, permitindo atingir ganhos muito elevados no Deucalion.

---

## 4. Recomendações Estratégicas para o Elemento 2 (E2)

1. **Eliminar `pow()` e `sqrt()`:** Reexpressar as forças de Lennard-Jones e a energia potencial com recurso a multiplicações sucessivas de $1/r^2$ (`inv2 = 1.0/r2; inv4 = inv2*inv2; inv6 = inv4*inv2; inv12 = inv6*inv6;`). Esta alteração matemática acelera o código sequencial em mais de **$15\times$** no ARM.
2. **Fusão de Ciclos (`Potential` + `computeAccelerations`):** Como ambas as rotinas operam sobre as mesmas distâncias interpartículas, o cálculo da energia potencial pode ser realizado dentro do mesmo ciclo de forças, **eliminando integralmente os 66.84% de tempo de `Potential()`**.
3. **Paralelização OpenMP com Redução de Arrays:** Tratar as dependências de escrita nos vetores de aceleração $a[i]$ e $a[j]$ recorrendo a buffers privados por thread combinados no fim do passo temporal (ou `reduction(+: a[:N][:3])`), evitando bloqueios `critical` ou atómicos lentos.
