#!/usr/bin/env bash
# Automatic security updates. Ubuntu's default policy installs the "-security" pocket only.
# Automatic reboot is OFF unless you pass --reboot-at HH:MM.
#
#   sudo ./40-unattended-upgrades.sh --apply
#   sudo ./40-unattended-upgrades.sh --reboot-at 04:00 --apply
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

APT_CONF_DIR="${APT_CONF_DIR:-/etc/apt/apt.conf.d}"
REBOOT_AT=""
args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --reboot-at) REBOOT_AT="${2:-}"; shift 2 ;;
        *) args+=("$1"); shift ;;
    esac
done
parse_flags "${args[@]+"${args[@]}"}"
if [ -n "$REBOOT_AT" ] && ! [[ "$REBOOT_AT" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then
    die "--reboot-at must look like 04:00"
fi
preflight

pkg_install unattended-upgrades apt-listchanges
write_file "$APT_CONF_DIR/20auto-upgrades" 0644 <<'CONF'
// Managed by linux-server-admin (40-unattended-upgrades.sh)
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
CONF
if [ -n "$REBOOT_AT" ]; then
    reboot_lines="Unattended-Upgrade::Automatic-Reboot \"true\";
Unattended-Upgrade::Automatic-Reboot-Time \"$REBOOT_AT\";"
else
    reboot_lines='Unattended-Upgrade::Automatic-Reboot "false";'
fi
write_file "$APT_CONF_DIR/52unattended-upgrades-local" 0644 <<CONF
// Managed by linux-server-admin (40-unattended-upgrades.sh)
Unattended-Upgrade::Remove-Unused-Dependencies "true";
$reboot_lines
CONF
run systemctl enable --now unattended-upgrades
if [ "$APPLY" = 1 ]; then unattended-upgrade --dry-run --debug 2>&1 | tail -n 5 || true; fi
