#!/usr/bin/env bash
# fail2ban with an sshd jail: 5 failures in 10 minutes bans the IP for 1 hour.
#
#   sudo ./30-fail2ban.sh                                  # dry run
#   sudo ./30-fail2ban.sh --ignore-ip 203.0.113.10 --apply # never ban your own IP
#
# Ubuntu 22.04+ logs SSH to the systemd journal, so the jail uses backend = systemd.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

IGNORE="127.0.0.1/8 ::1"
JAIL_DIR="${JAIL_DIR:-/etc/fail2ban/jail.d}"
args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --ignore-ip) IGNORE="$IGNORE ${2:-}"; shift 2 ;;
        *) args+=("$1"); shift ;;
    esac
done
parse_flags "${args[@]+"${args[@]}"}"
preflight

pkg_install fail2ban
write_file "$JAIL_DIR/sshd-local.conf" 0644 <<CONF
# Managed by linux-server-admin (30-fail2ban.sh)
[DEFAULT]
ignoreip = $IGNORE
bantime = 1h
findtime = 10m
maxretry = 5
backend = systemd

[sshd]
enabled = true
CONF
run systemctl enable --now fail2ban
run systemctl restart fail2ban
if [ "$APPLY" = 1 ]; then sleep 2; fail2ban-client status sshd || warn "sshd jail not reporting yet, check: journalctl -u fail2ban"; fi
