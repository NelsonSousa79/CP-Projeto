# Mapa de Dependências — Passo (ii)
**Elemento 2 (`pg63948`)** · Programa analisado: `pg64010_pg63948/src/MD.cpp` (versão original)

---

## 1. Estrutura de um passo temporal

```text
main: for (i = 0; i <= NumTime; i++)            ← SEQUENCIAL (r, v, a passam de um passo para o seguinte)
 │
 ├─ VelocityVerlet()                              MD.cpp:531
 │   ├─ (A) r += v·dt + ½a·dt² ; v += ½a·dt       :541   por partícula, independente
 │   │        ── barreira: (B) lê TODAS as posições r[j] ──
 │   ├─ (B) computeAccelerations()                :496   O(N²), conflitos de escrita em a[]
 │   │        ── barreira: (C) precisa de a[] completo ──
 │   ├─ (C) v += ½a·dt                            :552   por partícula, independente
 │   └─ (D) paredes elásticas: v *= -1, psum +=   :559   por partícula + redução psum
 │                                                       (C e D podem fundir-se: mesmo i, mesmo j)
 ├─ MeanSquaredVelocity()   :418   lê v → redução escalar
 ├─ Kinetic()               :440   lê v → redução escalar
 ├─ Potential()             :464   lê r → redução escalar, O(N²)
 └─ Tavg += …, Pavg += …, fprintf(ofp, …)   :329-332   acumulação entre passos + I/O ordenado
```

Entre (B) e `Potential()` só se alteram velocidades (C, D): as posições `r` são as mesmas.
Logo, a energia potencial pode ser calculada **no mesmo ciclo de pares** que as forças.

---

## 2. Tabela de dependências

| # | Região (linha) | Leituras | Escritas | Dependência / conflito | Consequência para OpenMP |
|:-:|:--|:--|:--|:--|:--|
| 1 | Ciclo temporal `main` (:289) | `r, v, a` do passo anterior | `r, v, a, Tavg, Pavg`, ficheiro | **Verdadeira (RAW) entre passos** | Não paraleliza. Paralelismo só **dentro** de cada passo. |
| 2 | (A) posições/velocidades (:541) | `r[i], v[i], a[i]` | `r[i], v[i]` | Nenhuma entre partículas | `omp for` direto (pode usar `collapse(2)` ou `simd`). |
| 3 | (A) → (B) | — | — | (B) lê `r[j]` de **todas** as partículas | **Barreira obrigatória** entre (A) e (B). |
| 4 | (B) zerar `a` (:502) | — | `a[i]` | Nenhuma | `omp for`; desnecessário se se usar `reduction` ou buffers privados. |
| 5 | (B) ciclo de pares `i<j` (:507) | `r[i], r[j]` (só leitura) | `a[i] +=`, `a[j] -=` | **Conflito de escrita**: iterações `i` diferentes atualizam o mesmo `a[j]` | **Data race** se paralelizado sem proteção → `reduction(+:a[:N][:3])`, buffers privados por thread, `atomic` ou ciclo completo por partícula. |
| 6 | (B) temporários `rij, rSqd, f` (:498) | — | — | Declarados fora do ciclo → partilhados por omissão | Têm de ser **privados** (declarar dentro do ciclo / `default(none)`). |
| 7 | (B) carga por iteração | — | — | Iteração `i` tem `N−1−i` pares | **Desequilíbrio de carga** → `schedule(dynamic/guided)` ou emparelhar `i` com `N−1−i`. |
| 8 | (B) → (C) | — | — | (C) usa `a[i]` final | **Barreira obrigatória** (incluindo a combinação dos buffers privados). |
| 9 | (C) + (D) velocidades e paredes (:552, :559) | `r[i], v[i], a[i]` | `v[i]`, `psum` | Independente por partícula; `psum` é acumulador global | `omp for reduction(+:psum)`; (C) e (D) fundem-se num só ciclo. |
| 10 | `MeanSquaredVelocity` / `Kinetic` (:418, :440) | `v` | `vx2, vy2, vz2`, `kin` | Reduções escalares | `reduction(+:…)`; podem fundir-se (`KE = m·N·mvs/2`). |
| 11 | `Potential` (:464) | `r` (só leitura) | `Pot` | Redução escalar; percorre **pares ordenados** `i≠j` (cada par conta 2×) | `reduction(+:Pot)`; ou fundir em (B) com `Pot += 8·(r⁻¹² − r⁻⁶)` por par `i<j`. |
| 12 | `Tavg`, `Pavg`, `fprintf` (:329-332) | escalares do passo | acumuladores, ficheiro | Acumulação entre passos + ordem do output | Fica sequencial (custo desprezável). |
| 13 | `initializeVelocities` / `gaussdist` (:587, :652) | estado de `rand()` e `static` | `v` | **Estado do gerador partilhado** (`rand`, `static available/gset`) | Fica sequencial para manter a mesma sequência aleatória; executa uma vez (< 0.01%). |

---

## 3. Conclusões para a implementação

1. **O único ciclo com interesse em paralelizar é o de pares** (`computeAccelerations` + `Potential`, ~99.7% do tempo). Os restantes ciclos O(N) podem ser paralelizados se, depois da otimização sequencial, passarem a ter peso.
2. **O problema central é a escrita concorrente em `a[j]`** (linha 5 da tabela). As alternativas a avaliar:
   - redução de arrays / buffers privados por thread (sem sincronização no ciclo, custo de memória O(p·N) e de combinação);
   - ciclo completo `j≠i` por partícula (cada thread só escreve `a[i]`, sem conflitos, mas com o dobro das interações);
   - `atomic` em `a[j]` (simples, mas com muita contenção — referência negativa).
3. **São necessárias duas barreiras por passo**: (A)→(B) e (B)→(C). Tudo o resto pode ficar numa única região paralela por passo, com `nowait` onde não houver dependência.
4. **Fusão `Potential` + forças é válida**, porque `r` não muda entre as duas chamadas; atenção ao **fator 2**: o original soma pares ordenados, por isso no ciclo triangular usa-se `8·ε` e não `4·ε`.
5. **Reproduzibilidade numérica:** reduções paralelas mudam a ordem das somas em vírgula flutuante. Os resultados não serão bit a bit iguais; a validação usa as tolerâncias acordadas com o E1.
