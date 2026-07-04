# nQueensFast

Fast N-Queens solver in Nim using MiniSat as backend. The CNF is generated
into a memory buffer and streamed straight into minisat's stdin
(`/dev/stdin`); the result is read back from a tmpfs file in `/dev/shm`.
Nothing touches disk, so no gzip is needed anywhere in the pipeline.

## Build & run

```
nim c src/nqueens.nim
./src/nqueens 8                  # print a solution board
./src/nqueens 200 --print=compact
./src/nqueens 150 --bench        # timing breakdown (gen/solve/parse)
```

Run `./src/nqueens -h` for all options.

## Base encoding

Variable `x[i][j]` = "queen on row i, column j" (`i*n + j + 1`).

- **rows**: exactly-one — at-least-one clause + at-most-one (AMO)
- **columns**: AMO only. Column at-least-one is implied: the rows place
  exactly n queens, so by pigeonhole an empty column would force another
  column to hold two queens, violating its AMO.
- **diagonals / anti-diagonals**: AMO only (diagonals may be empty).

Two AMO schemes are implemented:

- **pairwise**: `(-a ∨ -b)` for every pair — O(k²) clauses, no aux vars,
  propagates instantly on the original queen variables.
- **Sinz sequential** (ladder): k-1 aux vars, ~3k clauses — tiny CNF, but
  the solver now also branches on ladder variables that carry no
  geometric meaning.

## How we got to the fast encoding

**Step 1 — pairwise vs Sinz everywhere.** Pairwise CNF explodes in size
(N=200: 13.3M clauses, 205 MB vs Sinz's 475k clauses, 7.8 MB) yet solves
*much* faster: at N=100 Sinz takes 11.4 s vs pairwise 2.4 s, and from
N=150 Sinz times out entirely. Propagation strength beats CNF size.

**Step 2 — can we prune clauses?** No: the pairwise CNF contains zero
redundant clauses. Every binary clause forbids exactly one pair of squares,
no other clause covers that pair, and each conflicting pair of squares lies
in exactly one constraint group (two squares can share a row *or* a column
*or* a diagonal, never two of them). MiniSat's preprocessor also finds
nothing to eliminate. So "pruning" has to mean *choosing a different AMO
scheme per constraint group*, not deleting clauses.

**Step 3 — hybrid split.** The row/col groups are the giants (2n groups of
size n → the n³ bulk of the clauses); diagonals are many but smaller. Also,
rows have an at-least-one clause that keeps propagation flowing through a
Sinz ladder, while diagonals live purely off AMO strength. That suggests:

- `hybrid` — Sinz on rows+cols, pairwise on diagonals
- `hybridrev` — pairwise on rows+cols, Sinz on diagonals

**Results** (solve ms, median of 2 runs, minisat defaults, 120 s timeout):

| N | pairwise | sinz | hybrid | hybridrev |
|---|---|---|---|---|
| 50 | 173 | 194 | **168** | 168 |
| 100 | 2434 | 11391 | **1513** | 2080 |
| 150 | 12276 | timeout | **5793** | 9751 |
| 200 | 39325 | timeout | 73698 | **32781** |
| 250 | 114753 | timeout | timeout | **72048** |
| 300 | timeout | timeout | timeout | timeout |

The optimal encoding **flips at N≈150–200**: hybrid wins below (2.1× over
pairwise at N=150), hybridrev wins above (1.6× at N=250). Pure pairwise is
never optimal past N=32; pure Sinz is never optimal past N=16. The default
`--enc=auto` picks hybrid for N≤150 and hybridrev above.

CNF size at N=200: pairwise 205 MB, hybridrev 127 MB, hybrid 86 MB,
sinz 7.8 MB.

## Other notes

- CNF generation uses a hand-rolled integer-to-buffer writer into a
  pre-sized string; generation is 1–2 % of total time even for the 200 MB
  pairwise CNF (~1 s at N=200).
- MiniSat with the default seed is deterministic — 1–2 repetitions per
  measurement suffice; residual variance is OS scheduling noise.
- Benchmark caveat: `bench/run.sh` wraps runs in shell `timeout`, which
  kills the wrapper but can orphan the minisat child (it keeps burning CPU
  into later measurements). The sibling project passes `-cpu-lim` to
  minisat instead, which is the cleaner fix.
- minisat exit codes: 10 = SAT, 20 = UNSAT.

## Future ideas (see also idees_nqueens.txt)

- Tune minisat parameters. In the sibling Wang-tiles project
  (`../wangTilesFast`), `-var-decay=0.85 -rfirst=2000` (decay faster,
  restart less) gave ~2.3× geomean on satisfiable structured instances;
  the same direction is worth trying here.
- Clause-necessity experiment: removing any single pairwise clause admits
  an assignment with two attacking queens on exactly that pair, so all
  clauses are provably necessary — matches what Step 2 found analytically.
- Odd/even N structure, symmetry breaking (e.g. forcing the row-0 queen
  into the left half) — untested; symmetry breaking usually pays off more
  on UNSAT instances than on satisfiable ones like these.

## Layout

- `src/nqueens.nim` — solver (encoder + minisat runner + verifier)
- `bench/run.sh` — encoding sweep; `bench/final.txt` — main results
- `bench/sizes.sh` / `sizes.txt` — CNF size comparison
- `bench/results.{csv,ods}` — spreadsheet of results
