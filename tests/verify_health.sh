#!/usr/bin/env bash
# verify_health.sh - verifikasi P15
#   ./tests/verify_health.sh          -> 6 cek dasar (health_check.sh)
#   ./tests/verify_health.sh --full   -> + keamanan, FIM, sanitasi kredensial, chaos kill -9 (MTTR)
set -uo pipefail
DIR="$(cd "$(dirname "$0")/.." && pwd)"
SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO="sudo"
FULL=0; [ "${1:-}" = "--full" ] && FULL=1

echo "== Tahap 1: Health check dasar =="
bash "${DIR}/tests/health_check.sh"; BASE=$?
[ "$FULL" -eq 1 ] || exit "$BASE"

PASS=0; FAIL=0
check() {
    local desc=$1; shift
    if "$@" >/dev/null 2>&1; then echo "[PASS] $desc"; PASS=$((PASS+1))
    else echo "[FAIL] $desc"; FAIL=$((FAIL+1)); fi
}

echo "== Tahap 2: Keamanan & audit =="
check "Backend hanya listen di 127.0.0.1:8000" \
      bash -c 'L=$(ss -tlnH "( sport = :8000 )" | awk "{print \$4}"); [ "$L" = "127.0.0.1:8000" ]'
check "File env sistem berizin 600 milik root" \
      bash -c "[ \"\$($SUDO stat -c %a:%U /etc/webapp/webapp.env)\" = 600:root ]"
if command -v getenforce >/dev/null 2>&1; then
    check "SELinux mode Enforcing" bash -c '[ "$(getenforce)" = Enforcing ]'
fi
if command -v firewall-cmd >/dev/null 2>&1; then
    check "firewalld aktif, port 3306 tidak dibuka" \
          bash -c "$SUDO firewall-cmd --state && ! $SUDO firewall-cmd --list-ports | grep -q 3306"
fi
check "FIM: semua berkas kritis cocok dengan baseline" $SUDO /usr/local/bin/check_integrity.sh
check "Cron FIM per jam terpasang" test -f /etc/cron.d/check_integrity
check "Tidak ada password plaintext di file yang dilacak git" \
      bash -c "cd '$DIR' && ! { git ls-files 2>/dev/null | grep -qx '.env'; } && ! grep -rIl --exclude-dir=.git --exclude-dir=logs --exclude=.env -E 'DB_PASS=[0-9a-f]{20,}' ."

echo "== Tahap 3: Chaos test (kill -9 backend) =="
OLD=$(systemctl show -p MainPID --value webapp)
T0=$(date +%s.%N)
$SUDO kill -9 "$OLD"
NEW=0
for _ in $(seq 1 100); do
    sleep 0.1
    NEW=$(systemctl show -p MainPID --value webapp)
    if [ "$NEW" != "0" ] && [ "$NEW" != "$OLD" ] && curl -s -m 1 http://127.0.0.1:8000/health 2>/dev/null | grep -q OK; then break; fi
done
T1=$(date +%s.%N)
MTTR=$(awk -v a="$T0" -v b="$T1" 'BEGIN{printf "%.2f", b-a}')
echo "PID lama ${OLD} -> PID baru ${NEW}, MTTR ${MTTR} detik"
check "Self-healing: MTTR < 2 detik" awk -v m="$MTTR" 'BEGIN{exit !(m<2)}'
check "Endpoint /health pulih lewat Nginx" bash -c '[ "$(curl -s -m 5 http://127.0.0.1/health)" = OK ]'

echo "Hasil lengkap: $((PASS)) lulus, $((FAIL)) gagal (+ health dasar gagal: ${BASE})"
TOTAL=$((FAIL + BASE))
[ "$TOTAL" -eq 0 ] && echo "VERIFIKASI PENUH: LULUS" || echo "VERIFIKASI PENUH: ADA YANG GAGAL"
exit "$TOTAL"
