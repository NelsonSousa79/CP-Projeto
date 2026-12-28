# Versão MPI + OpenMP: resultados e explicação

Valores: medianas de 5 repetições em nós ARM da Deucalion, 1 processo × 48 threads por nó, só o ciclo (`t_ciclo`). Todos saem de `python3 scripts/analyze_mpi.py`.

## Escalabilidade forte da M1

| N | 1 nó | 2 nós | 4 nós | 8 nós | Eficiência com 8 |
|--:|--:|--:|--:|--:|--:|
| 5000 | 0,720 s | 0,420 s | 0,270 s | 0,200 s | 45% |
| 10000 | 2,588 s | 1,370 s | 0,765 s | 0,469 s | 69% |
| 20000 | 9,813 s | 5,055 s | 2,683 s | 1,504 s | 82% |
| 40000 | 38,209 s | 19,436 s | 10,014 s | 5,266 s | 91% |

## O que limita a escalabilidade

O tempo do ciclo divide-se em três partes:

`T(p) = (A/p + B) + T_com(p) + R`

- **`A/p`**: cálculo dos pares, dividido pelos nós. `A` cresce com N².
- **`B`**: parte de `computeAccelerations()` que não diminui com mais nós. Cada processo põe a zero e soma os buffers das suas 48 threads, com 3N valores cada, seja qual for o número de processos.
- **`T_com(p)`**: `MPI_Allreduce`, medido no processo 0. Inclui a espera pelo processo mais lento.
- **`R`**: tudo o resto do passo: integração, energia cinética e escrita.

Ajustando `calc_s` a `A/p + B`, o erro máximo é de 0,5%:

| N | A | B | R (1 nó) | R (8 nós) | T_com (8 nós) |
|--:|--:|--:|--:|--:|--:|
| 5000 | 0,627 s | 0,050 s | 0,044 s | 0,045 s | 0,026 s |
| 10000 | 2,478 s | 0,070 s | 0,057 s | 0,049 s | 0,043 s |
| 20000 | 9,732 s | 0,108 s | 0,051 s | 0,069 s | 0,120 s |
| 40000 | 38,369 s | 0,137 s | 0,055 s | 0,080 s | 0,288 s |

**Com N = 5000, o limite principal não é a rede.** Com 8 nós, o ciclo ideal seria 0,090 s e o medido é 0,200 s. Dos 0,110 s a mais, cerca de 0,044 s vêm de `B`, 0,039 s de `R` e 0,024 s da comunicação. A métrica de Karp-Flatt confirma-o: fica em 0,17 com 2, 4 e 8 nós. Se a comunicação dominasse, subiria com o número de nós.

**Com N = 40000**, `A/p` cresce com N² e as outras parcelas crescem muito menos, por isso a eficiência sobe para 91%. Aqui a comunicação já é a maior das perdas.

### De onde vem `R`

`R` não é trabalho por átomo: com 1 nó e 8 vezes mais átomos, passa só de 0,044 s para 0,055 s. É sobretudo um custo fixo de cerca de 0,22 ms por passo. A explicação provável é abrir e fechar as quatro regiões paralelas de cada passo (duas na integração, uma na velocidade média e uma na energia cinética) com 48 threads.

**Por confirmar em ARM.** `integ_s` mede essas quatro regiões e `merge_s` mede a soma dos buffers. Num PC x86 com 16 threads, `integ_s` cobriu praticamente todo o `R`, ou seja, a escrita não pesa. Se a nova campanha der o mesmo, a melhoria a testar é juntar regiões paralelas.

## Escalabilidade fraca (N cresce com √p)

De 1 para 8 nós o ciclo sobe de 0,720 s para 0,855 s (eficiência de 84%). O cálculo sobe só 0,043 s e a comunicação 0,088 s, porque a mensagem cresce com N e há mais nós.

## M1 contra M2 (2 nós)

A M2 demora entre 1,44 (N = 5000) e 1,77 vezes (N = 20000) o tempo da M1. Calcula cada par duas vezes. A comunicação é de 0,01 a 0,05 s nas duas, por isso evitar o `Allreduce` das acelerações não compensa. A razão aproxima-se de 2 quando N cresce, porque os custos fixos pesam menos.

## 1 × 48 contra 4 × 12 (1 nó)

Um processo por CMG é 10% mais rápido com N = 5000, mas 5% mais lento com N = 40000. A soma entre processos cresce de 0,015 s para 0,75 s.

## Medições: o que mudou na v2

| | 1.ª campanha (`fase2_mpi*.csv`) | v2 (`fase2_mpi_v2*.csv`) |
|:--|:--|:--|
| `t_total` | Começa depois do `MPI_Init` | Inclui o `MPI_Init` |
| Validação | Só a repetição 1. As outras estão marcadas `NV` | Todas as repetições |
| Colunas novas | | `init_s`, `merge_s`, `integ_s` |

- `t_ciclo` tem a mesma definição nas duas campanhas.
- **O `t_total` da 1.ª campanha não se pode comparar com o da versão CUDA**, que inclui a criação do contexto. A escolha da versão do `make run` precisa da v2.
- Nenhum dos dois totais inclui o lançamento do processo pelo `srun`.

Para medir a v2, na raiz do projeto:

```bash
sbatch scripts/bench_mpi_arm.sh
sbatch scripts/bench_mpi_8nodes.sh
```

Lançar o segundo só depois de o primeiro acabar: os dois compilam e escrevem na mesma pasta.
