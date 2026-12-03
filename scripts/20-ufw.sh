#!/usr/bin/env bash
# ufw firewall: deny incoming, allow outgoing, rate-limit SSH, optionally open 80/443.
#
#   sudo ./20-ufw.sh                       # dry run
#   sudo ./20-ufw.sh --ssh-port 22 --web --apply
#
# The SSH rule is added BEFORE the firewall is enabled, so enabling it does not cut your session.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

SSH_PORT=22
WEB=0
args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --ssh-port) SSH_PORT="${2:-}"; shift 2 ;;
        --web) WEB=1; shift ;;
        *) args+=("$1"); shift ;;
    esac
done
parse_flags "${args[@]+"${args[@]}"}"
case "$SSH_PORT" in ''|*[!0-9]*) die "ssh port must be a number" ;; esac
preflight

pkg_install ufw
run ufw default deny incoming
run ufw default allow outgoing
run ufw limit "$SSH_PORT/tcp" comment 'SSH (rate limited)'
if [ "$WEB" = 1 ]; then
    run ufw allow 80/tcp comment 'HTTP'
    run ufw allow 443/tcp comment 'HTTPS'
fi
run ufw --force enable
if [ "$APPLY" = 1 ]; then ufw status verbose; fi
