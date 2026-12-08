# RUNBOOK - UK5 Kelompok 4 Multi-Tier Web App

Dokumen operasional untuk men-deploy, memelihara, dan memulihkan sistem. Semua perintah dijalankan sebagai root (atau dengan `sudo`).

## 1. Ikhtisar Arsitektur

| Tier | Komponen | Listen | Catatan keamanan |
|---|---|---|---|
| 1 | Nginx reverse proxy | 0.0.0.0:80 | `server_tokens off`, satu-satunya port aplikasi yang terbuka |
| 2 | `app.py` (webapp.service) | 127.0.0.1:8000 via `webapp.socket` | user `webapp` tanpa shell, sandbox systemd, `Restart=always` |
| 3 | MariaDB | 127.0.0.1:3306 + unix socket | `bind-address=127.0.0.1`, user DB hanya SELECT/INSERT |

Alur: klien -> Nginx :80 -> 127.0.0.1:8000 -> app.py -> MariaDB (`webappdb`, tabel `kunjungan`).
Port 8000 dipegang oleh systemd (socket activation), sehingga saat proses backend mati dan di-restart, koneksi baru menunggu di antrean kernel dan tidak langsung ditolak (tidak ada 502 berkepanjangan).

Asal komponen: hardening SSH/firewall/Lynis dari P12 (Salma), otomasi deploy dan unit systemd dari P13 (Arumi), hardening CIS, FIM, logrotate, dan perbaikan bug unit dari P14 (Rizki), replikasi VM bersih, rollback, verifikasi penuh, dan runbook dari P15 (Davin).

## 2. Prasyarat Sistem

- VM vanilla **Rocky Linux / RHEL 10** atau **Ubuntu 24.04**, minimal 1 vCPU, 1 GB RAM, 10 GB disk.
- Akses root/sudo dan koneksi internet ke repositori paket distro.
- `git` untuk clone repositori, atau `tar` bila repositori dikirim sebagai arsip. Rocky Minimal tidak menyertakan keduanya: `dnf install -y git tar` (temuan uji VM bersih server-uas, 6 dan 8 Des 2026).
- Koneksi internet stabil: deploy pertama mengunduh nginx dan MariaDB. Pada uji 6 Des deploy selesai 92 detik, pada uji 8 Des dengan jaringan lambat 545 detik.
- Port 80/TCP dapat dijangkau dari klien. Port 22 tetap terbuka untuk administrasi.
- Paket yang dipasang otomatis: nginx, mariadb-server, python3, gettext (envsubst), curl, cronie/cron, httpd-tools/apache2-utils (ApacheBench).

## 3. Prosedur Deployment

### 3.1 Replikasi VM bersih (zero prompt)
Perintah standar penguji sesuai slide P15 (diuji di VM bersih `server-uas`, 8 Des 2026). Rocky Minimal belum membawa git, jadi git dipasang dulu:
```
dnf install -y git
git clone https://github.com/minecraftmulty122-alt/tbp-sistem-operasi-kelompok-4.git /tmp/tbp-deploy
cd /tmp/tbp-deploy
sudo ./scripts/deploy_all.sh --env=production
./tests/verify_health.sh --full
```
Dari laptop Windows, semua perintah di atas dapat dijalankan lewat PowerShell dengan `ssh -t root@<IP VM>` (IP dicek dulu dengan `ip a` di VM).
Izin eksekusi skrip tersimpan di repositori (mode 100755, commit dd0fcd9), sehingga `./scripts/...` langsung dapat dijalankan setelah clone.
Alternatif tanpa internet ke GitHub: kirim arsip `tbp-kelompok-4.tar.gz` lewat `scp`, pasang `tar`, bongkar ke `/tmp/tbp-deploy`, lalu jalankan dua perintah yang sama (diuji 6 Des 2026).
Kriteria lulus: tanpa input interaktif, `EXIT CODE: 0`, durasi < 5 menit, verifikasi penuh "LULUS".

### 3.2 Yang dilakukan `deploy_all.sh`
1. Membuat `.env` dari `.env.example` dengan password acak 36 karakter heksadesimal (`/dev/urandom`) bila belum ada, izin 600.
2. Memanggil `deploy.sh` (6 tahap): user & direktori -> paket & MariaDB -> SELinux/firewall/kernel/CIS -> kode & env (`/etc/webapp/webapp.env`, 600 root) -> unit systemd -> Nginx, lalu FIM dan health check.
3. Mencatat log ke `logs/deploy_<waktu>.log` dan durasi total.
4. **Rollback otomatis**: setiap file konfigurasi yang akan diubah dicadangkan dulu ke `/var/backups/tbp/<RUN_ID>/`. Bila satu langkah gagal, file dipulihkan / file baru dihapus, lalu service di-restart.

### 3.3 Idempotensi
`deploy_all.sh` aman dijalankan berulang. Paket tidak diinstal ulang bila sudah ada, file hanya ditulis bila isinya berbeda (`cmp`), user/DB memakai `IF NOT EXISTS`, dan service hanya di-restart bila ada perubahan.

### 3.4 Variabel konfigurasi (`.env`)
| Variabel | Contoh | Keterangan |
|---|---|---|
| DB_NAME | webappdb | nama database |
| DB_USER | webapp_user | user database aplikasi |
| DB_PASS | (acak) | jangan di-commit, `.env` ada di `.gitignore` |
| APP_PORT | 8000 | harus sama dengan `ListenStream` di `systemd/webapp.socket` |
| DOMAIN_NAME | webapp.local | `server_name` Nginx |
| HARDEN_SSH | yes (opsional) | aktifkan SSH key-only; pastikan kunci SSH sudah terpasang dulu |

## 4. SOP Pemeliharaan Berkala

| Frekuensi | Tugas | Perintah |
|---|---|---|
| Harian | Cek kesehatan | `sudo ./tests/health_check.sh` |
| Harian | Cek alert FIM | `journalctl -t FIM --since today` |
| Per jam (otomatis) | FIM sha256 | `/etc/cron.d/check_integrity` -> `/usr/local/bin/check_integrity.sh` |
| Harian (otomatis) | Rotasi log aplikasi, simpan 30 | `/etc/logrotate.d/webapp` |
| Mingguan | Update keamanan | `dnf upgrade --security -y` lalu `./scripts/deploy_all.sh --env=production` |
| Mingguan | Backup database | `mariadb-dump webappdb > /var/backups/webappdb_$(date +%F).sql` |
| Mingguan | Enkripsi backup | `gpg -c /var/backups/webappdb_$(date +%F).sql && rm -f /var/backups/webappdb_$(date +%F).sql` |
| Mingguan | Kapasitas storage | `df -h / /var` dan `du -sh /var/log /var/backups` (tindak lanjut bila > 80%) |
| Bulanan | Patch OS penuh | `dnf upgrade -y` lalu reboot terjadwal dan `./tests/verify_health.sh --full` |
| Bulanan | Audit hardening | `lynis audit system` (target Hardening Index >= 80) |
| Setelah perubahan sah | Buat ulang baseline FIM | `sudo ./scripts/04_setup_fim.sh` |

## 5. Playbook Troubleshooting

| Gejala | Diagnosis | Perbaikan |
|---|---|---|
| 502 Bad Gateway | `systemctl status webapp webapp.socket`, `journalctl -u webapp -n 50` | `systemctl restart webapp.socket webapp` |
| webapp `status=200/CHDIR` | izin `/var/www` atau `/var/www/webapp` terlalu ketat | `chmod 755 /var/www; chmod 750 /var/www/webapp` lalu deploy ulang |
| webapp gagal baca env (AVC di `ausearch -m avc`) | label SELinux salah (temuan P14) | `restorecon -Rv /etc/webapp` |
| Direktif unit tidak dikenal | dua direktif menyatu di satu baris (temuan P14: `RestartSec=5sProtectSystem=strict`) | `systemd-analyze verify /etc/systemd/system/webapp.service` lalu perbaiki |
| `/health` menjawab `DB DOWN` / 503 | `systemctl status mariadb`, `mariadb-admin ping` | `systemctl restart mariadb` |
| Health check "MariaDB listen loopback" FAIL | `ss -tlnp | grep 3306` | cek `bind-address` di `/etc/my.cnf.d/99-webapp-hardening.cnf` |
| Alert FIM muncul | `sha256sum -c /var/log/sys_baseline.sha256` | selidiki perubahan; bila sah buat ulang baseline |
| Deploy gagal di tengah | baca `logs/deploy_<waktu>.log`, baris `[CRITICAL ERROR]` menunjukkan perintah & baris | rollback sudah otomatis; perbaiki penyebab lalu jalankan ulang |
| Terkunci dari SSH setelah `HARDEN_SSH=yes` | akses via console VM | hapus `/etc/ssh/sshd_config.d/50-tbp-hardening.conf`, `systemctl reload sshd` |
| IndentationError app.py (temuan P13) | file rusak saat paste di terminal | jangan paste kode; salin file lewat git/scp |
| OOM / server macet | `free -h`, `journalctl -k | grep -i oom`, `top` | hentikan proses boros memori, `systemctl restart webapp`; tambah RAM/swap bila berulang |
| Database corrupt | `journalctl -u mariadb -n 50`, `mariadb-check --all-databases` | `systemctl stop nginx`, dekripsi backup terakhir (`gpg -d "$(ls -t /var/backups/webappdb_*.sql.gpg | head -1)" > /tmp/restore.sql`), `mariadb webappdb < /tmp/restore.sql`, hapus file sementara, `systemctl start nginx`, jalankan health check |
| Network outage (tidak bisa SSH / curl dari luar) | `ip a`, `ping` gateway, `firewall-cmd --list-all` | periksa adapter VM (Bridged), IP DHCP bisa berubah; pastikan service http dan ssh masih di zona public |

## 6. Lampiran & Audit Trail

### 6.1 Perintah audit
```
# jejak kill/restart backend
journalctl -u webapp --since "10 min ago" -o short-precise
# alert integritas berkas (FIM)
journalctl -t FIM
# log setiap deploy
cat logs/deploy_*.log
# skor sandbox systemd
systemd-analyze security webapp.service
# port yang listen
ss -tlnp
```

### 6.2 Skenario demo stress & chaos
```
sudo ./tests/stress_chaos.sh 10000 50
```
ApacheBench 10.000 request ke `/health`, backend di-kill -9 setelah 1 detik, lalu jejak journalctl ditampilkan.

### 6.3 Hasil uji
Uji pengembang (VM Ubuntu 24.04, 6 Des 2026): deploy dari nol 139 detik, deploy ulang 2-3 detik EXIT CODE 0, verifikasi penuh 13/13 lulus, MTTR kill -9 0,49-1,37 detik, ApacheBench 5.000 request c=100: 0 gagal, 1.756 req/detik, p99 84 ms; stress 10.000 request + kill -9: 1 respons non-2xx (0,01%).
Uji Rocky Linux 10.2 (VM `server-davin`, 6 Des 2026, jam VM 01:44 EST = 13:44 WIB): deploy dari nol **477 detik** EXIT CODE 0 (sebagian besar waktu untuk unduh paket dnf), health check 6/6 lulus, verifikasi penuh 9/9 lulus (termasuk SELinux Enforcing dan firewalld tanpa port 3306), MTTR kill -9 1,09 detik (PID 3198 -> 3363), stress 10.000 request c=50 + kill -9 di tengah beban: **0 gagal**, 168,89 req/detik, p99 781 ms, PID 3363 -> 3607, jejak KILL -> Scheduled restart -> Started tercatat di journalctl.
Catatan: durasi 477 detik melewati target < 5 menit karena kecepatan unduh paket. Perbaikan: `install_weak_deps=False` pada dnf.

**Uji replikasi VM bersih (resmi P15)** — VM baru `server-uas` (Rocky Linux 10.2 Minimal, instal vanilla, IP 192.168.0.228, 6 Des 2026 14:57 WIB). Satu-satunya langkah manual: `dnf install -y tar` (Rocky Minimal tidak membawa tar).
- Deploy dari nol: **92 detik**, EXIT CODE 0, tanpa prompt (target < 5 menit: LULUS).
- Health check 6/6 lulus; verifikasi penuh 9/9 lulus (SELinux Enforcing, firewalld tanpa 3306, FIM, sanitasi kredensial).
- Chaos kill -9: PID 3335 -> 3491, **MTTR 0,62 detik** (target < 2 detik: LULUS).
- Stress 10.000 request c=50 + kill -9 PID 3491 di tengah beban: 1 respons non-2xx (0,01%, request yang sedang diproses saat proses dibunuh), 228,33 req/detik, p99 354 ms; PID 3491 -> 3713 active; journalctl: KILL 14:59:02.695 -> Started 14:59:03.025 (±0,33 detik).

**Uji final dari repositori GitHub (resmi P15)** — VM `server-uas` diinstal ulang (Rocky Linux 10.2 Minimal vanilla, snapshot `bersih`, IP 192.168.8.30, 8 Des 2026 15:25 WIB). Sebelum deploy: nginx, mariadb-server, dan git belum terpasang. Langkah manual: `dnf install -y git`. Perintah persis slide: `git clone`, `sudo ./scripts/deploy_all.sh --env=production`, `./tests/verify_health.sh --full`.
- Deploy dari nol: **545 detik** (real 9m4,8s), EXIT CODE 0, tanpa prompt. Durasi melewati target < 5 menit karena jaringan saat uji lambat (kecepatan clone tercatat 11 KiB/detik); skrip sama dengan uji 6 Des yang selesai 92 detik.
- Deploy ulang (uji idempotensi): **4 detik**, EXIT CODE 0, user/boolean SELinux terdeteksi "sudah tersedia/aktif", health check 6/6 lulus.
- Verifikasi penuh 9/9 lulus + 6/6 cek dasar; chaos kill -9 PID 3367 -> 3922, **MTTR 0,37 detik**.
- Stress 10.000 request c=50 + kill -9 PID 3922: 1 request gagal (0,01%), 1.209,78 req/detik, p99 106 ms; PID 3922 -> 5232 active; journalctl KILL 15:34:49.073 -> Started 15:34:49.431 (±0,36 detik).
- Scan kredensial: `git ls-files` tanpa `.env`; `DB_PASS=` hanya berisi placeholder `GANTI_PASSWORD_INI` di `.env.example`; password asli hanya di `/etc/webapp/webapp.env` (izin 600, root).

### 6.4 Riwayat revisi dokumen
| Versi | Tanggal | Perubahan |
|---|---|---|
| 0.1 | 6 Des 2026 | Penyusunan awal dan uji di VM Ubuntu 24.04 |
| 0.2 | 6 Des 2026 | Hasil uji Rocky server-davin, opsi install_weak_deps=False |
| 1.0 | 6 Des 2026 | Hasil uji resmi VM bersih server-uas, prasyarat tar/git di Rocky Minimal, playbook OOM/DB/jaringan |
| 1.1 | 8 Des 2026 | Izin eksekusi skrip di repositori, prosedur git clone persis slide, uji final dari GitHub + idempotensi + scan kredensial |

### 6.5 Handover
- Repositori: https://github.com/minecraftmulty122-alt/tbp-sistem-operasi-kelompok-4 (Public).
- Rilis final: tag `v1.0.0-final` dibuat lewat menu Releases GitHub (atau `git tag -a v1.0.0-final -m "UK5 Kelompok 4 final"` lalu `git push origin v1.0.0-final`) setelah seluruh anggota selesai commit.
- Kredensial: hanya `.env.example` yang di-commit; `.env` dan `logs/` di `.gitignore`.
