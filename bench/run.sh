#!/usr/bin/env bash
# Benchmark pairwise vs sinz across a range of N.
# Each (N,enc) is run REPEATS times; we report min, median, max solve time.
# Each individual run is capped at TIMEOUT_S seconds.
set -uo pipefail

BIN=./src/nqueens
SIZES=(8 16 32 50 75 100 125 150 200 250 300)
REPEATS=2
TIMEOUT_S=120

median () {  # median of stdin (one number per line)
  sort -g | awk 'BEGIN{c=0} {v[c++]=$0} END{
    if(c==0){print "-"; exit}
    if(c%2) printf("%.2f", v[(c-1)/2]); else printf("%.2f", (v[c/2-1]+v[c/2])/2)
  }'
}
mn () { sort -g | head -1 | awk '{printf "%.2f",$0}'; }
mx () { sort -g | tail -1 | awk '{printf "%.2f",$0}'; }

printf '%-5s %-10s %-10s %-12s %-12s %-12s %-12s %-12s %-6s\n' \
       "N" "enc" "gen_ms" "solve_min" "solve_med" "solve_max" "tot_med" "vars" "cls"
printf -- '-%.0s' {1..110}; echo

for n in "${SIZES[@]}"; do
  for enc in pairwise sinz hybrid hybridrev; do
    gen_acc=""
    solve_acc=""
    total_acc=""
    nvars="-"
    ncls="-"
    timeouts=0
    for r in $(seq 1 $REPEATS); do
      out=$(timeout "${TIMEOUT_S}" "$BIN" "$n" --enc="$enc" --bench --repeat=1 2>/dev/null)
      ec=$?
      if [ $ec -ne 0 ]; then
        timeouts=$((timeouts+1))
        continue
      fi
      gen=$(  echo "$out" | tr '\t' '\n' | grep ^gen_ms=   | cut -d= -f2)
      solve=$(echo "$out" | tr '\t' '\n' | grep ^solve_ms= | cut -d= -f2)
      total=$(echo "$out" | tr '\t' '\n' | grep ^total_ms= | cut -d= -f2)
      gen_acc+="$gen"$'\n'
      solve_acc+="$solve"$'\n'
      total_acc+="$total"$'\n'
    done
    if [ -z "$solve_acc" ]; then
      printf '%-5s %-10s %-10s %-12s %-12s %-12s %-12s %-12s %-6s  TIMEOUT(%d/%d)\n' \
        "$n" "$enc" "-" "-" "-" "-" "-" "-" "-" "$timeouts" "$REPEATS"
      continue
    fi
    g_med=$(echo "$gen_acc"   | sed '/^$/d' | median)
    s_min=$(echo "$solve_acc" | sed '/^$/d' | mn)
    s_med=$(echo "$solve_acc" | sed '/^$/d' | median)
    s_max=$(echo "$solve_acc" | sed '/^$/d' | mx)
    t_med=$(echo "$total_acc" | sed '/^$/d' | median)
    # collect var/clause counts via cnf-out trick? skip; not critical
    suffix=""
    if [ $timeouts -gt 0 ]; then suffix="  ($timeouts/$REPEATS to)"; fi
    printf '%-5s %-10s %-10s %-12s %-12s %-12s %-12s %-12s %-6s%s\n' \
           "$n" "$enc" "$g_med" "$s_min" "$s_med" "$s_max" "$t_med" "-" "-" "$suffix"
  done
done
