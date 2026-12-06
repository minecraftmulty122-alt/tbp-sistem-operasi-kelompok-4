#!/usr/bin/env bash
# health_check.sh - smoke test 6 poin (format P13), exit code = jumlah gagal
set -uo pipefail
PASS=0; FAIL=0
check() {
    local desc=$1; shift
    if "$@" >/dev/null 2>&1; then echo "[PASS] $desc"; PASS=$((PASS+1))
    else echo "[FAIL] $desc"; FAIL=$((FAIL+1)); fi
}
check "Service mariadb aktif"  systemctl is-active --quiet mariadb
check "Service webapp aktif"   systemctl is-active --quiet webapp
check "Service nginx aktif"    systemctl is-active --quiet nginx
check "Proses webapp berjalan sebagai user webapp (bukan root)" \
      bash -c '[ "$(ps -o user= -p "$(systemctl show -p MainPID --value webapp)")" = webapp ]'
check "MariaDB hanya listen di loopback (tidak terekspos publik)" \
      bash -c 'L=$(ss -tlnH "( sport = :3306 )" | awk "{print \$4}"); [ -n "$L" ] && ! echo "$L" | grep -vq "^127\.0\.0\.1:3306$"'
check "Endpoint /health via Nginx -> app -> DB" \
      bash -c '[ "$(curl -s -m 5 http://127.0.0.1/health)" = OK ]'
echo "Hasil: ${PASS} lulus, ${FAIL} gagal"
exit "${FAIL}"
