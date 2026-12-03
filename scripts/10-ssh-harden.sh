#!/usr/bin/env bash
# SSH hardening for Ubuntu 22.04/24.04.
#
#   sudo ./10-ssh-harden.sh --user alice            # dry run
#   sudo ./10-ssh-harden.sh --user alice --apply
#   sudo ./10-ssh-harden.sh --user alice --port 2222 --apply
#
# Safety:
#  * Refuses to run unless the user already has an authorized_keys file with at least one key,
#    because this turns password logins off.
#  * Writes /etc/ssh/sshd_config.d/00-hardening.conf. The 00- prefix matters: sshd uses the first value
#    it reads, and cloud images ship 50-cloud-init.conf with "PasswordAuthentication yes".
#  * Checks the full config with `sshd -t` before reloading. On failure the new file is removed.
#  * Reloads (does not restart) sshd, so your current session stays open.
#    Open a SECOND terminal and test a new login before you close the first one.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

SSH_USER="${SUDO_USER:-}"
SSH_PORT=22
SSHD_DROPIN_DIR="${SSHD_DROPIN_DIR:-/etc/ssh/sshd_config.d}"
HOME_BASE="${HOME_BASE:-}"   # test hook: directory that contains the user's home

args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --user) SSH_USER="${2:-}"; shift 2 ;;
        --port) SSH_PORT="${2:-}"; shift 2 ;;
        *) args+=("$1"); shift ;;
    esac
done
parse_flags "${args[@]+"${args[@]}"}"

[ -n "$SSH_USER" ] || die "Give the login user: --user NAME (this is the only user allowed to SSH in)."
[ "$SSH_USER" != "root" ] || die "Use a normal admin user, not root."
case "$SSH_PORT" in ''|*[!0-9]*) die "Port must be a number." ;; esac
{ [ "$SSH_PORT" -ge 1 ] && [ "$SSH_PORT" -le 65535 ]; } || die "Port must be 1-65535."
id "$SSH_USER" >/dev/null 2>&1 || die "User '$SSH_USER' does not exist."

if [ -n "$HOME_BASE" ]; then user_home="$HOME_BASE/$SSH_USER"; else user_home="$(getent passwd "$SSH_USER" | cut -d: -f6)"; fi
keys="$user_home/.ssh/authorized_keys"
if ! grep -qE '^(ssh-|ecdsa-|sk-)' "$keys" 2>/dev/null; then
    die "No public key found in $keys. Add your key first (ssh-copy-id), or you will lock yourself out."
fi

preflight

conf="$SSHD_DROPIN_DIR/00-hardening.conf"
write_file "$conf" 0644 <<CONF
# Managed by linux-server-admin (10-ssh-harden.sh)
Port $SSH_PORT
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitEmptyPasswords no
X11Forwarding no
MaxAuthTries 3
LoginGraceTime 30
ClientAliveInterval 300
ClientAliveCountMax 2
AllowUsers $SSH_USER
CONF

if [ "$APPLY" = 1 ]; then
    need_cmd sshd
    if ! sshd -t; then
        rm -f "$conf"
        latest_bak="$(ls -1t "$conf".bak.* 2>/dev/null | head -n1 || true)"
        [ -z "$latest_bak" ] || cp -p "$latest_bak" "$conf"
        die "sshd -t rejected the config. The change was rolled back. SSH was not reloaded."
    fi
    if systemctl list-unit-files ssh.service >/dev/null 2>&1; then svc=ssh; else svc=sshd; fi
    systemctl reload "$svc"
    log "SSH reloaded with the hardened config. Test a NEW login in a second terminal before closing this one."
    if [ "$SSH_PORT" != "22" ]; then
        warn "SSH now listens on port $SSH_PORT. Make sure the firewall allows it (20-ufw.sh --ssh-port $SSH_PORT)."
    fi
fi
