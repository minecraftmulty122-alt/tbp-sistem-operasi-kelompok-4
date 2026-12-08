#!/usr/bin/env bash
# 01_setup_users.sh - provisioning group, user sistem, dan direktori (idempoten)
source "$(dirname "$0")/lib.sh"
require_root

log "Menyiapkan group, user, dan direktori aplikasi..."
getent group webapp >/dev/null || groupadd -r webapp

if ! id -u webapp >/dev/null 2>&1; then
    useradd -r -g webapp -s /sbin/nologin -d /var/www/webapp -M -c "Web Application Daemon" webapp
    ok "User webapp berhasil dibuat."
else
    log "User webapp sudah tersedia."
fi

mkdir -p /var/www/webapp/data /var/log/webapp /etc/webapp
# izin eksplisit, tidak bergantung umask sistem
chmod 0755 /var/www
chown -R webapp:webapp /var/www/webapp /var/log/webapp
chmod 0750 /var/www/webapp /var/www/webapp/data /var/log/webapp
chmod 0750 /etc/webapp
ok "Direktori aplikasi siap."
