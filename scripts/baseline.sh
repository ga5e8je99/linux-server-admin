#!/usr/bin/env bash
# Runs the whole baseline in a safe order: SSH, firewall, fail2ban, automatic updates, Nginx.
#
#   sudo ./baseline.sh --user alice --domain example.com            # dry run of everything
#   sudo ./baseline.sh --user alice --domain example.com --apply
#
# Optional: --ssh-port N  --ignore-ip IP  --reboot-at HH:MM  --skip-nginx
# Keep your current SSH session open until you have tested a new login.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

USER_NAME="${SUDO_USER:-}"
DOMAIN=""
PORT=22
IGNORE_IP=""
REBOOT_AT=""
SKIP_NGINX=0
FLAG=()
while [ $# -gt 0 ]; do
    case "$1" in
        --user) USER_NAME="${2:-}"; shift 2 ;;
        --domain) DOMAIN="${2:-}"; shift 2 ;;
        --ssh-port) PORT="${2:-}"; shift 2 ;;
        --ignore-ip) IGNORE_IP="${2:-}"; shift 2 ;;
        --reboot-at) REBOOT_AT="${2:-}"; shift 2 ;;
        --skip-nginx) SKIP_NGINX=1; shift ;;
        --apply) FLAG=(--apply); shift ;;
        *) die "Unknown option: $1" ;;
    esac
done
[ -n "$USER_NAME" ] || die "Give --user NAME"
if [ "$SKIP_NGINX" = 0 ] && [ -z "$DOMAIN" ]; then die "Give --domain example.com or --skip-nginx"; fi

"$SCRIPT_DIR/10-ssh-harden.sh" --user "$USER_NAME" --port "$PORT" "${FLAG[@]+"${FLAG[@]}"}"
web=(); [ "$SKIP_NGINX" = 1 ] || web=(--web)
"$SCRIPT_DIR/20-ufw.sh" --ssh-port "$PORT" "${web[@]+"${web[@]}"}" "${FLAG[@]+"${FLAG[@]}"}"
ign=(); [ -z "$IGNORE_IP" ] || ign=(--ignore-ip "$IGNORE_IP")
"$SCRIPT_DIR/30-fail2ban.sh" "${ign[@]+"${ign[@]}"}" "${FLAG[@]+"${FLAG[@]}"}"
rb=(); [ -z "$REBOOT_AT" ] || rb=(--reboot-at "$REBOOT_AT")
"$SCRIPT_DIR/40-unattended-upgrades.sh" "${rb[@]+"${rb[@]}"}" "${FLAG[@]+"${FLAG[@]}"}"
if [ "$SKIP_NGINX" = 0 ]; then "$SCRIPT_DIR/50-nginx.sh" --domain "$DOMAIN" "${FLAG[@]+"${FLAG[@]}"}"; fi
log "Baseline finished. Run scripts/60-backup.sh and scripts/70-health-check.sh next."
