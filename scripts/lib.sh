#!/usr/bin/env bash
# Shared helpers. Source this file; do not run it.
# Every changing script is a DRY RUN unless you pass --apply.

APPLY=0
POSITIONAL=()

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
warn() { log "WARNING: $*" >&2; }
die() { log "ERROR: $*" >&2; exit 1; }

parse_flags() {
    # Sets APPLY and leaves the other arguments in POSITIONAL.
    POSITIONAL=()
    local a
    for a in "$@"; do
        case "$a" in
            --apply) APPLY=1 ;;
            *) POSITIONAL+=("$a") ;;
        esac
    done
}

require_root() {
    [ "$(id -u)" -eq 0 ] || die "Run as root (use sudo) when you pass --apply."
}

preflight() {
    # Call at the start of every changing script, after parse_flags.
    if [ "$APPLY" = 1 ]; then
        require_root
    else
        log "DRY RUN: nothing will be changed. Add --apply to make the changes."
    fi
}

run() {
    if [ "$APPLY" = 1 ]; then
        "$@"
    else
        log "DRY RUN: $*"
    fi
}

backup_file() {
    # Keep a timestamped copy before overwriting a config file.
    if [ -f "$1" ]; then
        cp -p "$1" "$1.bak.$(date +%Y%m%d%H%M%S)"
    fi
}

write_file() {
    # write_file PATH MODE  < content on stdin
    local path=$1 mode=${2:-0644} tmp
    tmp=$(mktemp)
    cat >"$tmp"
    if [ "$APPLY" = 1 ]; then
        mkdir -p "$(dirname "$path")"
        backup_file "$path"
        install -m "$mode" "$tmp" "$path"
        log "Wrote $path"
    else
        log "DRY RUN: would write $path (mode $mode):"
        sed 's/^/    | /' "$tmp"
    fi
    rm -f "$tmp"
}

pkg_install() {
    run env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "Missing command: $1"
}
