#!/usr/bin/env bash
# Tests that need no root and change nothing outside a temp folder.
# Run from anywhere:  ./tests/run-tests.sh
# They cover: shellcheck, dry-run behaviour, input checks, backup + rotation, health-check output.
# They do NOT test real changes to sshd, ufw, fail2ban, apt or nginx (that needs a real Ubuntu host).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$ROOT/scripts"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0; failn=0
check() { # check "name" command...
    local name=$1; shift
    if "$@" >"$TMP/out" 2>&1; then printf 'PASS  %s\n' "$name"; pass=$((pass + 1))
    else printf 'FAIL  %s\n' "$name"; sed 's/^/      /' "$TMP/out" | head -n 15; failn=$((failn + 1)); fi
}
fails() { ! "$@"; }   # expects the command to fail
contains() { grep -q -- "$1" "$TMP/last"; }

if command -v shellcheck >/dev/null 2>&1; then
    check "shellcheck (warnings and errors)" bash -c "cd '$S' && shellcheck -x -S warning ./*.sh '$ROOT/tests/run-tests.sh'"
else
    printf 'SKIP  shellcheck not installed\n'
fi
for f in "$S"/*.sh; do check "bash -n $(basename "$f")" bash -n "$f"; done

# --- SSH hardening input checks and dry run
ME="$(id -un)"
mkdir -p "$TMP/home/$ME/.ssh"
check "ssh: refuses root user" fails "$S/10-ssh-harden.sh" --user root
check "ssh: refuses missing key" env HOME_BASE="$TMP/home" bash -c "! '$S/10-ssh-harden.sh' --user '$ME'"
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITESTKEYONLY test@example" > "$TMP/home/$ME/.ssh/authorized_keys"
check "ssh: refuses bad port" env HOME_BASE="$TMP/home" bash -c "! '$S/10-ssh-harden.sh' --user '$ME' --port abc"
env HOME_BASE="$TMP/home" SSHD_DROPIN_DIR="$TMP/sshd.d" "$S/10-ssh-harden.sh" --user "$ME" --port 2222 >"$TMP/last" 2>&1
check "ssh: dry run prints the config" bash -c "grep -q 'PasswordAuthentication no' '$TMP/last' && grep -q 'Port 2222' '$TMP/last' && grep -q 'AllowUsers $ME' '$TMP/last'"
check "ssh: dry run writes nothing" bash -c "[ ! -e '$TMP/sshd.d' ]"
check "ssh: --apply needs root" bash -c "[ \"\$(id -u)\" -eq 0 ] || ! env HOME_BASE='$TMP/home' '$S/10-ssh-harden.sh' --user '$ME' --apply"

# --- Dry runs of the other scripts
check "ufw: dry run" bash -c "'$S/20-ufw.sh' --ssh-port 2222 --web | grep -q 'DRY RUN: ufw limit 2222/tcp'"
check "ufw: rejects bad port" bash -c "! '$S/20-ufw.sh' --ssh-port x"
check "fail2ban: dry run shows ignoreip" bash -c "'$S/30-fail2ban.sh' --ignore-ip 203.0.113.9 | grep -q 'ignoreip = 127.0.0.1/8 ::1 203.0.113.9'"
check "updates: dry run, reboot off" bash -c "'$S/40-unattended-upgrades.sh' | grep -q 'Automatic-Reboot \"false\"'"
check "updates: reboot time" bash -c "'$S/40-unattended-upgrades.sh' --reboot-at 04:30 | grep -q 'Automatic-Reboot-Time \"04:30\"'"
check "updates: rejects bad time" bash -c "! '$S/40-unattended-upgrades.sh' --reboot-at 25:99"
check "nginx: dry run" bash -c "'$S/50-nginx.sh' --domain example.com | grep -q 'server_name example.com www.example.com'"
check "nginx: rejects bad domain" bash -c "! '$S/50-nginx.sh' --domain 'bad domain;x'"
check "baseline: dry run all steps" env HOME_BASE="$TMP/home" bash -c "'$S/baseline.sh' --user '$ME' --domain example.com | grep -c 'DRY RUN: nothing will be changed' | grep -q '^5$'"

# --- Backup and rotation
mkdir -p "$TMP/data/sub"
echo hello > "$TMP/data/a.txt"; echo world > "$TMP/data/sub/b.txt"
for _ in 1 2 3 4 5; do BACKUP_DIR="$TMP/bk" BACKUP_PATHS="$TMP/data /nonexistent-path" KEEP=3 "$S/60-backup.sh" >"$TMP/out" 2>&1 || { cat "$TMP/out"; break; }; sleep 1.1; done
check "backup: keeps only 3 archives" bash -c "[ \$(ls '$TMP/bk'/backup-*.tar.gz | wc -l) -eq 3 ]"
check "backup: sha256 files match" bash -c "cd '$TMP/bk' && sha256sum -c ./*.sha256"
check "backup: archive contains the data" bash -c "tar -tzf \$(ls -1t '$TMP/bk'/backup-*.tar.gz | head -n1) | grep -q 'sub/b.txt'"
check "backup: folder is private (700)" bash -c "[ \"\$(stat -c %a '$TMP/bk')\" = 700 ]"
check "backup: fails when no path exists" bash -c "! BACKUP_DIR='$TMP/bk2' BACKUP_PATHS=/nonexistent-a '$S/60-backup.sh'"
check "backup: rejects KEEP=0" bash -c "! BACKUP_DIR='$TMP/bk3' BACKUP_PATHS='$TMP/data' KEEP=0 '$S/60-backup.sh'"

# --- Health check
BACKUP_DIR="$TMP/bk" "$S/70-health-check.sh" >"$TMP/last" 2>&1; rc=$?
check "health: prints a summary" contains "Summary:"
check "health: exit code is 0, 1 or 2" bash -c "[ $rc -le 2 ]"
check "health: sees the fresh backup" contains "OK    Last backup is"
BACKUP_DIR="$TMP/empty" "$S/70-health-check.sh" >"$TMP/last" 2>&1
check "health: warns when there is no backup" contains "WARN  Backup folder"
DISK_FAIL=0 DISK_WARN=0 BACKUP_DIR="$TMP/bk" "$S/70-health-check.sh" >"$TMP/last" 2>&1; rc=$?
check "health: disk threshold gives exit 2" bash -c "[ $rc -eq 2 ]"

printf '\n%d passed, %d failed\n' "$pass" "$failn"
[ "$failn" -eq 0 ]
