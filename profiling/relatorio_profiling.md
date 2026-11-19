# Relatório de Profiling Inicial — Passo (i)
**Projeto de Computação Paralela 2026/2027 — MEI (Universidade do Minho)**  
**Ambiente Experimental:** Cluster Deucalion — Nós de Computação ARM (Fujitsu A64FX, 48 núcleos, HBM2)  
**Compilador:** GCC/15.2.0 (`-O3 -march=native -fopenmp -g -fno-omit-frame-pointer`)  
**Autor:** Elemento 1 (`pg64010`) | **Colega (E2):** `pg63948`  
**Data:** 19 de Novembro de 2026  

---

## 1. Resumo Executivo e Hotspots Principais

A caracterização de desempenho realizada diretamente nos nós de computação ARM da Deucalion (`cna0044`) com recurso ao profiler de contadores de hardware de baixo nível (`perf`) revelou o perfil de execução real e desmistificou os gargalos da simulação de Dinâmica Molecular:

1. **Dois Hotspots Dominam 99.7% da Aplicação:**
   - **`Potential()`** absorve **66.84%** do tempo total.
   - **`computeAccelerations()`** absorve **32.84%** do tempo total (invocada a partir de `VelocityVerlet()`).
   - Juntas, representam **99.68%** de todo o tempo de execução da simulação. As restantes rotinas somadas pesam menos de **0.32%**.

2. **O Verdadeiro Culpado Identificado: `__pow` na `libm`:**
   - Mais de **95.3% de todos os ciclos de CPU** da máquina são consumidos dentro da função `__pow()` da biblioteca matemática (`libm.so` / `__pow_finite` / `__exp1`).
   - No processador ARM A64FX (com clock base de 1.8 GHz a 2.0 GHz), a inexistência de instruções de hardware para potências arbitrárias faz com que o cálculo de `pow(..., 12.0)`, `pow(..., 6.0)`, `pow(..., -7)` e `pow(..., -4)` invoque rotinas pesadas de séries de potências e exponenciais em software.

---

## 2. Condições da Medição

### Execução de Profiling (N=500)
O profiling com `perf` foi executado com **$N=500$ partículas** (conforme a nota de rodapé 1 do enunciado, que recomenda explicitamente `N=200` em linha 214 para a fase de profiling inicial). A execução completou em **~35 segundos** (~67 mil milhões de ciclos a ~2 GHz).

Como a complexidade das duas funções dominantes é $O(N^2)$, as **proporções relativas de tempo** entre funções são estáveis e representativas para qualquer valor de $N$. Os resultados com $N=500$ refletem fielmente o perfil da simulação completa com $N=5000$.

### Estimativa do Tempo Sequencial Original para N=5000
Uma execução de teste com $N=5000$ no nó ARM (`cna0044`) atingiu apenas **20% do cálculo ao fim de 15 minutos**, antes de ser cancelada pelo limite de tempo do SLURM. Por extrapolação linear: o tempo total estimado para a versão sequencial original com $N=5000$ é de **~75 minutos** (1h15m) no processador A64FX.

> **Nota:** Esta estimativa será substituída por um valor medido exato assim que a versão otimizada do E2 (sem `pow()`) esteja disponível, pois com multiplicações diretas o tempo com 1 thread deverá cair para a ordem dos minutos.

---

## 3. Tabela de Hotspots e Árvore de Chamadas (`perf`)

Dados recolhidos no nó ARM da Deucalion (`cna0044`), evento `cycles` (~67 mil milhões de ciclos, $N=500$, 200 passos temporais):

| Posição | Função / Símbolo | % Ciclos CPU | % Função Pai | Complexidade | Localização no Código |
| :---: | :--- | :---: | :---: | :---: | :--- |
| **1º** | **`Potential()`** | **66.84%** | — | $O(N^2)$ | `src/MD.cpp:464` |
| ↳ | *Sub-rotina `__pow` (`libm.so`)* | *63.34%* | *94.8% do Potential* | — | Biblioteca matemática |
| **2º** | **`computeAccelerations()`** | **32.84%** | — | $O(N^2)$ | `src/MD.cpp:496` |
| ↳ | *Sub-rotina `__pow` (`libm.so`)* | *31.96%* | *97.3% do Accel* | — | Biblioteca matemática |
| **3º** | `VelocityVerlet()` (código próprio) | **0.09%** | — | $O(N)$ | `src/MD.cpp:531` |
| **4º** | `Kinetic()` e `MeanSquaredVelocity()`| **< 0.05%** | — | $O(N)$ | `src/MD.cpp:440`, `:418` |
| **5º** | `initialize()` / `initializeVelocities()`| **< 0.01%** | — | $O(N)$ | Execução única (`:369`) |
| **Outros**| Overhead de kernel / sistema | **0.18%** | — | — | `__libc_start_main` |

### Grafo de Chamadas Real (Call Graph Extraído com `perf report --stdio`):
```text
main (100.00% dos ciclos)
│
├── 66.84% ── Potential() [src/MD.cpp:464]
│             └── 63.34% ── __pow
│                           └── 60.38% ── __pow_finite
│                                         └── 16.51% ── __exp1
│
└── 32.93% ── VelocityVerlet() [src/MD.cpp:531]
              └── 32.84% ── computeAccelerations() [src/MD.cpp:496]
                            └── 31.96% ── __pow
                                          └── 30.82% ── __pow_finite
                                                        └── 8.19% ── __exp1
```

---

## 4. Análise dos Gargalos e Nota sobre Profiling Anterior (`gprof`)

### Limitação do `gprof` vs. Rigor do `perf`
O profiling preliminar realizado localmente com `gprof` (ficheiros na subpasta `gprof_descartado/`) apresentava percentagens de tempo imprecisas: o `gprof` apenas instrumenta o código do executável e não contabiliza o tempo gasto no interior de bibliotecas dinâmicas partilhadas como a `libm.so`. Como resultado, as proporções de tempo atribuídas a `Potential()` e `computeAccelerations()` não incluíam os ~95% de ciclos gastos em `__pow()`. O `perf`, ao amostrar diretamente os contadores de hardware do processador, captura todo o tempo independentemente de onde o código resida.

A contagem de chamadas reportada pelo `gprof` (201 chamadas a `Potential()`, 202 a `computeAccelerations()`) estava correta; o erro residia exclusivamente nas percentagens de tempo self/total atribuídas a cada função.

---

## 5. Modelação Teórica pela Lei de Amdahl

### Sobre a Versão Original (Código Não Otimizado)
Considerando a fração paralelizável real demonstrada pelo `perf`:
$$f = 0.6684 + 0.3284 = 0.9968 \quad (99.68\%)$$

Pela Lei de Amdahl, o speedup teórico $S(p)$ com $p$ processadores é dado por:
$$S(p) = \frac{1}{(1-f) + \frac{f}{p}}$$

Para o nó ARM da Deucalion (48 núcleos):
$$S(48) = \frac{1}{(1 - 0.9968) + \frac{0.9968}{48}} = \frac{1}{0.0032 + 0.02077} \approx \mathbf{41.73\times}$$

- **Eficiência teórica com 48 cores:** $E(48) = \frac{41.73}{48} \approx \mathbf{86.9\%}$.

> **Nota Metodológica:** Este cálculo refere-se ao código original com `pow()`. A aplicação prática da Lei de Amdahl para prever o speedup OpenMP deve ser recalculada sobre a **versão otimizada sequencial** (sem `pow()`), onde a proporção de tempo em cálculos $O(N^2)$ paralelizáveis será ainda mais dominante (esperamos $f > 0.999$), levando a um speedup teórico mais próximo dos $46\times$ com 48 threads. Este recálculo será feito com temporizadores após a entrega da versão otimizada pelo E2.

---

## 6. Recomendações Técnicas Estratégicas para o Elemento 2 (E2)

### 🥇 Recomendação 1: Eliminar o `pow()` e o `sqrt()` no cálculo sequencial
A função matemática `pow()` é o maior travão de desempenho. Como $\sigma = 1$ em unidades reduzidas, os cálculos devem ser reescritos em termos de multiplicações do inverso da distância ao quadrado ($1/r^2$):
```c
double r2 = rij[0]*rij[0] + rij[1]*rij[1] + rij[2]*rij[2];
double inv2 = 1.0 / r2;
double inv4 = inv2 * inv2;
double inv6 = inv4 * inv2;
double inv12 = inv6 * inv6;
```
- Em `computeAccelerations`: $f = 24 \times (2 \times \text{inv12} \times \text{inv2} - \text{inv6} \times \text{inv2}) = 24 \times \text{inv2} \times (2 \times \text{inv12} - \text{inv6})$.
- Em `Potential` (ciclo retangular original): $\text{Pot} += 4 \times (\text{inv12} - \text{inv6})$.
- **Impacto estimado:** Aceleração imediata de **$15\times$ a $20\times$** no código sequencial sem qualquer alteração paralela!

### 🥈 Recomendação 2: Fusão de Loops (`Potential` + `computeAccelerations`)
O cálculo de `Potential()` em `MD.cpp:464` percorre exatamente os mesmos pares de partículas $(i, j)$ que `computeAccelerations()`, à mesma distância $r_{ij}$.
- O `Potential()` original faz $N(N-1)$ iterações (ciclo retangular, cada par contado duas vezes).
- O `computeAccelerations()` faz $\frac{N(N-1)}{2}$ iterações (ciclo triangular, cada par contado uma vez).
- **Solução ótima:** Calcular a energia potencial diretamente dentro do ciclo triangular de forças de `computeAccelerations()`. Como cada par é visitado **uma só vez** no ciclo triangular (em vez de duas vezes no ciclo retangular), o fator de acumulação deve ser multiplicado por 2:
  $$\text{Pot} += 2 \times 4 \times (\text{inv12} - \text{inv6}) = \mathbf{8} \times (\text{inv12} - \text{inv6})$$
- **Impacto estimado:** Elimina completamente o hotspot nº 1 (**66.84% do tempo de CPU total da aplicação desaparece**), sem custo adicional (as distâncias já foram calculadas no mesmo ciclo).

### 🥉 Recomendação 3: Paralelização OpenMP e Prevenção de Data Races
No cálculo de acelerações (3ª Lei de Newton: $a_i \mathrel{+}= f \cdot r_{ij}$ e $a_j \mathrel{-}= f \cdot r_{ij}$), há escritas concorrentes em `a[j]`:
- **NUNCA usar `#pragma omp critical`:** Iria serializar a execução e destruir a escalabilidade.
- **Abordagem recomendada:** Utilizar redução de arrays nativa em OpenMP (`reduction(+: a[:N][:3])`) ou buffers de forças/acelerações privados por thread combinados no final do passo temporal.
