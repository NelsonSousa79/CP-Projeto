# Fase 2: divisão do trabalho

**Entrega:** 11 de janeiro de 2027, 23:59. **Defesa:** 13 a 15 de janeiro (7 min de slides + 10 min de discussão).
**Atenção:** o teste escrito é a 8 de janeiro, três dias antes da entrega.

## Divisão (decidida a 23 de dezembro de 2026)

Seguimos a opção iii) do enunciado (combinação de OpenMP, MPI e CUDA), com duas versões independentes. Cada um faz uma do princípio ao fim: código, medições, explicação e slides.

| | Diogo (pg63948) | Nelson (pg64010) |
|:--|:--|:--|
| **Versão** | CUDA, 1 GPU | MPI + OpenMP, vários nós ARM |
| **Porquê** | O kernel parte da V2 da fase 1, que é dele | Parte dos scripts SLURM e das campanhas, que são dele |
| **Pergunta a responder** | A partir de que N compensa a GPU? | Até quantos nós escala, e o que o limita? |

Cada um tem uma versão completa porque na defesa ambos têm de explicar código e resultados.

A implementação vale 20%. Testes, explicação dos resultados, relatório e apresentação valem os outros 80%, por isso o código fecha a 4 de janeiro.

## Primeiro passo: acesso à GPU

Na Deucalion, a última letra da conta indica a arquitetura: `a` = ARM, `x` = x86, `g` = GPU. Os nossos scripts usam `f202500010hpcvlabuminhoa`, que é só ARM.

- **Diogo, 23 de dezembro:** ver que contas temos (comando abaixo) e, se não houver nenhuma terminada em `g`, pedir acesso aos professores no mesmo dia.
- **Enquanto não houver acesso:** desenvolver na K20 do SeARCH, como no PL08 e no PL09. Não chega para a entrega, que tem de correr na Deucalion.
- **Se não houver acesso até 28 de dezembro:** abandonar CUDA e dividir a versão MPI + OpenMP. O Nelson fica com a comunicação MPI e a escalabilidade entre nós. O Diogo fica com o OpenMP dentro de cada processo, a afinidade e, se houver conta `x`, a comparação com nós x86.

```bash
sacctmgr show associations user=$USER format=account%40,partition%30
```

## Base comum (23 e 24 de dezembro)

Fazer isto antes de separar os ramos, para as duas versões serem comparáveis.

| Tarefa | Quem | Motivo |
|:--|:--|:--|
| **Feito:** N até 100000, com `./md 20000 < inputdata.txt` | Diogo | O programa terminava logo com N > 5000, e os testes precisam de vários tamanhos |
| **Feito:** linha `TIMING N=... total_s=... loop_s=...` no fim da saída (colunas `t_total` e `t_ciclo` do CSV) | Diogo | Os scripts medem o processo inteiro. Na GPU, o arranque do CUDA pode dominar com N = 5000 |
| Corrigir `validate.py` | Nelson | Devolve sempre código 0, mesmo quando falha, e aprova uma saída com 19 dos 201 passos |
| Gerar referências para N > 5000 com a versão OpenMP da fase 1 | Nelson | A `baseline_seq/` só cobre N = 5000 |
| Formato único de CSV: `versao,maquina,N,nos,processos,threads,rep,t_total,t_ciclo,commit,validacao` | Nelson | Permite juntar os resultados num só conjunto de gráficos |

## Diogo: CUDA

Ramo `f2/cuda`, ficheiro `src/MD_cuda.cu`. Os pontos 1 a 3 estão escritos e o script da campanha está pronto; falta medir numa GPU. Ver [cuda.md](cuda.md).

1. **G1, versão simples.** Uma thread por átomo `i`, a percorrer todos os `j ≠ i`, como a V2 (commit `4941570`). Cada thread só escreve o seu `a[i]`, logo não há data races. Faz o dobro dos pares, e o fator de `Epot` passa de 8 para 4.
2. **Tudo na GPU.** `r`, `v` e `a` ficam na GPU durante toda a simulação, incluindo a integração. Em cada passo só voltam ao CPU `Epot`, a energia cinética, a velocidade média e a pressão.
3. **G2, versão otimizada.** Dados em SoA, blocos de átomos em memória partilhada (PL09) e redução por bloco (aula de GPUs, parte 2). Medir cada alteração em separado.
4. **Medições.** N de 5000 a 40000, tamanho do bloco de threads (64, 128, 256, 512) e tempo de kernel separado do de transferências e arranque.
5. **Explicação.** Roofline da GPU, ocupação (5000 threads são poucas para uma A100) e o N a partir do qual a GPU ganha ao nó ARM.

**Pronto quando:** passa no `validate.py` com N = 5000, G1 e G2 estão medidas e há um gráfico de tempo em função de N contra a fase 1.

## Nelson: MPI + OpenMP

Ramo `f2/mpi`, ficheiro `src/MD_mpi.cpp`.

1. **M1, dados replicados.** Todos os processos têm todas as posições. O processo 0 lê a entrada, gera as velocidades e envia tudo com `MPI_Bcast`. Só ele escreve ficheiros.
2. **Divisão dos pares.** Manter o ciclo triangular e distribuir os `i` de forma cíclica (`i % p`), porque blocos contíguos ficariam desequilibrados. As acelerações e `Epot` somam-se com `MPI_Allreduce`, cerca de 120 KB por passo com N = 5000.
3. **M2, alternativa.** Ciclo completo com `MPI_Allgatherv` das posições: o dobro dos pares, mas sem somar acelerações. Comparar com a M1.
4. **Híbrido.** Comparar 1 processo × 48 threads com 4 × 12, um por CMG do A64FX. Na fase 1 a eficiência caiu de 90% (32 threads) para 78% (48), e isto testa se a causa é o tráfego entre CMGs.
5. **Medições.** Escalabilidade forte em 1, 2, 4 e 8 nós com N = 5000, 10000, 20000 e 40000. Escalabilidade fraca com N a crescer com √p (5000, 7071, 10000, 14142), porque o trabalho é O(N²).
6. **Explicação.** Tempo de cálculo e de comunicação em separado, desequilíbrio entre processos, Karp-Flatt e um modelo `T(p) = T_calc/p + T_allreduce(p)`.

**Pronto quando:** passa no `validate.py` com 1, 2, 4 e 8 nós e há gráficos de escalabilidade forte e fraca.

## Regras para os dois

- Não usar raio de corte nem listas de vizinhos: mudam os resultados físicos e a validação deixa de servir.
- 5 repetições por configuração, e só entram no CSV execuções validadas.
- Cada um revê o código do outro antes de 4 de janeiro, à procura de data races, e tem de o saber explicar.
- **Só se ambos acabarem até 3 de janeiro:** MPI + CUDA nas 4 GPUs de um nó, feito em conjunto.

## Entrega

| Parte | Quem |
|:--|:--|
| `Makefile`: `make` gera todos os executáveis e `make run` submete com `sbatch` | Nelson, com o alvo CUDA feito pelo Diogo |
| `package_submission.sh`: incluir os scripts de job e corrigir o filtro que rejeita qualquer nome com `md` | Nelson |
| Gráficos conjuntos (OpenMP, MPI, CUDA) | Nelson |
| Juntar e rever o relatório de 6 páginas | Diogo |
| Juntar os slides | Diogo |

**Cuidado com o `Makefile`:** os nós de login são x86. Compilar lá com `-march=native` gera um binário que não corre nos nós ARM. A versão ARM tem de ser compilada dentro de um job.

O `make run` deve lançar a versão mais rápida com N = 5000. Decide-se a 4 de janeiro, com os resultados.

### Relatório (6 páginas)

| Secção | Páginas | Quem |
|:--|:--:|:--|
| Introdução e resumo da fase 1 | 0,75 | Nelson |
| Desenho e implementação CUDA | 1,25 | Diogo |
| Desenho e implementação MPI + OpenMP | 1,25 | Nelson |
| Testes: máquinas, tamanhos e método | 0,5 | Nelson |
| Resultados e modelos | 1,5 | Cada um a sua versão |
| Comparação das versões e conclusão | 0,75 | Diogo |

### Slides (7 min)

Problema e fase 1 (1 min, Nelson), MPI (2,5 min, Nelson), CUDA (2,5 min, Diogo), comparação e conclusão (1 min, Diogo).

## Calendário

| Data | Diogo | Nelson |
|:--|:--|:--|
| 23–24 dez | Acesso à GPU, N > 5000, cronómetro | `validate.py`, referências, formato CSV |
| 26–30 dez | G1 validada | M1 validada em 2 nós |
| **28 dez** | **Decisão: há acesso à GPU?** | |
| 31 dez–3 jan | G2 e medições | M2, híbrido e medições |
| **4 jan** | **Código fechado**, revisão cruzada, escolha do `make run` | **Código fechado**, revisão cruzada, escolha do `make run` |
| 5–6 jan | Rascunho das suas secções | Rascunho das suas secções e gráficos |
| 7–8 jan | Teste escrito | Teste escrito |
| 9–10 jan | Juntar o relatório e os slides | Testar o zip na Deucalion a partir do zero |
| **11 jan** | Revisão final e **entrega até às 18h** | Revisão final |
| 12 jan | Ensaio conjunto, com perguntas sobre a parte do outro | Ensaio conjunto, com perguntas sobre a parte do outro |

## Fontes sobre a Deucalion

- [Jobs e contas](https://docs.macc.fccn.pt/jobs/)
- [Nós GPU](https://docs.macc.fccn.pt/jobs/gpu/)
- [Compilação para ARM](https://docs.macc.fccn.pt/compilation/)
