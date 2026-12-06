#!/usr/bin/env bash
# 02_install_deps.sh - instal paket non-interaktif + hardening & provisioning MariaDB (idempoten)
source "$(dirname "$0")/lib.sh"
require_root
detect_os
load_env
log "Distro terdeteksi: ${OS_ID} (family: ${OS_FAMILY})"

log "Memasang paket (nginx, mariadb-server, python3, envsubst, curl)..."
case "${OS_FAMILY}" in
    rhel)
        PKGS=(nginx mariadb-server python3 gettext curl cronie httpd-tools policycoreutils-python-utils)
        # idempoten: lewati dnf bila semua paket sudah terpasang
        rpm -q "${PKGS[@]}" >/dev/null 2>&1 || dnf install -y -q --setopt=install_weak_deps=False "${PKGS[@]}" >/dev/null ;;
    debian)
        export DEBIAN_FRONTEND=noninteractive
        PKGS=(nginx mariadb-server mariadb-client python3 gettext-base curl cron apache2-utils)
        if ! dpkg -s "${PKGS[@]}" >/dev/null 2>&1; then
            apt-get update -y -qq >/dev/null
            apt-get install -y -qq "${PKGS[@]}" >/dev/null
        fi ;;
esac
ok "Paket siap."

log "Hardening MariaDB (bind 127.0.0.1)..."
mkdir -p "${DB_CONF_DIR}"
TARGET="${DB_CONF_DIR}/99-webapp-hardening.cnf"
if ! cmp -s "${PROJECT_DIR}/configs/database.cnf" "${TARGET}"; then
    backup_file "${TARGET}"
    install -m 0644 "${PROJECT_DIR}/configs/database.cnf" "${TARGET}"
    systemctl enable -q mariadb
    systemctl restart mariadb
else
    systemctl enable -q --now mariadb
fi

# tunggu socket MariaDB siap (maks 20 detik)
for _ in $(seq 1 20); do mariadb-admin ping --silent 2>/dev/null && break; sleep 1; done
mariadb-admin ping --silent || die "MariaDB tidak merespons."

log "Menyiapkan database, user DB, dan tabel..."
mariadb <<SQL
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT SELECT, INSERT ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
CREATE TABLE IF NOT EXISTS \`${DB_NAME}\`.kunjungan (
    id INT AUTO_INCREMENT PRIMARY KEY,
    waktu TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    ip_klien VARCHAR(64)
);
DELETE FROM mysql.user WHERE User='';
DROP DATABASE IF EXISTS test;
FLUSH PRIVILEGES;
SQL
ok "Database ${DB_NAME} dan user ${DB_USER} siap."
