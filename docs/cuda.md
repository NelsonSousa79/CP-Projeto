# Versão CUDA (Diogo)

Código em `pg64010_pg63948/src/MD_cuda.cu`. Estado a 26 de dezembro de 2026: escrita e validada em emulador, **ainda não medida numa GPU**.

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

**O que esperar, a confirmar com medições:**
- **Versão 2:** pode mudar pouco. No ciclo de pares, todas as threads leem o mesmo `j` ao mesmo tempo, por isso o acesso já é bom em AoS.
- **Versão 3:** pode ganhar pouco na A100, que já guarda as leituras da memória global na cache L1.
- **Versão 4:** deve notar-se mais com N pequeno, onde os custos fixos por passo pesam mais.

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

## Falta

1. Conta GPU na Deucalion.
2. Correr `quick`, depois `full`.
3. Com os resultados: roofline, ocupação da GPU e o N a partir do qual ganha ao nó ARM.
4. Escrever a secção do relatório e os slides.
