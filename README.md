# UK5 Team-Based Project - Kelompok 4 (Multi-Tier Web App)

Praktikum Sistem Operasi (21163120217) - D-4 TI & Kecerdasan Artifisial, UNS Kampus Madiun
Dosen Pengampu: Dr. Ovide Decroly Wisnu Ardhi, S.T., M.Eng

| Nama | NIM | Milestone |
|---|---|---|
| Salma N. Rukmasara | 21116152610099 | P12 - Keamanan server tingkat lanjut |
| Arumi Wulan Sari | 21116152610086 | P13 - Otomasi deploy multi-tier (Milestone 2) |
| Rizki Trinurvianto Rahmandika | 21116152610098 | P14 - Hardening, audit, chaos (Milestone 3) |
| Davin Priyagung Sedayu | 21116152610088 | P15 - Finalisasi, replikasi VM bersih, runbook, demo |

## Arsitektur
```
Internet / Client
      | TCP 80
[Tier 1] Nginx reverse proxy
      | HTTP 127.0.0.1:8000 (socket dipegang systemd: webapp.socket)
[Tier 2] app.py  (webapp.service, user webapp, sandbox systemd)
      | unix socket
[Tier 3] MariaDB (bind 127.0.0.1, database webappdb)
```

## Quick Start (VM bersih Rocky/RHEL 10 atau Ubuntu 24.04)
```
dnf install -y git
git clone https://github.com/minecraftmulty122-alt/tbp-sistem-operasi-kelompok-4.git /tmp/tbp-deploy && cd /tmp/tbp-deploy
sudo bash scripts/deploy_all.sh --env=production
sudo bash tests/verify_health.sh --full
```
`.env` dibuat otomatis (password acak) bila belum ada. Detail lengkap: lihat `RUNBOOK.md`.

## Struktur
```
deploy.sh                 master installer idempoten (6 tahap + health check)
scripts/lib.sh            strict mode, trap, log, load_env, detect_os, backup rollback
scripts/01_setup_users.sh user/group webapp + direktori
scripts/02_install_deps.sh paket + hardening & provisioning MariaDB
scripts/03_configure_sec.sh SELinux, firewall, sysctl, CIS dasar, logrotate
scripts/04_setup_fim.sh   File Integrity Monitoring sha256 + cron
scripts/deploy_all.sh     pintu masuk P15: zero prompt, timing, rollback otomatis
app/app.py                backend Python (library standar)
systemd/webapp.service    unit sandboxed, Restart=always
systemd/webapp.socket     socket activation 127.0.0.1:8000 (tanpa 502 saat restart)
configs/                  template Nginx + hardening MariaDB
tests/health_check.sh     6 smoke test
tests/verify_health.sh    --full: + keamanan, FIM, sanitasi kredensial, chaos MTTR
tests/stress_chaos.sh     ApacheBench + kill -9 + audit trail (demo)
.env.example              contoh konfigurasi tanpa password asli
```
