#!/bin/bash
# Run as root. Review paths and service names before installation.
set -euo pipefail
umask 077
[[ $EUID -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }
CERT_DIR=/etc/ssl/tailscale
STATE_FILE="$CERT_DIR/.applied.sha256"
install -d -m 700 "$CERT_DIR"
exec 9>"$CERT_DIR/.renew.lock"
flock -n 9 || exit 0
FQDN=$(tailscale status --json | jq -er '.Self.DNSName' | sed 's/\.$//')
[[ "$FQDN" =~ ^[a-zA-Z0-9.-]+\.ts\.net$ ]] || { echo 'Invalid Tailscale hostname.' >&2; exit 1; }
WORK=$(mktemp -d "$CERT_DIR/.renew.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT
tailscale cert --cert-file="$WORK/fullchain.pem" --key-file="$WORK/privkey.pem" "$FQDN"
openssl x509 -in "$WORK/fullchain.pem" -noout -checkend 0
openssl x509 -in "$WORK/fullchain.pem" -noout -checkhost "$FQDN"
CERT_PUB=$(openssl x509 -in "$WORK/fullchain.pem" -pubkey -noout | openssl pkey -pubin -outform DER | sha256sum | awk '{print $1}')
KEY_PUB=$(openssl pkey -in "$WORK/privkey.pem" -pubout -outform DER | sha256sum | awk '{print $1}')
[[ "$CERT_PUB" == "$KEY_PUB" ]] || { echo 'Certificate/key mismatch.' >&2; exit 1; }
NEW=$(sha256sum "$WORK/fullchain.pem" | awk '{print $1}')
CURRENT=$(sha256sum "$CERT_DIR/fullchain.pem" 2>/dev/null | awk '{print $1}' || true)
APPLIED=$(cat "$STATE_FILE" 2>/dev/null || true)
if [[ "$NEW" != "$CURRENT" || ! -s "$CERT_DIR/privkey.pem" ]] || ! cmp -s "$WORK/privkey.pem" "$CERT_DIR/privkey.pem"; then
    chmod 644 "$WORK/fullchain.pem"
    chmod 600 "$WORK/privkey.pem"
    mv -f "$WORK/fullchain.pem" "$CERT_DIR/fullchain.pem"
    mv -f "$WORK/privkey.pem" "$CERT_DIR/privkey.pem"
    APPLIED=''
fi
if [[ "$NEW" != "$APPLIED" ]]; then
    nginx -t
    systemctl reload nginx
    if systemctl is-active --quiet wings; then
        systemctl restart wings
    fi
    printf '%s\n' "$NEW" > "$STATE_FILE.tmp"
    mv -f "$STATE_FILE.tmp" "$STATE_FILE"
    echo 'Certificate applied; active services refreshed.'
else
    echo 'Certificate unchanged; restart not required.'
fi
