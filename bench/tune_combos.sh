#!/usr/bin/env bash
# Validate marginal sweep winners across sizes (auto encoding picks
# hybrid at 100/150, hybridrev at 200).
set -uo pipefail
cd "$(dirname "$0")/.."

BIN=./src/nqueens
CPULIM=150
SIZES=(100 150 200)

CONFIGS=(
  "baseline:"
  "vd0.999:-var-decay=0.999"
  "cd0.9999:-cla-decay=0.9999"
  "vd0.999+cd0.9999:-var-decay=0.999 -cla-decay=0.9999"
)

printf '%-18s %-6s %-12s %-8s\n' "config" "N" "solve_ms" "sat"
printf -- '-%.0s' {1..48}; echo

for cfg in "${CONFIGS[@]}"; do
  label="${cfg%%:*}"
  args="${cfg#*:}"
  for n in "${SIZES[@]}"; do
    out=$("$BIN" "$n" --bench --cpu-lim="$CPULIM" --msat="$args" 2>/dev/null)
    solve=$(echo "$out" | tr '\t' '\n' | grep ^solve_ms= | cut -d= -f2)
    sat=$(echo "$out"   | tr '\t' '\n' | grep ^sat=      | cut -d= -f2)
    printf '%-18s %-6s %-12s %-8s\n' "$label" "$n" "${solve:-?}" "${sat:-?}"
  done
done
