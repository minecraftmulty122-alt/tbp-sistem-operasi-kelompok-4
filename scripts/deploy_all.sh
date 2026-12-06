#!/usr/bin/env bash
# deploy_all.sh - pintu masuk P15 (Clean VM Replication)
#   sudo ./scripts/deploy_all.sh --env=production
# Zero prompt : .env dibuat otomatis dari .env.example (password acak) bila belum ada.
# Rollback    : bila deploy.sh gagal, semua file yang diubah run ini dikembalikan dari backup.
source "$(dirname "$0")/lib.sh"
require_root

ENVIRONMENT="production"
for arg in "$@"; do
    case "$arg" in
        --env=*) ENVIRONMENT="${arg#*=}" ;;
        -h|--help) echo "Pemakaian: sudo $0 --env=production|staging"; exit 0 ;;
        *) die "Argumen tidak dikenal: $arg" ;;
    esac
done
case "$ENVIRONMENT" in production|staging) ;; *) die "--env harus production atau staging" ;; esac

RUN_ID="$(date +%Y%m%d_%H%M%S)"; export RUN_ID
mkdir -p "${BACKUP_ROOT}/${RUN_ID}" "${PROJECT_DIR}/logs"
: > "${STATE_FILE}"
LOG_FILE="${PROJECT_DIR}/logs/deploy_${RUN_ID}.log"
START=$(date +%s)

do_rollback() {
    echo "[ROLLBACK] Mengembalikan konfigurasi yang diubah run ${RUN_ID}..."
    if [ -s "${STATE_FILE}" ]; then
        tac "${STATE_FILE}" | while IFS='|' read -r aksi path; do
            case "$aksi" in
                restore) cp -a "${BACKUP_ROOT}/${RUN_ID}${path}" "$path" && echo "  dipulihkan: $path" ;;
                remove)  rm -f "$path" && echo "  dihapus   : $path" ;;
            esac
        done
        systemctl daemon-reload || true
        systemctl try-restart webapp nginx 2>/dev/null || true
    else
        echo "  Tidak ada file konfigurasi yang sempat diubah."
    fi
    echo "[ROLLBACK] Selesai."
}

echo "===== DEPLOY ${RUN_ID} | env=${ENVIRONMENT} | host=$(hostname) =====" | tee -a "$LOG_FILE"
if [ ! -f "${PROJECT_DIR}/.env" ]; then
    log "File .env belum ada, dibuat otomatis dari .env.example (password acak)." | tee -a "$LOG_FILE"
    PASS=$(od -An -N18 -tx1 /dev/urandom | tr -d ' \n')
    sed "s/^DB_PASS=.*/DB_PASS=${PASS}/" "${PROJECT_DIR}/.env.example" > "${PROJECT_DIR}/.env"
fi
chmod 600 "${PROJECT_DIR}/.env"

trap - ERR
set +e
bash "${PROJECT_DIR}/deploy.sh" 2>&1 | tee -a "$LOG_FILE"
CODE=${PIPESTATUS[0]}
DUR=$(( $(date +%s) - START ))

if [ "$CODE" -eq 0 ]; then
    rm -rf "${BACKUP_ROOT:?}/${RUN_ID}"
    echo "[SUCCESS] Deploy ${ENVIRONMENT} selesai dalam ${DUR} detik. EXIT CODE: 0" | tee -a "$LOG_FILE"
else
    echo "[ERROR] Deploy gagal (exit ${CODE}) setelah ${DUR} detik." | tee -a "$LOG_FILE"
    do_rollback 2>&1 | tee -a "$LOG_FILE"
    echo "EXIT CODE: ${CODE} | log: ${LOG_FILE}"
fi
exit "$CODE"
