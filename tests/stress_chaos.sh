#!/usr/bin/env bash
# stress_chaos.sh - skenario demo P15 menit 07:00-12:00
# ApacheBench 10.000 request + kill -9 backend di tengah beban, lalu audit trail journalctl
set -uo pipefail
SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO="sudo"
N=${1:-10000}; C=${2:-50}
command -v ab >/dev/null || { echo "ab belum ada (paket httpd-tools / apache2-utils)"; exit 1; }
MULAI=$(date '+%Y-%m-%d %H:%M:%S')
OLD=$(systemctl show -p MainPID --value webapp)
echo "== Stress ${N} request, concurrency ${C}; backend PID ${OLD} akan di-kill -9 setelah 1 detik =="
( sleep 1; $SUDO kill -9 "$OLD"; echo "[CHAOS] kill -9 ${OLD} pada $(date +%T.%N | cut -c1-12)" ) &
ab -q -n "$N" -c "$C" http://127.0.0.1/health 2>&1 | grep -E "Complete requests|Failed requests|Non-2xx|Requests per second|Time per request|  99%"
wait
NEW=$(systemctl show -p MainPID --value webapp)
echo "PID backend: ${OLD} -> ${NEW} | status: $(systemctl is-active webapp)"
echo "== Audit trail (journalctl) =="
$SUDO journalctl -u webapp --since "$MULAI" --no-pager -o short-precise | grep -E "KILL|Scheduled restart|Started|socket dari systemd"
