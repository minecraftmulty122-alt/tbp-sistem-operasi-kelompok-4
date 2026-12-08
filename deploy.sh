#!/usr/bin/env bash
# deploy.sh - master installer UK5 Kelompok 4 (idempoten, 6 tahap + health check)
source "$(dirname "$0")/scripts/lib.sh"
require_root
detect_os
log "Distro terdeteksi: ${OS_ID} (family: ${OS_FAMILY})"
load_env
S="${PROJECT_DIR}/scripts"

log "[1/6] Setup user, group, dan direktori..."
bash "$S/01_setup_users.sh"

log "[2/6] Install paket dan setup MariaDB..."
bash "$S/02_install_deps.sh"

log "[3/6] Konfigurasi SELinux, firewall, kernel..."
bash "$S/03_configure_sec.sh"

log "[4/6] Deploy kode aplikasi dan file environment..."
ENV_TMP=$(mktemp)
printf 'DB_NAME=%s\nDB_USER=%s\nDB_PASS=%s\nAPP_PORT=%s\n' \
    "$DB_NAME" "$DB_USER" "$DB_PASS" "$APP_PORT" > "$ENV_TMP"
CHANGED=0
if ! cmp -s "$ENV_TMP" /etc/webapp/webapp.env; then
    backup_file /etc/webapp/webapp.env
    install -o root -g root -m 0600 "$ENV_TMP" /etc/webapp/webapp.env; CHANGED=1
fi
rm -f "$ENV_TMP"
if ! cmp -s "${PROJECT_DIR}/app/app.py" /var/www/webapp/app.py; then
    backup_file /var/www/webapp/app.py
    install -o webapp -g webapp -m 0640 "${PROJECT_DIR}/app/app.py" /var/www/webapp/app.py; CHANGED=1
fi
command -v restorecon >/dev/null 2>&1 && restorecon -R /etc/webapp /var/www/webapp 2>/dev/null || true
ok "Aplikasi ter-deploy."

log "[5/6] Memasang custom systemd unit..."
for unit in webapp.socket webapp.service; do
    if ! cmp -s "${PROJECT_DIR}/systemd/${unit}" "/etc/systemd/system/${unit}"; then
        backup_file "/etc/systemd/system/${unit}"
        install -m 0644 "${PROJECT_DIR}/systemd/${unit}" "/etc/systemd/system/${unit}"
        CHANGED=1
    fi
done
if [ "$CHANGED" -eq 1 ]; then
    systemctl daemon-reload
    # socket harus dibuat ulang bila unit berubah (port dipegang systemd)
    systemctl stop webapp.service webapp.socket 2>/dev/null || true
fi
systemctl enable -q --now webapp.socket
systemctl enable -q webapp
if [ "$CHANGED" -eq 1 ] || ! systemctl is-active --quiet webapp; then systemctl restart webapp; fi
for _ in $(seq 1 10); do systemctl is-active --quiet webapp && break; sleep 1; done
systemctl is-active --quiet webapp || die "webapp.service gagal start (cek: journalctl -u webapp)"
ok "webapp.service aktif."

log "[6/6] Render konfigurasi Nginx dan start..."
NGX_CONF=/etc/nginx/conf.d/webapp.conf
TMP=$(mktemp)
APP_PORT="$APP_PORT" DOMAIN_NAME="$DOMAIN_NAME" \
    envsubst '${APP_PORT} ${DOMAIN_NAME}' < "${PROJECT_DIR}/configs/nginx.conf.template" > "$TMP"
if ! cmp -s "$TMP" "$NGX_CONF"; then
    backup_file "$NGX_CONF"; install -m 0644 "$TMP" "$NGX_CONF"
fi
rm -f "$TMP"
# Matikan server default bawaan distro agar tidak bentrok dengan default_server kita
if [ -L /etc/nginx/sites-enabled/default ]; then backup_file /etc/nginx/sites-enabled/default; rm -f /etc/nginx/sites-enabled/default; fi
if grep -q 'listen.*80 default_server' /etc/nginx/nginx.conf 2>/dev/null; then
    backup_file /etc/nginx/nginx.conf
    sed -i 's/listen\(.*\)80 default_server;/listen\180;/' /etc/nginx/nginx.conf
fi
nginx -t
systemctl enable -q nginx
systemctl reload nginx 2>/dev/null || systemctl restart nginx
systemctl is-active --quiet nginx || systemctl restart nginx
ok "Nginx aktif."

log "Menyiapkan FIM dan logrotate..."
bash "$S/04_setup_fim.sh"

log "Menjalankan health check..."
sleep 1
bash "${PROJECT_DIR}/tests/health_check.sh"
ok "DEPLOY SELESAI."
