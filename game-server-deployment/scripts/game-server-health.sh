#!/bin/bash
# Read-only health report. Run as root to inspect Docker and private backups.
printf '\n=== GAME SERVER HEALTH ===\n%s\nHost: %s\nUptime: %s\n' "$(date)" "$(hostname)" "$(uptime -p)"
printf '\n=== SERVICES ===\n'
for service in nginx php8.3-fpm mariadb redis-server pteroq cron tailscaled qemu-guest-agent docker containerd wings; do
    status=$(systemctl is-active "$service" 2>/dev/null)
    printf '%-22s %s\n' "$service" "$status"
done
printf '\n=== CPU AND MEMORY ===\n'; nproc; uptime; free -h
printf '\n=== DISK ===\n'; df -h /
printf '\n=== CONTAINERS ===\n'; docker ps --format 'table {{.Names}}\t{{.Status}}'; docker stats --no-stream
printf '\n=== BACKUPS ===\n'; du -sh /var/lib/pterodactyl/backups /root/game-server-config-backups 2>/dev/null
printf '\n=== CERTIFICATE ===\n'; openssl x509 -in /etc/ssl/tailscale/fullchain.pem -noout -dates
printf '\n=== FAILED SERVICES ===\n'; systemctl --failed --no-pager
