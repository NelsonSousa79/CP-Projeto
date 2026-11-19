# Resultados de `gprof` — Abordagem Descartada

Estes ficheiros contêm os resultados do profiling preliminar executado **localmente** com o `gprof`.

## Razão da Descontinuação

O `gprof` apenas instrumenta o código do executável compilado (`MD.cpp`) e **não contabiliza o tempo gasto no interior de bibliotecas dinâmicas partilhadas** como a `libm.so` (onde reside a função `pow()`). Como mais de 95% do tempo real da simulação é gasto em `__pow()` / `__pow_finite` / `__exp1` da `libm`, as percentagens de tempo reportadas pelo `gprof` estavam **significativamente distorcidas**.

A contagem de chamadas (201 a `Potential()`, 202 a `computeAccelerations()`) estava correta; o erro residia exclusivamente nas percentagens de tempo self/total.

## Profiling Oficial

Os dados oficiais do profiling foram obtidos com `perf` (amostragem por contadores de hardware) diretamente no nó ARM A64FX da Deucalion (`cna0044`). Os resultados estão documentados em `profiling/relatorio_profiling.md`.
