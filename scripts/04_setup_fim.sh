#!/usr/bin/env bash
# 04_setup_fim.sh - File Integrity Monitoring sha256 + cron per jam (dari P14 Rizki)
source "$(dirname "$0")/lib.sh"
require_root

BASELINE=/var/log/sys_baseline.sha256
log "Menyiapkan File Integrity Monitoring (sha256 + cron)..."
cat > /usr/local/bin/check_integrity.sh <<'EOF'
#!/usr/bin/env bash
# Bandingkan hash berkas kritis dengan baseline; selisih -> alert ke journal
BASELINE=/var/log/sys_baseline.sha256
if ! sha256sum --status -c "$BASELINE" 2>/dev/null; then
    BERUBAH=$(sha256sum -c "$BASELINE" 2>/dev/null | grep -v ': OK$' | tr '\n' ' ')
    logger -p auth.alert -t FIM "PERINGATAN: berkas kritis berubah -> ${BERUBAH}"
    exit 1
fi
exit 0
EOF
chmod 0755 /usr/local/bin/check_integrity.sh

# Baseline selalu dibuat ulang di akhir deploy (perubahan sah oleh deploy sendiri)
FILES=()
for f in /etc/passwd /etc/shadow /etc/ssh/sshd_config /etc/systemd/system/webapp.service \
         /etc/nginx/conf.d/webapp.conf /etc/webapp/webapp.env; do
    [ -f "$f" ] && FILES+=("$f")
done
sha256sum "${FILES[@]}" > "${BASELINE}"
chmod 0600 "${BASELINE}"

echo "0 * * * * root /usr/local/bin/check_integrity.sh" > /etc/cron.d/check_integrity
chmod 0644 /etc/cron.d/check_integrity
ok "FIM aktif: $(wc -l < "${BASELINE}") berkas di baseline, cek tiap jam."
