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

## MiniSat parameter tuning: defaults win

One-at-a-time sweep at N=150/hybrid (`bench/tune150.txt`), marginal
candidates re-validated at N=100/150/200 (`bench/tune_combos.txt`):

| config | solve @150 |
|---|---|
| **baseline (defaults)** | **6.7 s** |
| var-decay=0.999 / cla-decay=0.9999 | ±2 % (noise, confirmed across sizes) |
| var-decay=0.85 | 17.8 s |
| ccmin-mode=0 | 18.2 s |
| rnd-init | 25.2 s |
| rfirst=500 / no-pre | ~54 s |
| no-luby, rfirst=2000, phase-saving=1, ccmin-mode=1, rnd-freq=0.05 | timeout (60 s) |

**MiniSat's defaults are already optimal for this problem** — nothing is
baked in. The striking part is the contrast with the sibling Wang-tiles
project, where `-var-decay=0.85 -rfirst=2000` (decay faster, restart less)
gave 2.3×: here those exact settings are 2.6× worse and a timeout,
respectively. N-Queens relies on frequent Luby restarts and slow decay to
escape bad early orderings — its diagonal constraints couple the whole
board, so deep commitment to a wrong region is fatal; Wang tilings extend
locally, so commitment pays. Solver tuning does not transfer between
problem families; re-run `bench/tune.sh` per problem.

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
- `bench/tune.sh` / `tune150.txt`, `tune_combos.sh` / `tune_combos.txt` —
  minisat parameter sweep and cross-size validation
- `bench/results.{csv,ods}` — spreadsheet of results
