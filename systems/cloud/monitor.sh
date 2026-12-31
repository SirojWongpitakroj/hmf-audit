#!/usr/bin/env bash
# Record CPU, memory and disk use while an experiment runs. Run it ON any
# instance (databases and runner), in its own terminal or tmux window:
#
#   bash systems/cloud/monitor.sh <output-directory> [interval-seconds]
#
# Stop it with Ctrl-C. It writes vmstat.log (CPU, memory, swap, I/O wait) and
# iostat.log (per-disk IOPS, throughput, latency, utilisation), both timestamped
# in UTC so they can be matched with a run's log.
set -euo pipefail
out="${1:?usage: monitor.sh <output-directory> [interval-seconds]}"
interval="${2:-5}"
command -v iostat >/dev/null 2>&1 || {
    if command -v dnf >/dev/null 2>&1; then sudo dnf install -y sysstat
    else sudo apt-get update -y && sudo apt-get install -y sysstat; fi
}
mkdir -p "$out"
export TZ=UTC S_TIME_FORMAT=ISO
vmstat -n -t "$interval" >>"$out/vmstat.log" &
iostat -dxk -y -t "$interval" >>"$out/iostat.log" &
trap 'kill $(jobs -p) 2>/dev/null' EXIT INT TERM
echo "recording to $out every ${interval}s; Ctrl-C to stop"
wait
