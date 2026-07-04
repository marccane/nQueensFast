#!/usr/bin/env bash
# One-at-a-time minisat parameter sweep on a fixed N/encoding.
# Usage: tune.sh [N] [ENC] [CPULIM]
set -uo pipefail
cd "$(dirname "$0")/.."

BIN=./src/nqueens
N="${1:-150}"
ENC="${2:-auto}"
CPULIM="${3:-60}"

CONFIGS=(
  "baseline:"
  "var-decay=0.85:-var-decay=0.85"
  "var-decay=0.91:-var-decay=0.91"
  "var-decay=0.99:-var-decay=0.99"
  "var-decay=0.999:-var-decay=0.999"
  "cla-decay=0.99:-cla-decay=0.99"
  "cla-decay=0.9999:-cla-decay=0.9999"
  "phase-saving=0:-phase-saving=0"
  "phase-saving=1:-phase-saving=1"
  "ccmin-mode=0:-ccmin-mode=0"
  "ccmin-mode=1:-ccmin-mode=1"
  "no-luby:-no-luby"
  "rfirst=500:-rfirst=500"
  "rfirst=2000:-rfirst=2000"
  "rinc=1.5:-rinc=1.5"
  "rinc=3:-rinc=3"
  "rinc=5:-rinc=5"
  "rnd-freq=0.02:-rnd-freq=0.02"
  "rnd-freq=0.05:-rnd-freq=0.05"
  "no-pre:-no-pre"
  "rnd-init:-rnd-init"
)

printf '%-20s %-12s %-10s\n' "config" "solve_ms" "sat"
printf -- '-%.0s' {1..45}; echo

for cfg in "${CONFIGS[@]}"; do
  label="${cfg%%:*}"
  args="${cfg#*:}"
  out=$("$BIN" "$N" --enc="$ENC" --bench --cpu-lim="$CPULIM" \
        --msat="$args" 2>/dev/null)
  solve=$(echo "$out" | tr '\t' '\n' | grep ^solve_ms= | cut -d= -f2)
  sat=$(echo "$out"   | tr '\t' '\n' | grep ^sat=      | cut -d= -f2)
  printf '%-20s %-12s %-10s\n' "$label" "${solve:-?}" "${sat:-?}"
done
