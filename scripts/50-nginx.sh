#!/usr/bin/env bash
# Nginx with safe defaults and one static site.
#
#   sudo ./50-nginx.sh --domain example.com                # dry run
#   sudo ./50-nginx.sh --domain example.com --apply
#
# What it sets up:
#  * server_tokens off (hides the nginx version)
#  * a catch-all default server that closes the connection for unknown host names (return 444)
#  * a server block for --domain serving /var/www/<domain> with basic security headers
#  * checks with `nginx -t` before reloading; on failure the new files are removed
# It does NOT set up HTTPS. After DNS points at the server, add a certificate (for example with certbot)
# and then add the HSTS header yourself.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

DOMAIN=""
NGINX_DIR="${NGINX_DIR:-/etc/nginx}"
WEB_ROOT_BASE="${WEB_ROOT_BASE:-/var/www}"
args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --domain) DOMAIN="${2:-}"; shift 2 ;;
        *) args+=("$1"); shift ;;
    esac
done
parse_flags "${args[@]+"${args[@]}"}"
[ -n "$DOMAIN" ] || die "Give a domain: --domain example.com"
[[ "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || die "Invalid domain name: $DOMAIN"
preflight

pkg_install nginx
root="$WEB_ROOT_BASE/$DOMAIN"
run mkdir -p "$root"
if [ "$APPLY" = 1 ] && [ ! -f "$root/index.html" ]; then
    printf '<!doctype html><title>%s</title><h1>%s</h1><p>It works.</p>\n' "$DOMAIN" "$DOMAIN" > "$root/index.html"
fi

write_file "$NGINX_DIR/conf.d/00-hardening.conf" 0644 <<'CONF'
# Managed by linux-server-admin (50-nginx.sh)
server_tokens off;
CONF

write_file "$NGINX_DIR/sites-available/00-default-deny" 0644 <<'CONF'
# Managed by linux-server-admin (50-nginx.sh)
# Requests for host names we do not serve get the connection closed.
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 444;
}
CONF

write_file "$NGINX_DIR/sites-available/$DOMAIN" 0644 <<CONF
# Managed by linux-server-admin (50-nginx.sh)
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN www.$DOMAIN;
    root $root;
    index index.html;

    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    location / {
        try_files \$uri \$uri/ =404;
    }

    # Do not serve hidden files such as .git or .env
    location ~ /\. {
        deny all;
        return 404;
    }
}
CONF

run ln -sfn "$NGINX_DIR/sites-available/00-default-deny" "$NGINX_DIR/sites-enabled/00-default-deny"
run ln -sfn "$NGINX_DIR/sites-available/$DOMAIN" "$NGINX_DIR/sites-enabled/$DOMAIN"
# Ubuntu's stock default site also claims default_server on port 80, so it must go.
if [ -e "$NGINX_DIR/sites-enabled/default" ] || [ -L "$NGINX_DIR/sites-enabled/default" ]; then
    run rm -f "$NGINX_DIR/sites-enabled/default"
fi

if [ "$APPLY" = 1 ]; then
    if ! nginx -t; then
        rm -f "$NGINX_DIR/sites-enabled/$DOMAIN" "$NGINX_DIR/sites-enabled/00-default-deny"
        die "nginx -t failed. The new site links were removed. Nginx was not reloaded."
    fi
    systemctl enable --now nginx
    systemctl reload nginx
    log "Nginx is serving $DOMAIN from $root"
fi
