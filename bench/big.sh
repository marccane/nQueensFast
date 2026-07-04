#!/usr/bin/env bash
# Single-shot test of pairwise vs hybrid at N=200.
set -uo pipefail
BIN=./src/nqueens
TIMEOUT_S=120
for enc in pairwise hybrid hybridrev; do
  for r in 1 2 3; do
    out=$(timeout "$TIMEOUT_S" "$BIN" 200 --enc="$enc" --bench --repeat=1 2>/dev/null)
    if [ $? -ne 0 ]; then
      printf '%-12s rep=%d  TIMEOUT\n' "$enc" "$r"
    else
      gen=$(  echo "$out" | tr '\t' '\n' | grep ^gen_ms=   | cut -d= -f2)
      solve=$(echo "$out" | tr '\t' '\n' | grep ^solve_ms= | cut -d= -f2)
      total=$(echo "$out" | tr '\t' '\n' | grep ^total_ms= | cut -d= -f2)
      printf '%-12s rep=%d  gen=%s  solve=%s  total=%s\n' "$enc" "$r" "$gen" "$solve" "$total"
    fi
  done
done
