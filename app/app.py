#!/usr/bin/env python3
"""UK5 Kelompok 4 - Tier 2 backend (hanya library standar Python).
Listen di 127.0.0.1:APP_PORT, akses MariaDB lewat unix socket memakai client `mariadb`.
"""
import os
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DB_NAME = os.environ.get("DB_NAME", "webappdb")
DB_USER = os.environ.get("DB_USER", "webapp_user")
DB_PASS = os.environ.get("DB_PASS", "")
APP_PORT = int(os.environ.get("APP_PORT", "8000"))
DB_CLIENT = "/usr/bin/mariadb" if os.path.exists("/usr/bin/mariadb") else "/usr/bin/mysql"


def query(sql):
    env = dict(os.environ, MYSQL_PWD=DB_PASS)
    hasil = subprocess.run(
        [DB_CLIENT, "-u", DB_USER, "-N", "-B", DB_NAME, "-e", sql],
        capture_output=True, text=True, timeout=5, env=env,
    )
    if hasil.returncode != 0:
        raise RuntimeError(hasil.stderr.strip())
    return hasil.stdout.strip()


# Cache hasil cek DB 1 detik: /health tetap memeriksa DB sungguhan,
# tapi beban tinggi (ApacheBench) tidak memunculkan ratusan proses client sekaligus.
_cek_lock = threading.Lock()
_cek_terakhir = {"waktu": 0.0, "ok": False}


def db_sehat():
    with _cek_lock:
        if time.monotonic() - _cek_terakhir["waktu"] > 1.0:
            try:
                query("SELECT 1")
                _cek_terakhir["ok"] = True
            except Exception as e:
                print(f"[ERROR] cek DB gagal: {e}", file=sys.stderr, flush=True)
                _cek_terakhir["ok"] = False
            _cek_terakhir["waktu"] = time.monotonic()
        return _cek_terakhir["ok"]


class Handler(BaseHTTPRequestHandler):
    server_version = "webapp/1.0"

    def kirim(self, kode, teks):
        data = teks.encode("utf-8")
        self.send_response(kode)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        try:
            if self.path == "/health":
                if db_sehat():
                    self.kirim(200, "OK\n")
                else:
                    self.kirim(503, "DB DOWN\n")
                return
            if self.path == "/":
                ip = self.headers.get("X-Real-IP", self.client_address[0])
                ip = "".join(c for c in ip if c.isalnum() or c in ".:")[:64]
                total = query(
                    f"INSERT INTO kunjungan (ip_klien) VALUES ('{ip}'); "
                    "SELECT COUNT(*) FROM kunjungan;"
                )
                teks = (
                    "UK5 Kelompok 4 - Multi-Tier Web App\n"
                    "Tier 1 : Nginx reverse proxy (port 80)\n"
                    f"Tier 2 : app.py via systemd (berjalan sebagai user: {os.environ.get('USER', 'webapp')})\n"
                    f"Tier 3 : MariaDB (database: {DB_NAME})\n"
                    f"Total kunjungan tercatat di DB : {total}\n"
                )
                self.kirim(200, teks)
                return
            self.kirim(404, "Not Found\n")
        except Exception as e:  # database mati -> 503, bukan crash
            print(f"[ERROR] {e}", file=sys.stderr, flush=True)
            self.kirim(503, "Service Unavailable: database tidak terjangkau\n")

    def log_message(self, fmt, *args):
        pass  # log akses sudah dicatat Nginx


if __name__ == "__main__":
    if not DB_PASS:
        sys.exit("[ERROR] DB_PASS kosong, cek /etc/webapp/webapp.env")
    ThreadingHTTPServer.request_queue_size = 1024  # default Python cuma 5
    ThreadingHTTPServer.daemon_threads = True
    if os.environ.get("LISTEN_FDS") == "1" and os.environ.get("LISTEN_PID") == str(os.getpid()):
        # Socket activation: port 8000 dipegang systemd (webapp.socket), jadi koneksi
        # tetap antre di kernel selama proses di-restart -> tidak ada 502 saat kill -9.
        srv = ThreadingHTTPServer(("127.0.0.1", APP_PORT), Handler, bind_and_activate=False)
        srv.socket = socket.fromfd(3, socket.AF_INET, socket.SOCK_STREAM)
        print(f"[INFO] webapp memakai socket dari systemd (127.0.0.1:{APP_PORT})", flush=True)
    else:
        srv = ThreadingHTTPServer(("127.0.0.1", APP_PORT), Handler)
        print(f"[INFO] webapp listen di 127.0.0.1:{APP_PORT}", flush=True)
    srv.serve_forever()
