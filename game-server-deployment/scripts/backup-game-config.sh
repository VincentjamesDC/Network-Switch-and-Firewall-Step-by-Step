#!/bin/bash
# Contains credentials. Keep all output private and encrypt off-host copies.
set -euo pipefail
umask 077
[[ $EUID -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }
BACKUP_DIR=/root/game-server-config-backups
KEEP=3
STAMP=$(date +'%Y-%m-%d_%H-%M-%S')
install -d -m 700 "$BACKUP_DIR"
exec 9>"$BACKUP_DIR/.backup.lock"
flock -n 9 || { echo 'Backup already running.'; exit 0; }
WORK_DIR=$(mktemp -d "$BACKUP_DIR/.working.XXXXXX")
ARCHIVE="$BACKUP_DIR/game-config-$STAMP.tar.gz"
trap 'rm -rf -- "$WORK_DIR"; rm -f -- "$ARCHIVE.partial"' EXIT
mariadb-dump --single-transaction --quick panel > "$WORK_DIR/panel.sql"
tar -czf "$WORK_DIR/configuration.tar.gz" -C / \
    var/www/pterodactyl/.env \
    etc/pterodactyl \
    etc/nginx/sites-available/pterodactyl.conf \
    etc/systemd/system/pteroq.service \
    etc/systemd/system/wings.service \
    etc/ssl/tailscale \
    etc/netplan \
    usr/local/sbin/renew-tailscale-cert.sh \
    usr/local/sbin/backup-game-config.sh \
    usr/local/sbin/game-server-health.sh
crontab -l > "$WORK_DIR/root-crontab.txt" || true
crontab -u www-data -l > "$WORK_DIR/www-data-crontab.txt" || true
tar -tzf "$WORK_DIR/configuration.tar.gz" > /dev/null
test -s "$WORK_DIR/panel.sql"
tar -czf "$ARCHIVE.partial" -C "$WORK_DIR" .
tar -tzf "$ARCHIVE.partial" > /dev/null
mv -- "$ARCHIVE.partial" "$ARCHIVE"
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'game-config-*.tar.gz' -printf '%f\n' \
  | sort -r | tail -n +"$((KEEP+1))" | while IFS= read -r OLD_BACKUP; do
    rm -- "$BACKUP_DIR/$OLD_BACKUP"
  done
echo "Backup completed: $ARCHIVE"
