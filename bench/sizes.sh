#!/usr/bin/env bash
set -euo pipefail
BIN=./src/nqueens
SIZES=(8 16 32 50 75 100 125 150 200)

printf '%-5s %-10s %-10s %-12s %-12s\n' "N" "enc" "vars" "clauses" "bytes"
printf -- '-%.0s' {1..55}; echo

for n in "${SIZES[@]}"; do
  for enc in pairwise sinz hybrid hybridrev; do
    line=$("$BIN" "$n" --enc="$enc" --cnf-out=/dev/null)
    vars=$(   echo "$line" | grep -oE 'vars=[0-9]+'    | cut -d= -f2)
    clauses=$(echo "$line" | grep -oE 'clauses=[0-9]+' | cut -d= -f2)
    bytes=$(  echo "$line" | grep -oE 'bytes=[0-9]+'   | cut -d= -f2)
    printf '%-5s %-10s %-10s %-12s %-12s\n' "$n" "$enc" "$vars" "$clauses" "$bytes"
  done
done
