#!/usr/bin/env bash
# Samples Nib's CPU and memory while idle. Usage: scripts/measure.sh [seconds]
# Targets (SPEC.md section 1): idle CPU near 0 %, memory under ~60 MB.
set -euo pipefail
SECONDS_TO_SAMPLE="${1:-60}"
PID=$(pgrep -x Nib || true)
[[ -n "$PID" ]] || { echo "Nib is not running"; exit 1; }

echo "Sampling Nib (pid $PID) for ${SECONDS_TO_SAMPLE}s; leave the Mac idle and the panel closed."
total=0; samples=0; max=0
for ((i = 0; i < SECONDS_TO_SAMPLE; i++)); do
  cpu=$(ps -o %cpu= -p "$PID" | tr -d ' ')
  total=$(echo "$total + $cpu" | bc)
  samples=$((samples + 1))
  if (( $(echo "$cpu > $max" | bc) )); then max=$cpu; fi
  sleep 1
done
avg=$(echo "scale=2; $total / $samples" | bc)
footprint=$(footprint -p "$PID" 2>/dev/null | awk '/phys_footprint:/ {print $2, $3; exit}' || true)
rss=$(ps -o rss= -p "$PID" | awk '{printf "%.1f MB", $1/1024}')
echo "CPU average: ${avg}%  peak: ${max}%"
echo "Memory: footprint ${footprint:-n/a}, RSS ${rss}"
