#!/usr/bin/env bash
# lib.sh - pustaka bersama seluruh skrip UK5 Kelompok 4
# strict mode, trap, log, load_env, detect_os, catatan rollback
set -euo pipefail
set -o errtrace
IFS=$'\n\t'

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE_SYS="/etc/webapp/webapp.env"
BACKUP_ROOT="/var/backups/tbp"
STATE_FILE="${BACKUP_ROOT}/rollback.list"

log()  { echo "[INFO] $*"; }
ok()   { echo "[SUCCESS] $*"; }
warn() { echo "[WARN] $*" >&2; }
die()  { echo "[ERROR] $*" >&2; exit 1; }

error_handler() {
    local line_no=$1
    local last_command=$2
    echo "[CRITICAL ERROR] Perintah '${last_command}' gagal di baris ${line_no} (${BASH_SOURCE[1]:-?})!" >&2
    exit 1
}
trap 'error_handler $LINENO "$BASH_COMMAND"' ERR
trap 'echo "[INFO] Skrip dibatalkan oleh pengguna."; exit 130' INT TERM

require_root() {
    [ "$(id -u)" -eq 0 ] || die "Jalankan dengan sudo / sebagai root."
}

detect_os() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS_ID="${ID}"
    else
        die "OS tidak dikenali!"
    fi
    case "${OS_ID}" in
        rhel|rocky|almalinux|fedora|centos)
            OS_FAMILY="rhel";   DB_CONF_DIR="/etc/my.cnf.d";               NGINX_USER="nginx" ;;
        ubuntu|debian)
            OS_FAMILY="debian"; DB_CONF_DIR="/etc/mysql/mariadb.conf.d";   NGINX_USER="www-data" ;;
        *)  die "Distro ${OS_ID} belum didukung!" ;;
    esac
    export OS_ID OS_FAMILY DB_CONF_DIR NGINX_USER
}

# Muat environment: prioritas .env proyek, lalu /etc/webapp/webapp.env
load_env() {
    local f=""
    if [ -f "${PROJECT_DIR}/.env" ]; then f="${PROJECT_DIR}/.env"
    elif [ -f "${ENV_FILE_SYS}" ]; then f="${ENV_FILE_SYS}"
    else die "File .env tidak ditemukan! Salin dari .env.example."; fi
    set -a; . "$f"; set +a
    : "${DB_NAME:?Variabel DB_NAME wajib didefinisikan!}"
    : "${DB_USER:?Variabel DB_USER wajib didefinisikan!}"
    : "${DB_PASS:?Variabel DB_PASS wajib didefinisikan!}"
    : "${APP_PORT:?Variabel APP_PORT wajib didefinisikan!}"
    : "${DOMAIN_NAME:?Variabel DOMAIN_NAME wajib didefinisikan!}"
    [ "${DB_PASS}" != "GANTI_PASSWORD_INI" ] || die "DB_PASS masih placeholder, ganti dulu di .env"
}

# ---- dukungan rollback ----
# backup_file <path>  : simpan salinan file sebelum diubah (sekali per run)
# record <tipe> <arg> : catat aksi agar bisa dibatalkan (file_new, unit_new)
backup_file() {
    local src=$1
    [ -n "${RUN_ID:-}" ] || return 0
    local dst="${BACKUP_ROOT}/${RUN_ID}${src}"
    if [ -e "$src" ] && [ ! -e "$dst" ]; then
        mkdir -p "$(dirname "$dst")"
        cp -a "$src" "$dst"
        echo "restore|${src}" >> "${STATE_FILE}"
    elif [ ! -e "$src" ]; then
        echo "remove|${src}" >> "${STATE_FILE}"
    fi
}
