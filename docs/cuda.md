# Versão CUDA (Diogo)

Código em `pg64010_pg63948/src/MD_cuda.cu`. Medida numa A100 da Deucalion a 28 de dezembro de 2026: 540 execuções, todas validadas.

## Desenho

**Divisão do trabalho.** Há uma thread CUDA por átomo. A thread `i` percorre todos os `j ≠ i` e só escreve `a[i]` e `pot[i]`, por isso não há data races.

**Porque não o ciclo triangular da fase 1.** O ciclo `i < j` faz metade dos pares, mas escreve também em `a[j]`. Com milhares de threads, isso exigiria operações atómicas ou uma cópia de `a` por thread. Aceitamos o dobro dos pares, e o fator de `Epot` passa de 8 para 4 porque cada par conta duas vezes.

**Dados na GPU.** As posições, velocidades e acelerações vão uma vez para a GPU e ficam lá. A integração também corre na GPU. Em cada passo só voltam somas: energia potencial, velocidades ao quadrado e pressão.

**Kernels por passo:** `kickDrift` (posições e meia velocidade), `forces`, `kickWalls` (resto da velocidade e paredes) e a redução.

## As quatro versões

Cada uma acrescenta uma só alteração, para medir o efeito de cada otimização. Escolhe-se com `VARIANT`.

| `VARIANT` | Alteração | O que se quer saber |
|:--|:--|:--|
| 1 (G1) | Versão simples: dados em AoS, `thrust::reduce` | Ponto de partida |
| 2 | Dados em SoA | Se o acesso contíguo à memória global compensa |
| 3 | Blocos de átomos em memória partilhada | Se compensa ler de lá em vez da memória global |
| 4 (G2) | Redução própria, com as três somas num só kernel | Se três reduções e três cópias por passo pesam |

## Resultados

Medianas de 5 repetições numa A100 (job 2385372), só o ciclo. Tudo sai de `python3 scripts/analyze_cuda.py`.

| N | V1 | V2 | V3 | V4 | V4, bloco 64 | V4, bloco 128 | V4, bloco 512 |
|--:|--:|--:|--:|--:|--:|--:|--:|
| 5000 | 0,276 | 0,220 | 0,215 | 0,200 | 0,179 | **0,176** | 0,300 |
| 7071 | 0,373 | 0,360 | 0,291 | 0,276 | 0,247 | **0,241** | 0,417 |
| 10000 | 0,520 | 0,409 | 0,399 | 0,383 | 0,342 | **0,335** | 0,584 |
| 14142 | 0,712 | 0,623 | 0,550 | **0,536** | 0,572 | 0,567 | 0,820 |
| 20000 | 1,024 | 0,791 | 0,765 | **0,750** | 0,804 | 0,796 | 1,153 |
| 40000 | 2,542 | 2,449 | 2,479 | 2,464 | 2,083 | **2,072** | 2,293 |

Tempos em segundos. V1 a V4 com blocos de 256 threads.

### Efeito de cada otimização

- **SoA (V2):** de 4% a 30% mais rápida do que a V1. Esperávamos pouca diferença, e a causa ainda não foi medida.
- **Memória partilhada (V3):** 2 a 3% com N = 5000, 10000 e 20000. Só rende mais com 7071 e 14142, onde a V2 perde desempenho. Com 40000 é 1% mais lenta. É coerente com a cache L1 da A100 já servir bem as leituras da memória global.
- **Redução própria (V4):** a redução baixa de 0,020 s para 0,0035 s. Como é um custo fixo por passo, nota-se com N = 5000 (7% do ciclo) e quase nada com 40000.
- **As forças ocupam mais de 85% do ciclo** em todos os casos medidos.

### Ocupação da GPU

A A100 tem 108 multiprocessadores. O tempo por átomo depende sobretudo de quantas threads recebe o mais carregado, e não do tamanho do bloco em si:

| Threads no multiprocessador mais carregado | Tempo de ciclo por átomo |
|--:|--:|
| 64 a 128 | 34 a 36 µs |
| 192 a 256 | 38 a 41 µs |
| 384 | 52 µs |
| 512 | 57 a 62 µs |

- **Enquanto há multiprocessadores com folga, o tempo cresce com N e não com N².** Os átomos novos correm em paralelo com os outros, e cada thread só tem mais trabalho porque percorre mais `j`.
- **Explica os saltos.** Com blocos de 128, 10000 átomos dão 79 blocos (um por multiprocessador), mas 14142 dão 111, mais do que 108. Alguns multiprocessadores ficam com dois, e o tempo por átomo sobe de 33,5 para 40,1 µs. Com blocos de 256, o mesmo acontece entre 20000 e 40000.
- **Bloco escolhido: 128.** Ganha em 4 dos 6 tamanhos. Com 14142 e 20000, o de 256 é cerca de 6% melhor.

### GPU contra os nós ARM

V4 com blocos de 128 contra a M1 do Nelson (`benchmarks/fase2_mpi.csv`, ramo `f2/mpi`), só o ciclo:

| N | 1 GPU | 1 nó ARM | 8 nós ARM | GPU contra 1 nó |
|--:|--:|--:|--:|--:|
| 5000 | 0,176 s | 0,720 s | 0,200 s | 4,1× |
| 10000 | 0,335 s | 2,588 s | 0,469 s | 7,7× |
| 20000 | 0,796 s | 9,813 s | 1,504 s | 12,3× |
| 40000 | 2,072 s | 38,209 s | 5,266 s | 18,4× |

- **No tempo total com N = 5000** a vantagem sobre 1 nó baixa para 1,5× (0,487 s contra 0,735 s), porque a GPU gasta cerca de 0,3 s fora do ciclo, quase tudo a criar o contexto. O total do ARM não inclui o `MPI_Init`.

### A partir de que N compensa a GPU

Tempo total (V4 com blocos de 128, job 2385487) contra a versão OpenMP da fase 1 num nó ARM com 48 threads (job 2385488). Medianas de 5 repetições, todas validadas:

| N | 1 GPU | 1 nó ARM | Mais rápida |
|--:|--:|--:|:--|
| 2000 | 0,388 s | 0,207 s | ARM, 1,9× |
| 2500 | 0,381 s | 0,268 s | ARM, 1,4× |
| 3000 | 0,403 s | 0,421 s | GPU, 1,04× |
| 3500 | 0,413 s | 0,595 s | GPU, 1,4× |
| 4000 | 0,429 s | 0,741 s | GPU, 1,7× |
| 5000 | 0,468 s | 0,724 s | GPU, 1,5× |

- **No tempo total, a GPU compensa a partir de cerca de 3000 átomos.** Com 3000 ganhou em todas as repetições, e com 2500 perdeu em todas.
- **Só no ciclo, a GPU é mais rápida em todos os tamanhos medidos** (2,4× com N = 2000). Com N pequeno perde no total por causa dos cerca de 0,3 s fora do ciclo.
- **O valor de 3000 é o da nossa versão OpenMP tal como está.** Com N = 3000, 3500 e 4000 ela perde tempo por causa da posição dos dados em memória (secção seguinte). Sem essa perda, estimamos que a GPU só compensaria a partir de cerca de 3500 átomos.

### Porque é que N = 4000 é mais lento do que N = 5000 no ARM

Teste `scripts/diag_omp_arm.sh` (job 2386384, 71 configurações, 3 repetições). Com a cópia privada de `a[]` na pilha, como em `MD.cpp`, o que decide o tempo por par é a distância D entre essa cópia e `r[]`, módulo 4 KiB:

| Distância de D ao múltiplo de 4 KiB mais próximo | Tamanhos N | Tempo por par |
|:--|:--|--:|
| até 304 bytes | 3500, 4000, 4500, 7250, 7750 | 0,31 a 0,35 ns |
| 448 bytes ou mais | os outros 20, entre 2000 e 8000 | 0,23 a 0,28 ns |

- **A causa é a posição em memória, não o tamanho.** N = 3750 e 4250 são normais, e N = 4000, entre os dois, é cerca de 43% mais lento. O excesso está no ciclo de pares, não na soma das cópias.
- **Mecanismo provável.** O A64FX faz esperar uma leitura que pareça depender de uma escrita ainda em curso (*store fetch interlock*). Na primeira verificação compara só os bits 11 a 0 do endereço, e nas instruções `ld3d`/`st3d` compara linhas de cache inteiras de 256 bytes. Com D perto de um múltiplo de 4 KiB, a leitura de `r[j]` espera pela escrita da cópia de `a[]` da iteração anterior, e as divisões deixam de se sobrepor. Fonte: guia de programação do A64FX, da Fujitsu, secção *SFI*. Não medimos os contadores do processador.
- **Muda com N** porque a cópia fica na pilha, num endereço que desce 24 bytes por átomo. O programa real tem outro D, e por isso os tamanhos lentos (3000, 3500 e 4000) não são exatamente os do teste.
- **O primeiro varrimento no heap não servia de prova:** usou só desvios na zona lenta. O teste seguinte cobre os 4 KiB.

Confirmação no programa real, `scripts/diag_pos_arm.sh` (job 2386465, 3 repetições, 102 execuções validadas). Só se desloca `r[]` dentro de uma página de 4 KiB; os cálculos e o ciclo são os mesmos:

| N | `r[]` numa posição boa | `r[]` numa posição má | Programa original |
|--:|--:|--:|--:|
| 4000 | 0,495 s | 0,66 s | 0,78 s (0,72 s no job 2385488) |
| 5000 | 0,719 s | 0,98 s | 0,718 s |

- **A posição em memória está confirmada como causa.** N = 4000 baixa para cerca de 0,50 s em 12 das 16 posições, e N = 5000 fica 36% mais lento nas posições más. O mecanismo exato continua a ser uma dedução.
- **As zonas lentas ficam desfasadas como previsto:** 3840, 0 e 256 bytes com N = 4000, e 256, 512 e 768 com N = 5000. Mais 1000 átomos deslocam a cópia na pilha 24000 bytes, que são 576 bytes módulo 4 KiB.
- **Com a cópia no heap e N fixo dá o mesmo:** 0,25 ns por par entre D = 640 e 3712 bytes, e 0,30 a 0,41 ns no resto (N = 4000).
- **Os resultados com N = 5000 não são afetados:** o programa original está numa posição boa.
- **Por explicar:** o original com N = 4000 é mais lento do que a pior das 16 posições testadas (passos de 256 bytes), e variou 9% entre repetições.
- **Correção possível, não aplicada:** pôr a cópia de cada thread num buffer próprio, a 2 KiB de `r[]` módulo 4 KiB.

## Pormenores para a defesa

- **Threads sem átomo.** Se N não for múltiplo do bloco, o último bloco tem threads a mais. Nas versões 3 e 4 não podem sair mais cedo, porque ainda carregam dados para a memória partilhada e têm de chegar às barreiras.
- **Duas barreiras por bloco de átomos.** A primeira garante que os dados estão todos carregados. A segunda garante que ninguém os substitui enquanto outra thread ainda os lê.
- **Redução sem atómicas.** A aula usa um `atomicAdd` por bloco. Aqui cada bloco escreve o seu subtotal e o CPU soma-os (20 blocos com N = 5000). O resultado é sempre igual entre execuções, e o `atomicAdd` com `double` não existe na K20.
- **Tempo do ciclo.** O cálculo inicial das forças termina antes de o cronómetro do ciclo arrancar.

## Compilar e correr

```bash
make md_cuda && ./md_cuda 5000 < inputdata.txt
```

Opções do `make`: `VARIANT` (1 a 4), `BS` (threads por bloco, potência de 2) e `GPU_ARCH` (`sm_80` para a A100, `sm_35` para a K20 do SeARCH). Depois de mudar uma opção, fazer `make clean`.

Na Deucalion, a partir da raiz do repositório:

```bash
sbatch -A <conta terminada em g> scripts/job_gpu.sh 5000
```

```bash
sbatch -A <conta terminada em g> scripts/bench_cuda.sh quick
```

```bash
sbatch -A <conta terminada em g> scripts/bench_cuda.sh full
```

A campanha grava em `benchmarks/cuda_<job>/`: `results.csv`, no formato combinado, e `phases.csv`, com o tempo de contexto, envio, forças, integração e redução.

Para N > 5000, a validação usa a pasta `refs/`, gerada pelo Nelson na Deucalion. Um N sem referência fica com `SEM_REF`.

## Testes feitos sem GPU

O emulador corre cada thread CUDA como uma fibra no CPU, com barreiras e memória partilhada por bloco. Confirma a lógica e os números. **Não diz nada sobre desempenho.**

| Teste | Resultado |
|:--|:--|
| Compilar com `nvcc` 11.8 para `sm_80` e `sm_35` | As 4 versões compilam |
| N = 5000 contra `baseline_seq/`, 4 versões | Aprovado, erro relativo máximo na energia de 5,3 × 10⁻¹³ |
| N = 7071 contra a referência da Deucalion, versão 4 | Aprovado, 1,7 × 10⁻¹³ |
| N = 7071, 10000 e 14142 contra as referências da Deucalion, versão 1 | Aprovado, no máximo 1,1 × 10⁻¹³ |
| N = 100, 1000 e 1999, blocos de 64 a 512 | Aprovado, energia igual à da versão OpenMP |
| Threads em ordem inversa e aleatória, 4 versões | Resultados iguais byte a byte |
| Retirar uma barreira de propósito | Detetado: validação falha |
| Deixar sair as threads sem átomo de propósito | Detetado: barreiras não coincidem |

## Limite da conta GPU

Cada GPU conta sempre como 32 CPUs, mesmo pedindo menos. O limite de 1920 minutos de CPU por utilizador equivale a 60 minutos de GPU, e um job só arranca se o tempo pedido couber no que resta. Comando usado:

```bash
sbatch -A f202500010hpcvlabuminhog -p dev-a100-40 --cpus-per-task=1 -t 00:40:00 scripts/bench_cuda.sh full
```

## Falta

1. Roofline.
2. Escolher a versão do `make run`, depois de medido o `t_total` do MPI com o `MPI_Init`. A omissão do `Makefile` ainda é `BS=256`.
3. Escrever a secção do relatório e os slides.

## Medições com N pequeno

As referências `refs/N_2000` a `refs/N_4000` vêm do código sequencial original (commit `747b3e5`), só com N alterado. A versão OpenMP da fase 1 coincide com todas (diferença relativa máxima na energia de 6,3 × 10⁻¹³).

Na raiz do repositório, na Deucalion. Na GPU, cerca de 5 minutos:

```bash
N_LIST="2000 2500 3000 3500 4000 5000" sbatch -A f202500010hpcvlabuminhog -p dev-a100-40 --cpus-per-task=1 -t 00:10:00 scripts/bench_cuda.sh full
```

Num nó ARM, com a versão OpenMP da fase 1, cerca de 1 minuto:

```bash
sbatch scripts/bench_omp_arm.sh
```

Compara-se o `t_total` das duas. Nenhuma usa MPI, por isso a comparação não depende do `MPI_Init`.
