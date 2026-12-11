#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
pid=${1:?Pass the helper PID}
seconds=${2:-60}
[[ $pid =~ ^[1-9][0-9]*$ && $seconds =~ ^[1-9][0-9]*$ ]] || exit 2
[[ $(ps -p "$pid" -o comm=) == */Domovoy ]] || { echo "Expected Domovoy" >&2; exit 2; }
mkdir -p .build/acceptance
dir=$(mktemp -d .build/acceptance/energy.XXXXXX)
echo "$dir"
export LC_ALL=C
ps -p "$pid" -o rss= > "$dir/rss-kib"
top -l "$((seconds + 1))" -s 1 -pid "$pid" -stats pid,cpu,mem > "$dir/top.log"
ps -p "$pid" -o rss= >> "$dir/rss-kib"
awk -v pid="$pid" -v seconds="$seconds" '
  NR == FNR { if ($1 > peak) peak = $1; next }
  $1 == pid && $2 ~ /^[0-9.]+$/ { if (samples++ > 0) sum += $2 }
  END {
    if (samples != seconds + 1 || peak <= 0) exit 2
    printf "CPU %.3f%% over %d samples, RSS (higher of start and end) %.1f MiB\n", sum/seconds, seconds, peak/1024
    if (sum/seconds >= 0.5 || peak*1024 >= 60000000) exit 1
  }' "$dir/rss-kib" "$dir/top.log"
