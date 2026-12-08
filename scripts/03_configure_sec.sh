#!/usr/bin/env bash
# 03_configure_sec.sh - SELinux, firewall, kernel tuning, CIS Level 1 dasar,
# FIM sha256 + cron, dan logrotate (idempoten). Gabungan hasil P12 (Salma) & P14 (Rizki).
source "$(dirname "$0")/lib.sh"
require_root
detect_os
load_env

# ---- 1. SELinux ----
log "Konfigurasi SELinux (izinkan Nginx -> backend)..."
if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" != "Disabled" ]; then
    if [ "$(getsebool httpd_can_network_connect | awk '{print $3}')" != "on" ]; then
        setsebool -P httpd_can_network_connect on
        ok "Boolean httpd_can_network_connect diaktifkan."
    else
        log "Boolean httpd_can_network_connect sudah aktif."
    fi
    # Perbaikan temuan P14: file env harus berlabel etc_t agar bisa dibaca systemd
    [ -d /etc/webapp ] && restorecon -R /etc/webapp
else
    log "SELinux tidak tersedia / Disabled di distro ini, dilewati."
fi

# ---- 2. Firewall ----
log "Konfigurasi firewall..."
if [ "${OS_FAMILY}" = "rhel" ]; then
    systemctl enable -q --now firewalld
    for svc in ssh http; do
        if ! firewall-cmd --permanent --query-service="$svc" >/dev/null 2>&1; then
            firewall-cmd --permanent --add-service="$svc" >/dev/null
        fi
    done
    # temuan P14: cockpit tidak perlu terbuka di zona public
    if firewall-cmd --permanent --query-service=cockpit >/dev/null 2>&1; then
        firewall-cmd --permanent --remove-service=cockpit >/dev/null
    fi
    firewall-cmd --reload >/dev/null
    log "Zona public: $(firewall-cmd --list-services | tr '\n' ' ')"
elif command -v ufw >/dev/null 2>&1; then
    ufw allow OpenSSH >/dev/null; ufw allow 80/tcp >/dev/null
    ufw --force enable >/dev/null
    log "UFW aktif (OpenSSH, 80/tcp)."
else
    warn "Tidak ada firewalld/ufw, langkah firewall dilewati."
fi

# ---- 3. Kernel tuning ----
log "Tuning kernel (idempoten)..."
SYSCTL=/etc/sysctl.d/99-webapp.conf
cat > "${SYSCTL}.tmp" <<'EOF'
net.core.somaxconn = 1024
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.all.rp_filter = 1
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
EOF
if ! cmp -s "${SYSCTL}.tmp" "${SYSCTL}"; then
    backup_file "${SYSCTL}"; mv "${SYSCTL}.tmp" "${SYSCTL}"
    sysctl -q -p "${SYSCTL}" >/dev/null 2>&1 || warn "Sebagian parameter sysctl tidak bisa diterapkan di lingkungan ini."
else
    rm -f "${SYSCTL}.tmp"
fi

# ---- 4. CIS Level 1 dasar (dari P14 Rizki) ----
log "Hardening CIS dasar (layanan lawas, izin file, akun sistem)..."
for u in telnet.socket rsh.socket rexec.socket tftp.socket avahi-daemon.socket avahi-daemon.service; do
    if systemctl is-enabled "$u" >/dev/null 2>&1 || systemctl is-active "$u" >/dev/null 2>&1; then
        systemctl disable -q --now "$u" 2>/dev/null || true
        log "  $u dinonaktifkan."
    fi
done
chmod 0600 /etc/shadow /etc/gshadow 2>/dev/null || true
chmod 0644 /etc/passwd /etc/group
[ -f /etc/sudoers ] && chmod 0440 /etc/sudoers
for acc in games ftp lp; do
    if id "$acc" >/dev/null 2>&1; then passwd -l "$acc" >/dev/null 2>&1 || true; fi
done

# ---- 5. Opsional: SSH key-only (P12/P14). Default MATI agar akses demo tidak terkunci ----
if [ "${HARDEN_SSH:-no}" = "yes" ]; then
    log "Hardening SSH (key-only, MaxAuthTries 3)..."
    mkdir -p /etc/ssh/sshd_config.d
    cat > /etc/ssh/sshd_config.d/50-tbp-hardening.conf <<'EOF'
PasswordAuthentication no
PermitRootLogin prohibit-password
MaxAuthTries 3
X11Forwarding no
EOF
    sshd -t && systemctl reload sshd 2>/dev/null || systemctl reload ssh
fi

# ---- 6. Logrotate (audit trail, dari P14) ----
log "Konfigurasi logrotate..."
cat > /etc/logrotate.d/webapp <<'EOF'
/var/log/webapp/*.log {
    daily
    rotate 30
    compress
    delaycompress
    missingok
    notifempty
    create 0640 webapp webapp
}
EOF

ok "Konfigurasi keamanan selesai."
