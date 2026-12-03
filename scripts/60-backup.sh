#!/usr/bin/env bash
# Backup with rotation. Makes one tar.gz of the chosen paths, writes a SHA-256 file, checks the archive,
# and keeps only the newest KEEP backups.
#
#   sudo ./60-backup.sh
#   sudo BACKUP_PATHS="/etc /var/www /home" KEEP=14 ./60-backup.sh
#
# Settings (environment variables):
#   BACKUP_DIR    where backups go             (default /var/backups/server-admin)
#   BACKUP_PATHS  space-separated paths        (default "/etc /var/www /home")
#   KEEP          how many backups to keep     (default 7)
#
# Notes: backups are readable by root only. They stay on THIS machine, so copy them somewhere else too
# (another host or object storage). This script does not do that.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

BACKUP_DIR="${BACKUP_DIR:-/var/backups/server-admin}"
BACKUP_PATHS="${BACKUP_PATHS:-/etc /var/www /home}"
KEEP="${KEEP:-7}"
case "$KEEP" in ''|*[!0-9]*|0) die "KEEP must be a number of 1 or more." ;; esac

umask 077
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

# One run at a time
exec 9>"$BACKUP_DIR/.lock"
flock -n 9 || die "Another backup is already running."

# Only back up paths that exist
paths=()
for p in $BACKUP_PATHS; do
    if [ -e "$p" ]; then paths+=("$p"); else warn "Skipping missing path: $p"; fi
done
[ "${#paths[@]}" -gt 0 ] || die "None of the backup paths exist."

host="$(hostname -s)"
stamp="$(date +%Y%m%d-%H%M%S)"
archive="$BACKUP_DIR/backup-$host-$stamp.tar.gz"

log "Backing up: ${paths[*]}"
rc=0
tar --create --gzip --file "$archive" --warning=no-file-changed "${paths[@]}" 2>"$archive.err" || rc=$?
# tar exit 1 means "some files changed while reading". That is normal on a live server, so only warn.
if [ "$rc" -gt 1 ]; then
    cat "$archive.err" >&2 || true
    rm -f "$archive" "$archive.err"
    die "tar failed with exit code $rc."
fi
[ "$rc" -eq 0 ] || warn "Some files changed while being backed up (tar exit 1)."
rm -f "$archive.err"

gzip -t "$archive" || die "Archive failed the integrity check: $archive"
tar --list --file "$archive" >/dev/null || die "Archive cannot be listed: $archive"
( cd "$BACKUP_DIR" && sha256sum "$(basename "$archive")" > "$(basename "$archive").sha256" )
log "Created $archive ($(du -h "$archive" | cut -f1))"

# Rotation: newest first, delete everything after KEEP
mapfile -t old < <(ls -1t "$BACKUP_DIR"/backup-"$host"-*.tar.gz 2>/dev/null | tail -n +"$((KEEP + 1))")
for f in "${old[@]+"${old[@]}"}"; do
    rm -f -- "$f" "$f.sha256"
    log "Removed old backup: $f"
done
log "Done. Keeping the newest $KEEP backups."
