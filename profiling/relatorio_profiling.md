# Relatório de Profiling Inicial — Passo (i)
**Projeto de Computação Paralela 2026/2027 — MEI (Universidade do Minho)**  
**Autor:** Elemento 1 (pg64010) | **Destinatário:** Elemento 2 (pg63948)  
**Data:** 17 de Novembro de 2026  

---

## 1. Resumo Executivo e Hotspots Principais

A análise de desempenho da simulação sequencial original revelou uma conclusão de extrema importância: o esforço computacional da aplicação está **concentrado em 95.8% em apenas duas funções**, ambas com complexidade quadrática $O(N^2)$ no número de partículas.

Surpreendentemente, **a função mais pesada não é o cálculo de acelerações, mas sim o cálculo de energia potencial (`Potential()`)**, devido a um ciclo duplo não triangular e ao uso intensivo de `pow()` da biblioteca matemática.

### Tabela de Hotspots (Resultados Obtidos via `gprof`)

| Posição | Função | Chamadas | Tempo Próprio (s) | % Tempo Total | Complexidade | Localização |
| :---: | :--- | :---: | :---: | :---: | :---: | :--- |
| **1º** | `Potential()` | 201 | 2.88 s | **67.92%** | $O(N^2)$ | `src/MD.cpp:460` |
| **2º** | `computeAccelerations()` | 202 | 1.18 s | **27.83%** | $O(N^2)$ | `src/MD.cpp:492` |
| **3º** | Overhead / Biblioteca (`_init`) | — | 0.18 s | 4.25% | — | Sistema |
| **4º** | `VelocityVerlet()` | 201 | 0.00 s | < 0.01% | $O(N)$ | `src/MD.cpp:527` |
| **5º** | `Kinetic()` | 201 | 0.00 s | < 0.01% | $O(N)$ | `src/MD.cpp:436` |
| **6º** | `MeanSquaredVelocity()` | 201 | 0.00 s | < 0.01% | $O(N)$ | `src/MD.cpp:414` |
| **7º** | `initialize()` / `initializeVelocities()`| 1 | 0.00 s | < 0.01% | $O(N)$ | `src/MD.cpp:345` |

---

## 2. Análise Detalhada dos Gargalos

### 🔴 Hotspot #1: `Potential()` (67.9% do tempo total)
- **Problema Algorítmico:** A função percorre um ciclo retangular completo de pares $(i, j)$ de $0$ a $N-1$ com um `if (j != i)`. Isso gera $N(N-1)$ iterações por chamada! Como o potencial de Lennard-Jones é simétrico ($V_{ij} = V_{ji}$), o código está a fazer o dobro das operações necessárias.
- **Problema Aritmético:** Dentro do ciclo interior, são invocadas as funções `pow(quot, 12.)` e `pow(quot, 6.)`. A função `pow` de vírgula flutuante é ordens de grandeza mais lenta do que multiplicações explícitas (`q2 = q*q`, `q6 = q2*q2*q2`, etc.).
- **Oportunidade para o E2:**
  1. *Otimização sequencial:* Reduzir o ciclo para triangular ($j = i+1 \dots N-1$) e multiplicar o resultado final por 2, eliminando 50% dos cálculos; substituir `pow` por multiplicações.
  2. *Paralelização OpenMP:* Paralelizar o ciclo exterior com `#pragma omp parallel for reduction(+:Pot)`.

---

### 🔴 Hotspot #2: `computeAccelerations()` (27.8% do tempo total)
- **Problema Algorítmico:** Percorre todas as combinações de pares distintos $\frac{N(N-1)}{2}$ para calcular forças de Lennard-Jones e atualizar a aceleração $a[i]$ e $a[j]$ (3ª Lei de Newton).
- **Problema Aritmético:** Utiliza `pow(rSqd, -7)` e `pow(rSqd, -4)`.
- **Desafio de Concorrência para o E2 (Data Races):**
  - Diferentes threads a processar pares distintos $(i, j)$ tentam escrever concorrentemente em `a[i][k]` e `a[j][k]`.
  - **Não usar `critical`** (destruiria a escalabilidade).
  - Estratégias recomendadas: buffers de acelerações privados por thread combinados no fim (privatização), ou ciclo completo com escrita privada sem a 3ª Lei de Newton, ou `#pragma omp atomic`.

---

### ⚪ Funções Restantes ($O(N)$)
- `VelocityVerlet()`, `Kinetic()`, `MeanSquaredVelocity()` processam vetores de tamanho $N$ e representam conjuntamente menos de **0.1%** do tempo total da versão sequencial.
- Na fase inicial, não requerem paralelização prioritária. Contudo, quando o kernel $O(N^2)$ for acelerado por 48 threads, estas funções podem tornar-se o teto de Amdahl e deverão ser paralelizadas com `#pragma omp parallel for`.

---

## 3. Estimativa Teórica pela Lei de Amdahl

Com a fração paralelizável inicial $f \approx 0.9575$ (95.75% em `Potential` e `computeAccelerations`):

$$S(p) = \frac{1}{(1-f) + \frac{f}{p}}$$

- Para $p = 16$ cores: $S(16) \approx 9.77\times$
- Para $p = 48$ cores: $S(48) \approx 16.01\times$
- Speedup máximo teórico ($p \to \infty$): $S_{max} = \frac{1}{1 - 0.9575} \approx 23.5\times$

> 💡 **Nota Estratégica:** Se o E2 paralelizar também os ciclos $O(N)$ de `VelocityVerlet` e as reduções de energia, a fração paralelizável sobe para $f > 0.999$, elevando o teto teórico na Deucalion (48 núcleos) para perto de $40\times$!

---

## 4. Recomendações Imediatas para o Elemento 2 (E2)

1. **Prioridade 1:** Otimizar e paralelizar `Potential()`.
   - Substituir `pow(quot, 12.)` e `pow(quot, 6.)` por multiplicações.
   - Adicionar `#pragma omp parallel for reduction(+:Pot) schedule(guided)` ou `schedule(dynamic)`.
2. **Prioridade 2:** Otimizar e paralelizar `computeAccelerations()`.
   - Substituir `pow(rSqd, -7)` e `-4` por cálculo via inversos e multiplicações.
   - Implementar uma estratégia sem data races para os vetores de aceleração.
3. **Entrega de Baseline Sequencial Otimizada:** Assim que removeres os `pow()`, disponibiliza a versão sequencial para eu (E1) validar se a simulação mantém a mesma precisão física.
