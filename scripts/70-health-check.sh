#!/usr/bin/env bash
# Server health check. Prints OK / WARN / FAIL lines and exits 0 (all OK), 1 (warnings) or 2 (failures).
# Safe to run any time. It only reads.
#
#   ./70-health-check.sh
#   DISK_WARN=75 DISK_FAIL=90 SERVICES="ssh nginx fail2ban" ./70-health-check.sh
#
# Settings (environment variables), with defaults:
#   DISK_WARN=80 DISK_FAIL=90      percent used on any mounted filesystem
#   MEM_WARN=85                    percent of memory in use
#   LOAD_WARN_PER_CPU=1.5          load average (5 min) per CPU core
#   SERVICES="ssh nginx fail2ban"  systemd units that should be active (a unit that is not installed is skipped)
#   BACKUP_DIR=/var/backups/server-admin   BACKUP_MAX_AGE_HOURS=48
set -uo pipefail

DISK_WARN="${DISK_WARN:-80}"
DISK_FAIL="${DISK_FAIL:-90}"
MEM_WARN="${MEM_WARN:-85}"
LOAD_WARN_PER_CPU="${LOAD_WARN_PER_CPU:-1.5}"
SERVICES="${SERVICES:-ssh nginx fail2ban}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/server-admin}"
BACKUP_MAX_AGE_HOURS="${BACKUP_MAX_AGE_HOURS:-48}"

warns=0
fails=0
ok() { printf 'OK    %s\n' "$*"; }
warnl() { printf 'WARN  %s\n' "$*"; warns=$((warns + 1)); }
faill() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'SKIP  %s\n' "$*"; }

# Disk usage per mounted filesystem (real filesystems only)
while read -r use mount; do
    use="${use%\%}"
    if [ "$use" -ge "$DISK_FAIL" ]; then faill "Disk $mount is ${use}% used"
    elif [ "$use" -ge "$DISK_WARN" ]; then warnl "Disk $mount is ${use}% used"
    else ok "Disk $mount is ${use}% used"; fi
done < <(df -P -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | awk 'NR>1 {print $5, $6}')

# Memory
if [ -r /proc/meminfo ]; then
    total=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
    avail=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
    if [ -n "${total:-}" ] && [ -n "${avail:-}" ] && [ "$total" -gt 0 ]; then
        used=$(( (total - avail) * 100 / total ))
        if [ "$used" -ge "$MEM_WARN" ]; then warnl "Memory ${used}% in use"; else ok "Memory ${used}% in use"; fi
    fi
fi

# Load average
if [ -r /proc/loadavg ]; then
    load5=$(awk '{print $2}' /proc/loadavg)
    cpus=$(nproc 2>/dev/null || echo 1)
    if awk -v l="$load5" -v c="$cpus" -v m="$LOAD_WARN_PER_CPU" 'BEGIN { exit !(l > c * m) }'; then
        warnl "Load (5 min) $load5 on $cpus CPUs"
    else
        ok "Load (5 min) $load5 on $cpus CPUs"
    fi
fi

# Services and failed units (needs systemd)
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    for svc in $SERVICES; do
        if ! systemctl list-unit-files "$svc.service" 2>/dev/null | grep -q "^$svc.service"; then
            skip "Service $svc is not installed"
        elif systemctl is-active --quiet "$svc"; then ok "Service $svc is active"
        else faill "Service $svc is not active"; fi
    done
    failed_units=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | paste -sd' ' -)
    if [ -n "$failed_units" ]; then warnl "Failed systemd units: $failed_units"; else ok "No failed systemd units"; fi
else
    skip "systemd not running here: service checks skipped"
fi

# Firewall
if command -v ufw >/dev/null 2>&1; then
    if [ "$(id -u)" -eq 0 ]; then
        if ufw status 2>/dev/null | grep -q '^Status: active'; then ok "ufw firewall is active"; else warnl "ufw firewall is not active"; fi
    else
        skip "ufw status needs root"
    fi
fi

# Pending updates and reboot
if command -v apt-get >/dev/null 2>&1; then
    sec=$(apt-get -s upgrade 2>/dev/null | grep -c '^Inst .*-security' || true)
    if [ "${sec:-0}" -gt 0 ]; then warnl "$sec security updates pending"; else ok "No security updates pending (based on the local package lists)"; fi
fi
if [ -f /var/run/reboot-required ]; then warnl "Reboot required"; else ok "No reboot required"; fi

# Last backup
if [ -d "$BACKUP_DIR" ]; then
    latest=$(ls -1t "$BACKUP_DIR"/backup-*.tar.gz 2>/dev/null | head -n1 || true)
    if [ -z "$latest" ]; then warnl "No backup found in $BACKUP_DIR"
    else
        age_h=$(( ( $(date +%s) - $(stat -c %Y "$latest") ) / 3600 ))
        if [ "$age_h" -gt "$BACKUP_MAX_AGE_HOURS" ]; then warnl "Last backup is ${age_h}h old"; else ok "Last backup is ${age_h}h old"; fi
    fi
else
    warnl "Backup folder $BACKUP_DIR does not exist"
fi

printf '\nSummary: %d failures, %d warnings\n' "$fails" "$warns"
if [ "$fails" -gt 0 ]; then exit 2; fi
if [ "$warns" -gt 0 ]; then exit 1; fi
exit 0
