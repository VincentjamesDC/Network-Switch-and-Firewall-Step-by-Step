# Private Game Server Homelab

**Proxmox VE 9 · Ubuntu Server 24.04 LTS · Pterodactyl 1.x · Wings · Docker · Tailscale · ARK: Survival Evolved**

A seven-stage installation, configuration, deployment and maintenance runbook for a private game server running on a 12th-generation Intel Core i7 NUC with 32 GiB RAM. Designed for 3–5 friends, with room for additional game servers without paying for a domain or static public IP.

![Homelab architecture](assets/architecture.png)

> [!IMPORTANT]
> This is a reproduction guide, not a script to rerun on an existing working installation. Commands that create databases, generate encryption keys, reinstall games or change networking are for a fresh deployment only. Back up before changing a working system. All hostnames, credentials, IP addresses and UUIDs are examples or placeholders. Do not publish live credentials or private infrastructure identifiers.

## Contents

- [Deployment profile](#deployment-profile)
- [Stage 1 — Proxmox VM and Ubuntu](#stage-1--proxmox-vm-and-ubuntu)
- [Stage 2 — Tailscale](#stage-2--tailscale)
- [Stage 3 — Pterodactyl Panel](#stage-3--pterodactyl-panel)
- [Stage 4 — Docker and Wings](#stage-4--docker-and-wings)
- [Stage 5 — ARK dedicated server](#stage-5--ark-dedicated-server)
- [Stage 6 — Multiplayer and access security](#stage-6--multiplayer-and-access-security)
- [Stage 7 — Backups and maintenance](#stage-7--backups-and-maintenance)
- [Disaster recovery](#disaster-recovery)
- [Troubleshooting and command reference](#troubleshooting-and-command-reference)
- [Interactive configuration generator](#interactive-configuration-generator)
- [Deployment record and references](#deployment-record-and-references)

## Deployment profile

| Component | Baseline |
|---|---|
| Host | Intel NUC, Core i7 12th gen, 32 GiB physical RAM |
| Hypervisor | Proxmox VE 9 |
| Guest | Ubuntu Server 24.04 LTS, KVM VM |
| VM name / guest hostname | `Game-Server` / `game-server01` (examples) |
| Guest username | `gs` (example) |
| VM resources | 6 vCPU, CPU type `host`, 16 GiB fixed RAM, 250 GiB SSD-backed disk if available |
| Panel and Wings | Same VM, Pterodactyl stable 1.x |
| Documented release baseline | Panel v1.15.3 / Wings v1.13.6; verify installed versions and compatibility |
| PHP / database / cache | PHP 8.3, MariaDB, Redis |
| Web server | Nginx, HTTPS using Tailscale certificate |
| Node | `Game-Server-01`, location `HOME-LAB` |
| Node limits | 12,288 MiB RAM; 180,000 MiB disk only if capacity permits |
| First game | ARK: Survival Evolved (Steam PC), The Island, vanilla PvE |
| ARK resources | 400% CPU, 10,240 MiB RAM, 102,400 MiB disk, 0 swap |
| Players | 3–5 expected; 10 maximum configured |
| Timezone | Asia/Manila (UTC+8) |
| Remote access | Tailscale, no exit node or subnet advertisement needed |
| Costs | No additional software subscription within applicable free plan limits; power and internet excluded |

![Resource allocation plan](assets/resources.png)

The proposed physical memory budget is 16 GiB for the game VM, 4 GiB host reserve, 8 GiB other VMs/LXCs and 4 GiB headroom. These are estimates, not measured utilization. Keep at least a few GiB free and check actual disk capacity before setting node limits. Other games can be installed but should not all be started simultaneously if their combined RAM exceeds the node budget.

## Stage 1 — Proxmox VM and Ubuntu

### 1.1 Prepare host and ISO

In the **Proxmox host shell**:

```bash
free -h
pvesm status
df -h
```

Download the current Ubuntu **24.04 LTS AMD64 Server** ISO from [Ubuntu releases](https://releases.ubuntu.com/24.04/). In Proxmox: node → ISO-enabled storage (`local` or `VM-ISOs`, if configured) → ISO Images → Upload or Download from URL.

### 1.2 Create VM

In Proxmox select **Create VM**. Use the next available VM ID; do not reuse an existing ID.

| Tab | Setting |
|---|---|
| General | Name `Game-Server` or `game-server01` |
| OS | Ubuntu Server ISO, Linux, modern kernel |
| System | q35, OVMF (UEFI), EFI disk, pre-enroll keys, VirtIO SCSI single, QEMU Guest Agent enabled; no TPM |
| Disks | SCSI0, 250 GiB if available (150 GiB minimum planning alternative), SSD emulation, discard, IO thread, backup enabled; QCOW2 for directory storage or appropriate backend format |
| CPU | 1 socket, 6 cores, type `host`, default CPU limits, NUMA off |
| Memory | 16384 MiB; disable ballooning |
| Network | VirtIO, LAN bridge (typically `vmbr0`), VLAN only if required, firewall checkbox enabled if using Proxmox firewall |
| Confirm | Start after created |

![Sample VM settings — illustrative](assets/vm-settings.png)

### 1.3 Ubuntu installer

1. Boot **Try or Install Ubuntu Server**. Select English / desired keyboard and normal Ubuntu Server (not minimized).
2. Use DHCP initially; keep proxy empty and verify mirror connectivity.
3. Guided storage: entire **virtual** disk, ext4, no LVM for this simple setup, no encryption unless planned. Verify you selected only the new VM disk.
4. Set hostname `game-server01` and non-root username `gs` (or your chosen user). Use a strong password.
5. Skip Ubuntu Pro and optional snaps. Install OpenSSH Server; prefer SSH keys, or temporarily allow passwords while configuring keys.
6. Finish installation, eject ISO from VM Hardware → CD/DVD Drive → Do not use any media, reboot.

### 1.4 Update and prepare Ubuntu

All commands from here are **inside the guest** unless explicitly labeled host shell.

```bash
cat /etc/os-release
uname -r
hostnamectl
sudo apt update
sudo apt install -y software-properties-common
sudo add-apt-repository universe -y
sudo apt update && sudo apt upgrade -y
sudo apt install -y curl wget git nano unzip zip tar htop btop ncdu tree jq \
  net-tools dnsutils traceroute ca-certificates gnupg lsb-release \
  openssh-server qemu-guest-agent
sudo timedatectl set-timezone Asia/Manila
sudo timedatectl set-ntp true
sudo systemctl enable --now ssh
sudo systemctl enable --now fstrim.timer
sudo reboot
```

### 1.5 QEMU Guest Agent

In Proxmox: VM → Options → QEMU Guest Agent → Edit → **Use QEMU Guest Agent**, type VirtIO. Freeze/thaw on backup and trim on disk move may be enabled if appropriate.

If you enable it after the VM was started, power the VM completely off and start it again (not just an internal reboot):

```bash
sudo poweroff
```

Start from Proxmox, then inside the VM:

```bash
ls -l /dev/virtio-ports/
sudo systemctl start qemu-guest-agent
systemctl status qemu-guest-agent --no-pager
```

Expected: `org.qemu.guest_agent.0` exists and service is `active (running)`. `Loaded: ... static` is normal.

![Actual troubleshooting screenshot, cropped to remove identifiers](assets/guest-agent-disabled.png)

**Observed issue:** Guest Agent was disabled in Proxmox; systemd waited for a missing VirtIO device and failed with `Dependency failed`. Enabling the option and cold-starting the VM resolved it. No reinstall was needed.

If still unavailable, run `sudo modprobe virtio_console` in the guest. On the **host**, use `qm list`, `qm config VMID | grep agent`, and `qm agent VMID ping` (replace `VMID` with the actual numeric ID).

### 1.6 Static private IP / DHCP reservation

Prefer a DHCP reservation if available; otherwise use Netplan via the Proxmox console to avoid SSH lockout. Identify interface, routes and current YAML:

```bash
ip -br addr
ip route
resolvectl status
ls -l /etc/netplan/
sudo cp -a /etc/netplan /root/netplan-backup
```

Use [config/netplan.example.yaml](config/netplan.example.yaml) or the [interactive generator](docs/index.html). Replace interface, IP/prefix, gateway and DNS with actual LAN values. Pick a free IP outside the DHCP pool or reserve it. Edit the active YAML; avoid conflicting definitions in multiple files. Check whether cloud-init manages it before replacing it.

```bash
sudo nano /etc/netplan/00-installer-config.yaml  # use actual filename
sudo chmod 600 /etc/netplan/*.yaml
sudo netplan generate
sudo netplan try
# Confirm only if network works; otherwise let it roll back.
sudo netplan apply
ip -br addr
ip route
ping -c 4 1.1.1.1
getent hosts github.com
curl -I https://github.com
```

From Windows, test `ssh gs@VM_LAN_IP` (replace placeholder). Verify `nproc`, `free -h`, `lsblk`, `df -h /`, `systemctl --failed` and `timedatectl`.

### 1.7 Startup and clean backup

Proxmox VM Options: Start at boot = Yes, startup order = 3, startup delay = 30 seconds, shutdown timeout = 180 seconds (increase if ARK needs more time), guest agent enabled. Enable AC power recovery in NUC BIOS later.

VM → Backup → Backup Now: backup-enabled storage, Stop mode, ZSTD, notes `Stage 1 - Clean Ubuntu installation`. Protect baseline if desired and copy off-host. Verify storage before creating archives.

## Stage 2 — Tailscale

### 2.1 Install and authenticate

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo systemctl enable --now tailscaled
sudo tailscale up --hostname=game-server01
tailscale status
tailscale ip -4
systemctl is-active tailscaled
systemctl is-enabled tailscaled
```

Follow the authentication URL and approve the device if required in [Machines](https://login.tailscale.com/admin/machines). Use a personal gaming tailnet, not an office network. Disable device key expiry for the trusted unattended VM only if your security policy permits; revoke access if compromised.

### 2.2 MagicDNS and certificates

In [DNS settings](https://login.tailscale.com/admin/dns), enable MagicDNS and HTTPS Certificates. Leave unrelated DNS configuration alone. The full hostname becomes public in certificate transparency logs; the server itself remains private unless exposed separately.

```bash
FQDN=$(tailscale status --json | jq -r '.Self.DNSName' | sed 's/\.$//')
printf '%s\n' "$FQDN"
sudo install -d -m 700 /etc/ssl/tailscale
sudo tailscale cert --cert-file=/etc/ssl/tailscale/fullchain.pem \
  --key-file=/etc/ssl/tailscale/privkey.pem "$FQDN"
sudo chmod 644 /etc/ssl/tailscale/fullchain.pem
sudo chmod 600 /etc/ssl/tailscale/privkey.pem
sudo openssl x509 -in /etc/ssl/tailscale/fullchain.pem -noout -subject -issuer -dates
```

Exported certificates need renewal; see Stage 7. Keep the full `.ts.net` name for TLS, not the bare MagicDNS short name.

![Sample Tailscale configuration — illustrative](assets/tailscale-settings.png)

### 2.3 Remote connectivity

On the Windows admin PC connected to Tailscale:

```powershell
tailscale ping game-server01
Test-NetConnection game-server01 -Port 22
ssh gs@game-server01
```

In Ubuntu, `tailscale netcheck` reports NAT/UDP connectivity. A direct peer connection is preferred for latency; DERP relays can work with higher latency. Reboot the VM once and verify that it reconnects without authentication. Test from a different internet connection. No exit node, subnet route, Funnel, Serve, paid domain or public router forwarding is needed here.

## Stage 3 — Pterodactyl Panel

### 3.1 Dependencies

This guide targets **stable 1.x**, not Pterodactyl 2.x. The release baseline is pinned for reproducibility; for a new deployment, review current stable security releases and compatibility before choosing a version. Do not reinstall an existing Panel.

```bash
sudo apt update
sudo apt install -y php8.3 php8.3-{cli,common,fpm,mysql,gd,mbstring,bcmath,xml,curl,zip,intl} \
  nginx mariadb-server mariadb-client redis-server cron curl tar unzip git ca-certificates composer
sudo systemctl enable --now nginx mariadb redis-server php8.3-fpm cron
php -v
composer --version
mariadb --version
nginx -v
redis-cli ping
systemctl is-active nginx mariadb redis-server php8.3-fpm cron
```

### 3.2 Database

```bash
sudo mariadb-secure-installation
openssl rand -hex 24
sudo mariadb
```

Keep root unix_socket authentication, remove anonymous users/test database, disallow remote root, reload privileges. Save your generated DB password securely. At MariaDB prompt (substitute the password, never commit it):

```sql
CREATE DATABASE panel;
CREATE USER 'pterodactyl'@'127.0.0.1' IDENTIFIED BY 'REPLACE_WITH_GENERATED_PASSWORD';
GRANT ALL PRIVILEGES ON panel.* TO 'pterodactyl'@'127.0.0.1';
FLUSH PRIVILEGES;
EXIT;
```

```bash
mariadb -h 127.0.0.1 -u pterodactyl -p panel
# Type EXIT; after verifying login.
```

Keep MariaDB and Redis listening locally; never expose them to the internet.

### 3.3 Download and initialize Panel

```bash
sudo mkdir -p /var/www/pterodactyl
cd /var/www/pterodactyl
PANEL_VERSION=v1.15.3
sudo curl -fL -o panel.tar.gz \
  "https://github.com/pterodactyl/panel/releases/download/$PANEL_VERSION/panel.tar.gz"
sudo tar -xzf panel.tar.gz
sudo chmod -R 755 storage/* bootstrap/cache/
sudo cp .env.example .env
sudo env COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader
sudo php artisan key:generate --force
```

**Generate `APP_KEY` only on fresh installation.** Save it securely from `.env` outside the VM; never post it. If Composer fails, resolve missing extensions or version compatibility before continuing.

```bash
sudo php artisan p:environment:setup
sudo php artisan p:environment:database
```

| Setup prompt | Value |
|---|---|
| Egg author email | Your own email |
| App URL | `https://YOUR_FULL_TAILSCALE_FQDN` |
| Timezone | `Asia/Manila` |
| Cache / session / queue | Redis |
| Redis host / password / port | `127.0.0.1` / blank (if no password configured) / `6379` |
| UI settings editor | Yes |
| Anonymous telemetry | No (preference) |
| DB host / port / database | `127.0.0.1` / `3306` / `panel` |
| DB user / password | `pterodactyl` / generated password |

SMTP is intentionally deferred for this private setup. Edit `.env`: set `MAIL_MAILER=array` if supported by the installed version. Password resets and email notifications will not be delivered; configure real SMTP if needed.

```bash
sudo nano /var/www/pterodactyl/.env
sudo php artisan config:clear
sudo php artisan migrate --seed --force
sudo php artisan migrate:status
sudo php artisan p:user:make
```

Create an administrator using your email and a strong unique password; username `gsadmin` is an example. Then:

```bash
sudo chown -R www-data:www-data /var/www/pterodactyl
sudo chmod 640 /var/www/pterodactyl/.env
sudo -u www-data php artisan optimize:clear
```

### 3.4 Scheduler and queue

```bash
sudo crontab -u www-data -e
```

Add exactly one line:

```cron
* * * * * /usr/bin/php /var/www/pterodactyl/artisan schedule:run >> /dev/null 2>&1
```

Copy the provided [pteroq.service](config/pteroq.service) to `/etc/systemd/system/pteroq.service` (commands assume this repo is extracted and your shell is in its root):

```bash
sudo install -m 644 config/pteroq.service /etc/systemd/system/pteroq.service
sudo systemctl daemon-reload
sudo systemctl enable --now pteroq
systemctl status pteroq --no-pager
sudo crontab -u www-data -l
```

### 3.5 Nginx and Tailscale TLS

Use [config/pterodactyl.conf](config/pterodactyl.conf) or the [generator](docs/index.html). Replace `YOUR_FULL_TAILSCALE_FQDN` with the full hostname from Stage 2. The configuration uses TLS 443, PHP-FPM 8.3, Tailscale and loopback source ranges, and no HTTP listener. Source IP ranges alone are not identity-based access control; configure Tailscale grants in Stage 6 and restrict LAN/public ingress as needed. Check for other Nginx sites before removing the default symlink.

```bash
sudo install -m 644 config/pterodactyl.conf /etc/nginx/sites-available/pterodactyl.conf
sudo nano /etc/nginx/sites-available/pterodactyl.conf
sudo rm -f /etc/nginx/sites-enabled/default
sudo ln -s /etc/nginx/sites-available/pterodactyl.conf /etc/nginx/sites-enabled/pterodactyl.conf
sudo nginx -t
sudo systemctl reload nginx
sudo ss -tulpn | grep -E ':(443|3306|6379)\b'
```

Only reload after `nginx -t` succeeds. From Windows, open `https://YOUR_FULL_TAILSCALE_FQDN` with Tailscale connected and log in. A blank game server list is normal.

![Illustrative Panel dashboard](assets/panel-dashboard.png)

Install [certificate renewal script](scripts/renew-tailscale-cert.sh) now (it handles Wings being absent), or during Stage 7:

```bash
sudo install -m 750 scripts/renew-tailscale-cert.sh /usr/local/sbin/renew-tailscale-cert.sh
sudo /usr/local/sbin/renew-tailscale-cert.sh
sudo crontab -e
```

Add `0 4 * * * /usr/local/sbin/renew-tailscale-cert.sh >> /var/log/tailscale-cert-renewal.log 2>&1` once.

### 3.6 Validate and back up

```bash
systemctl is-active nginx php8.3-fpm mariadb redis-server pteroq cron tailscaled
FQDN=$(tailscale status --json | jq -r '.Self.DNSName' | sed 's/\.$//')
curl -I "https://$FQDN"
```

From Windows: `Test-NetConnection YOUR_FULL_TAILSCALE_FQDN -Port 443`. Reboot and verify Panel is still accessible. Create Stage 3 Proxmox backup (Stop mode, ZSTD).

## Stage 4 — Docker and Wings

### 4.1 Install Docker Engine

Verify CPU architecture (`uname -m` should show `x86_64`), available RAM/disk and that no existing Docker install needs preserving. Run the following for a clean VM, using [Docker's Ubuntu instructions](https://docs.docker.com/engine/install/ubuntu/).

```bash
sudo apt update
sudo apt install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources <<EOF_DOCKER
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF_DOCKER
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker containerd
sudo docker version
sudo docker compose version
sudo docker run --rm hello-world
sudo docker info
```

No need to add the admin user to `docker` group (root-equivalent privileges). Wings runs as a system service. Avoid exposing Docker API.

### 4.2 Download Wings

```bash
sudo mkdir -p /etc/pterodactyl /var/lib/pterodactyl/{volumes,backups} /var/log/pterodactyl
WINGS_VERSION=v1.13.6
sudo curl -fL -o /usr/local/bin/wings \
  "https://github.com/pterodactyl/wings/releases/download/$WINGS_VERSION/wings_linux_amd64"
sudo chmod 755 /usr/local/bin/wings
wings version
which wings
df -BM /var/lib/pterodactyl/volumes
```

> [!NOTE]
> **Observed correction:** `wings --version` failed with `unknown flag: --version`. Use **`wings version`** instead. This worked on the actual installation.

### 4.3 Create location and node

Panel → Administration → Locations → Create New. Short code `HOME-LAB`, description `Home Lab Dedicated Game Servers`.

Panel → Administration → Nodes → Create New:

| Field | Value |
|---|---|
| Name | `Game-Server-01` |
| Location | `HOME-LAB` |
| Visibility | Private (placement setting, not a firewall) |
| FQDN | Full Tailscale hostname, no scheme/port/trailing slash |
| SSL | Use SSL Connection |
| Behind proxy | No |
| Server file directory | `/var/lib/pterodactyl/volumes` |
| Total memory | `12288` MiB |
| Memory over-allocation | `0` |
| Total disk | `180000` MiB **only if available**; leave space for OS, Docker images, updates and backups |
| Disk over-allocation | `0` |
| Daemon port | `8080` |
| Daemon SFTP port | `2022` |

![Illustrative node creation form](assets/node-settings.png)

Calculate disk limit from actual free space, e.g. subtract 50 GiB from available disk. The generator can help. A red heartbeat is normal until Wings runs.

### 4.4 Apply generated node configuration and TLS

Panel → Nodes → Game-Server-01 → Configuration. Copy the **actual generated YAML** into `/etc/pterodactyl/config.yml`; never use a fabricated token. Do not store the live file in Git.

```bash
sudo nano /etc/pterodactyl/config.yml
sudo chown root:root /etc/pterodactyl/config.yml
sudo chmod 600 /etc/pterodactyl/config.yml
FQDN=$(tailscale status --json | jq -r '.Self.DNSName' | sed 's/\.$//')
sudo mkdir -p "/etc/letsencrypt/live/$FQDN"
sudo ln -s /etc/ssl/tailscale/fullchain.pem "/etc/letsencrypt/live/$FQDN/fullchain.pem"
sudo ln -s /etc/ssl/tailscale/privkey.pem "/etc/letsencrypt/live/$FQDN/privkey.pem"
sudo ls -l "/etc/letsencrypt/live/$FQDN/"
sudo grep -E 'cert:|key:|remote:' /etc/pterodactyl/config.yml
```

If links already exist, inspect them before changing. This retains the generated certificate paths without installing Certbot. Alternatively edit Wings `api.ssl.cert` and `key` to the original `/etc/ssl/tailscale` paths if appropriate. Confirm `api.ssl.enabled: true`, port 8080 and remote Panel HTTPS URL. Never disclose tokens or private keys.

### 4.5 Start Wings and configure systemd

```bash
sudo wings --debug
```

Check for a successful API request, Docker network setup, HTTPS/SFTP listeners and green node heartbeat. Press Ctrl+C to stop the foreground instance. Install [config/wings.service](config/wings.service):

```bash
sudo install -m 644 config/wings.service /etc/systemd/system/wings.service
sudo systemctl daemon-reload
sudo systemctl enable --now wings
systemctl status wings --no-pager
sudo journalctl -u wings -n 50 --no-pager
sudo docker network ls
sudo docker network inspect pterodactyl_nw
sudo ss -tulpn | grep -E ':(443|8080|2022)\b'
```

Service waits for the Tailscale interface before startup. Default Docker bridge is recommended; check for overlapping subnets before changing it. Do not run debug mode and the systemd service simultaneously.

```bash
FQDN=$(tailscale status --json | jq -r '.Self.DNSName' | sed 's/\.$//')
curl -i "https://$FQDN:8080/api/system"
```

An authentication error (e.g. 401) from an unauthenticated API request is expected; TLS failures/timeouts are not. Test Windows TCP ports 8080 and 2022 using `Test-NetConnection`. Check green heartbeat in Panel.

### 4.6 Port allocations

Panel → Nodes → Game-Server-01 → Allocation. Use the actual Tailscale IPv4 reported by `tailscale ip -4`, **not** the public IP. Add range `7777-7778` and separate `27015`; `27020` only if external RCON required.

| Service | Port | Protocol | Intended access |
|---|---:|---|---|
| SSH | 22 | TCP | Admin |
| Panel | 443 | TCP | Admin |
| Wings API | 8080 | TCP | Admin |
| Wings SFTP | 2022 | TCP | Admin |
| ARK game | 7777 | UDP | Players |
| ARK peer/raw | 7778 | UDP | Players |
| Steam query | 27015 | UDP | Players |
| RCON | 27020 | TCP | Internal only unless explicitly needed |
| MariaDB / Redis | 3306 / 6379 | TCP | Local only |

Allocations reserve host IP/port pairs; game and Docker determine protocols. Binding them to Tailscale IP avoids ordinary LAN/public game bindings, but verify actual Docker mappings and host firewall. Docker-published ports can bypass UFW rules; use appropriate Docker-aware firewall rules if needed. Wings admin listeners may be on all interfaces; restrict LAN access separately if needed.

Future games: Minecraft Java TCP 25565; Bedrock UDP 19132; Valheim UDP 2456–2457; Terraria TCP 7777 (use another port such as 7780 to avoid Pterodactyl allocation collision); Project Zomboid UDP 16261–16262; Palworld UDP 8211. Verify per-Egg requirements.

Reboot and verify `systemctl is-active tailscaled docker wings nginx pteroq`, node green, Docker network and Tailscale connectivity. Create Stage 4 clean infrastructure Proxmox backup before games are installed.

## Stage 5 — ARK dedicated server

### 5.1 Import Egg

Use [ARK: Survival Evolved Egg catalog](https://eggs.pterodactyl.io/egg/games-ark-survival-evolved/) (not Survival Ascended). Download the JSON. Review its startup/installer before trusting it. Create Nest `Survival Games` → Import Egg → select JSON and new Nest. Preserve default eggs. Confirm App ID `376030`, source runtime image from Egg (documented `ghcr.io/ptero-eggs/games:source`), stop command `^C`, map `TheIsland`.

The Egg installs SteamCMD and dedicated server with anonymous Steam login by default; no extra Steam account/license for server. Do not enter personal Steam credentials or install SteamCMD manually on the VM for this workflow.

### 5.2 Create server

Administration → Servers → Create New:

| Field | Value |
|---|---|
| Name / owner | `ARK-ASE-01` / your admin account |
| Start when installed | Unchecked initially |
| Node | Game-Server-01 |
| Default allocation | Tailscale IP:7777 |
| Additional allocations | Tailscale IP:7778 and :27015 |
| Database / allocations / backups limits | 0 / 3 / 5 initially (increase in Stage 7) |
| CPU / pinning | 400% / blank |
| RAM / swap | 10240 MiB / 0 |
| Disk | 102400 MiB if available |
| Block IO weight | 500 |
| OOM killer | Enable/default safe behavior if field available |
| Nest / Egg | Survival Games / Ark: Survival Evolved |
| Skip install script | No |
| Docker image | Egg default |

![Illustrative server creation and startup settings](assets/ark-settings.png)

Startup values:

| Field | Value |
|---|---|
| Server Name | `HomeLab ARK - The Island` |
| Server Map | `TheIsland` |
| Server / Admin passwords | Two unique strong passwords, not committed |
| RCON Port / Query Port | `27020` / `27015` |
| Auto-update | `0` initially |
| BattlEye | `1` initially |
| App ID | `376030` |
| Extra arguments / Mods | Blank initially |
| Maximum players | `10` |
| Beta branch | Blank (default), or `preaquatica` only for compatible legacy clients/mods |

Use `openssl rand -hex 12` for a game password and `openssl rand -hex 24` for admin password if desired. Keep RCON enabled internally for the Egg; no external allocation is required for its localhost RCON. Ensure every player uses compatible game versions and branches.

The catalog Egg uses a local RCON stop wrapper. Confirm actual startup command and variable names because Eggs can change. Do not override the stop command or expose RCON publicly.

### 5.3 Install and first start

Click Create Server. Monitor `sudo journalctl -u wings -f`, `sudo docker ps`, `sudo du -sh /var/lib/pterodactyl/volumes/*`, `df -h` and `btop`. Installation may require substantial additional disk during updates. Do not interrupt SteamCMD.

Once installation completes, open server Console → Start. Initial RCON `connection refused` can occur while the world initializes. Wait for the readiness message `Waiting commands for 127.0.0.1:`. Persistent errors or repeated crashes require troubleshooting; do not repeatedly restart during first world generation.

### 5.4 Game settings

Stop server gracefully before editing `ShooterGame/Saved/Config/LinuxServer/`. Merge [GameUserSettings.ini](config/GameUserSettings.ini) into the existing `[ServerSettings]` section and [Game.ini](config/Game.ini) into its game mode section; preserve unrelated values and avoid duplicates. The optional generator creates customized snippets. Restart after saving.

| Setting | Suggested value |
|---|---|
| Mode / difficulty | PvE, offset 1, official difficulty 5 (typical standard wild level cap 150; special species may exceed it) |
| XP / harvesting / taming | 2× / 3× / 5× |
| Hatch / mature | 10× / 10× |
| Mating interval / cuddle interval | 0.2× / 0.1× (species-dependent imprinting) |
| Autosave | Every 15 min |
| Other | Third-person, crosshair, map position, PvE flyer carry enabled; structure decay disabled |

Maps for later: `TheIsland`, `Ragnarok`, `Fjordur`, `TheCenter`, `CrystalIsles`, `Valguero_P`, `ScorchedEarth_P`, `Aberration_P`, `Extinction`, `Genesis`, `Gen2`. Larger maps (notably Genesis 2) may exceed the allocated memory; do not assume all maps fit the 10 GiB limit.

### 5.5 Verify and connect

```bash
sudo docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
sudo ss -lunp | grep -E ':(7777|7778|27015)\b'
```

Docker NAT can implement published ports without a visible listener; check actual Docker mapping. `Test-NetConnection -Port` is TCP only, so test UDP using actual Steam queries and gameplay.

On gaming PC, connect Tailscale. In Steam → View → Game Servers → Favorites → add `TAILSCALE_IP:27015`. Launch ARK → Join ARK → Favorites and join. Alternatively, press Tab in ARK and try `open TAILSCALE_IP:7777`. Use the player password. Private servers may not appear in public lists; test actual connections.

In-game admin authentication: `enablecheats YOUR_ADMIN_PASSWORD`. Useful commands: `admincheat SaveWorld`, `admincheat ListPlayers`, `admincheat SetTimeOfDay 12:00:00`. Optional `admincheat DestroyWildDinos` after changing difficulty; removes wild creatures and may temporarily raise CPU load. Never give friends the admin password.

Check `sudo docker stats`, `free -h`, `btop`. If 10 GiB is insufficient, increase to 12 GiB only if node and VM capacity permit. Save with `saveworld` in Panel console, wait for completion, stop gracefully and create a full clean baseline backup (lock if desired). Verify recovery after a controlled VM reboot; do not assume Wings running proves ARK is running.

## Stage 6 — Multiplayer and access security

![Private multiplayer access design](assets/access-control.png)

Use Tailscale machine sharing rather than giving friends your personal account or inviting them into the whole tailnet. Access policy must be configured **before** sharing.

1. Back up the existing policy privately from [Access controls](https://login.tailscale.com/admin/acls).
2. Retrieve node address via `tailscale ip -4`. Review every existing `acls` and `grants` rule. Rules are additive; broad allow-all grants must be narrowed or removed where they apply to shared users. Preserve other legitimate access.
3. Use [config/tailscale-policy.example.json](config/tailscale-policy.example.json) as an **illustrative merge reference**, not a blind replacement. Replace example IP. It grants existing tailnet members broad access (appropriate only if they are all trusted) and shared users only the three ARK UDP ports on this machine. Prefer specific administrator identities if existing members are not all trusted. Use policy tests where possible.
4. Save, verify administrator access to SSH, Panel and Wings, and verify other existing tailnet devices still work.
5. Machines → Game Server → Share → share by email or private single-use link. One account per friend. If your node is tagged, verify machine-sharing eligibility before using this workflow.
6. Friends install [Tailscale](https://tailscale.com/download), sign in, accept invitation, use the shared machine address shown in their client, and join ARK as in Stage 5. Same Steam branch required. They do not need Pterodactyl access.
7. From a friend's PC, test actual game connection and verify `Test-NetConnection SERVER_IP -Port 22`, 443, 8080, 2022 and 27020 all fail. Test isolation of other homelab systems. Do not assume a failed TCP check proves UDP rules work; test the game and query separately.

Sharing restricts Tailscale reachability but not independent access via the LAN. Do not forward router ports or enable Funnel. Nginx allow ranges do not replace identity-based grants. Revoke sharing from Machines when someone leaves; rotate player password if needed.

## Stage 7 — Backups and maintenance

![Backup and recovery strategy](assets/backup-strategy.png)

### 7.1 World saves and backup retention

Stop ARK, ensure `AutoSavePeriodMinutes=15.0` under `[ServerSettings]`, restart. Test `saveworld` in console and confirm modification time of `ShooterGame/Saved/SavedArks/TheIsland.ark`. Player `.arkprofile` and tribe `.arktribe` files must also be preserved.

In Administration → Servers → ARK-ASE-01 → Build Configuration, set Backup Limit = `10` (or `11` for ten rotating backups **plus** one locked baseline). Scheduled backups can rotate the oldest unlocked archive; locked archives occupy slots. Do not lock every slot.

### 7.2 Save-only backups

Create `.pteroignore` in game root using [config/.pteroignore](config/.pteroignore). It excludes downloadable binaries and content and retains `ShooterGame/Saved/` including configuration and logs. Keep mod IDs and installation manifests separately if adding mods later.

Stop ARK and create test backup in Backups → Create Backup → `ARK-World-Backup-Test`, ignored files blank, unlocked. Download the archive and inspect it (7-Zip or `tar -tzf`). For local Wings storage:

```bash
sudo ls -lh /var/lib/pterodactyl/backups/
sudo tar -tzf /var/lib/pterodactyl/backups/BACKUP_UUID.tar.gz | head -n 50
```

Replace `BACKUP_UUID` with actual file. Confirm world, player/tribe files when present, and both INI files. **Do not trust the ignore patterns until archive contents are verified.** If unsupported by your Wings version, remove the ignore file and use full backups until resolved. Restart ARK.

### 7.3 Schedule every two hours

ARK server → Schedules → Create Schedule:

| Field | Value |
|---|---|
| Name | ARK - Automatic World Backup |
| Minute / Hour | `10` / `*/2` |
| Day / Month / Weekday | `*` / `*` / `*` |
| Enabled / Only When Online | Yes / Yes |

Add Task 1: Send Command, `saveworld`, offset 0, continue on failure No. Add Task 2: Create Backup, offset 60 seconds, ignored files blank, continue on failure No. Verify `Run Now`, backup completion and rotation; check displayed next-run time. The delay is not proof all writes completed; a stopped-world backup is stronger. Live backups can capture files being modified. Take periodic stopped backups and test recovery.

![Illustrative schedule settings](assets/backup-schedule.png)

```bash
systemctl is-active cron pteroq
sudo crontab -u www-data -l
cd /var/www/pterodactyl
sudo -u www-data php artisan queue:failed
sudo journalctl -u pteroq -n 100 --no-pager
```

Storage estimate: 0.5 GiB × 10 world archives = 5 GiB; 30 GiB × 3 VM archives = 90 GiB; 30 GiB × 4 external VM archives = 120 GiB. These are examples only. Measure actual sizes, allow temporary working space and remember VM backups may already include local game archives.

```bash
sudo du -sh /var/lib/pterodactyl/backups /var/lib/pterodactyl/volumes
sudo docker system df
df -h /
```

### 7.4 Proxmox VM backup

In Proxmox Datacenter → Backup → Add: select only game VM, daily 03:00, Snapshot, ZSTD, existing backup storage, enabled, notification system configured/tested. Retention: Keep Last 3, no other retention unless intended. Exclude game VM from any existing two-hour **full VM** backup jobs to avoid duplicate large archives. Verify host timezone and available storage.

Guest Agent filesystem freeze assists snapshot consistency but not application consistency. Before major updates, stop ARK and take a clean VM backup; periodically test restore. Stop mode causes downtime. The physical host should have enough room for archive creation and pruning.

### 7.5 External backup (manual initially)

Weekly copy latest completed full VM `.vma.zst` and game world `.tar.gz` to a NAS, PC or external drive. Proxmox directory storage often uses `/var/lib/vz/dump/`; verify actual path with storage configuration. Retain last four weekly copies and associated metadata/logs where useful. Keep at least one offline copy if possible. A backup on the same NUC is not protection against physical disk failure.

Suggested external folders: `Game-Server-01/Proxmox-VM/`, `ARK-Worlds/`, `Configuration/`. Download game backups from Panel → Backups → Download. Keep secrets encrypted and external storage access restricted. Automatic external transfer is not included because the destination and credentials are not specified.

### 7.6 Separate configuration backups

The provided [backup-game-config.sh](scripts/backup-game-config.sh) creates a private MariaDB dump and configuration archive, retains three successful copies and verifies the archive before pruning. It does not back up game world files or replace a full VM backup. It expects standard paths used in this guide; review it first. It includes custom scripts, `.env` (including APP_KEY), Wings tokens, certificate keys, Netplan, Nginx, systemd and crontabs. Encrypt archives before exporting. Keep copies outside VM, and never commit them.

```bash
sudo install -m 750 scripts/game-server-health.sh /usr/local/sbin/game-server-health.sh
sudo install -m 700 scripts/backup-game-config.sh /usr/local/sbin/backup-game-config.sh
sudo bash -n /usr/local/sbin/backup-game-config.sh
sudo /usr/local/sbin/backup-game-config.sh
sudo ls -lh /root/game-server-config-backups/
sudo crontab -e
```

Add `0 2 * * 0 /usr/local/sbin/backup-game-config.sh >> /var/log/game-config-backup.log 2>&1` once. Retention is three local configuration archives. If a required path is missing, script reports error instead of silently producing an incomplete backup.

**Deployment record:** configuration script creation was marked complete in the earlier checklist, but its test and weekly schedule were not marked complete. Verify both before treating this layer as reliable.

### 7.7 SSL renewal

Install [renew-tailscale-cert.sh](scripts/renew-tailscale-cert.sh) if not installed or replace the older script after reviewing it. It renews the certificate, validates hostname/key, and reloads Nginx/restarts Wings only when needed; it records successful applied certificate hash to retry a failed reload next run. It does not install Certbot. Run during low activity. Check certificate expiration and daily log.

```bash
sudo install -m 750 scripts/renew-tailscale-cert.sh /usr/local/sbin/renew-tailscale-cert.sh
sudo bash -n /usr/local/sbin/renew-tailscale-cert.sh
sudo /usr/local/sbin/renew-tailscale-cert.sh
sudo openssl x509 -in /etc/ssl/tailscale/fullchain.pem -noout -dates
sudo crontab -l
```

Root cron (add once, preserve existing lines):

```cron
0 4 * * * /usr/local/sbin/renew-tailscale-cert.sh >> /var/log/tailscale-cert-renewal.log 2>&1
0 2 * * 0 /usr/local/sbin/backup-game-config.sh >> /var/log/game-config-backup.log 2>&1
```

### 7.8 Optional scheduled restart

Only if memory/performance problems warrant. Monday at 05:30: cron `30 5 * * 1`, enabled when desired, online only. Tasks in order: `broadcast Server restart in 5 minutes` offset 0; `broadcast Server restart in 1 minute` offset 240; `saveworld` offset 60; power action Restart offset 30. Offsets are relative to preceding task completion. Verify actual warning/stop behavior. Prefer no routine restart if stable.

### 7.9 Power recovery and health monitoring

NUC BIOS: After Power Failure / Restore AC Power = Power On (menu varies). Proxmox: Start at boot Yes; startup order 3; delay 30s; shutdown timeout at least 180s, increase if game shutdown is slow. Verify all services enabled. Save and back up ARK, test controlled VM reboot with no players and verify game resumes. Do not unplug hardware as a test. Wings automatic recovery can depend on prior server/container state; if ARK does not recover, inspect logs and start it manually until a tested startup policy is in place.

Install [game-server-health.sh](scripts/game-server-health.sh):

```bash
sudo install -m 750 scripts/game-server-health.sh /usr/local/sbin/game-server-health.sh
sudo /usr/local/sbin/game-server-health.sh
# Add once to your regular user's .bashrc:
echo "alias gshealth='sudo /usr/local/sbin/game-server-health.sh'" >> ~/.bashrc
source ~/.bashrc
gshealth
```

| Metric | Warning | Critical / action |
|---|---|---|
| ARK memory (10 GiB limit) | Sustained > 7.5 GiB | > 9 GiB; check OOM and adjust limits |
| VM available RAM | < 2 GiB | < 1 GiB |
| Disk use | > 75% | > 85%; review backups and free space |
| CPU | Sustained high usage | Throttling with lag |
| Physical NUC temperature | Sustained > 85°C | Thermal throttling (check on host) |
| Packet loss | > 1% sustained | > 5% |
| TLS certificate expiration | < 30 days | < 7 days |

Thresholds are planning recommendations, not hardware-specific guarantees. `sudo docker stats`, `btop`, `tailscale status` and `systemctl --failed` provide live checks.

### 7.10 Controlled updates

ARK: notify players, `saveworld`, stop, make verified backup and export. Confirm compatible client branch. Keep Auto-update disabled for routine starts. Inspect the Egg's actual startup script: some catalog variants expose `AUTO_UPDATE` but do **not** invoke SteamCMD at startup. If it demonstrably supports startup updates, enable temporarily, start and verify actual update output; disable after. Otherwise use the Egg's reinstall/update mechanism **only after a verified external backup** and confirm it preserves world data, or follow a version-specific SteamCMD update procedure. Never blindly reinstall a live world. After update, test login, map and version; restore pre-update snapshot if needed. Do not change Steam branch unintentionally.

Ubuntu/Tailscale/Docker: weekly review `sudo apt update`, `apt list --upgradable`, then `sudo apt upgrade` during maintenance; reboot if `/var/run/reboot-required` exists. Tailscale alone: `sudo apt install --only-upgrade tailscale`.

Panel/Wings: backup world, database/config and VM first. Read stable 1.x release notes and upgrade procedures ([Panel](https://docs.pterodactyl.io/v1/panel/updating), [Wings](https://docs.pterodactyl.io/v1/wings/upgrading)). Check compatibility. Do not use an unqualified latest download if it could switch release series. Verify `wings version`, Panel login, node heartbeat, game start, backups and player access after update.

### 7.11 Maintenance timetable (Asia/Manila)

| Time | Task | Frequency |
|---|---|---|
| Every 15 minutes | ARK autosave | Online |
| 00:10, 02:10, … | Save + world backup | Every 2 hours, online |
| Sunday 02:00 | Configuration archive | Weekly, pending validation |
| 03:00 | Full VM backup | Daily |
| 04:00 | Certificate renewal check | Daily |
| Monday 05:30 | Game restart | Optional |
| Manual | External export and update review | Weekly |

Verify next-run times (Panel and Proxmox timezone settings may differ). Avoid overlapping heavy tasks; shift schedules if backups are still running.

## Disaster recovery

**World corruption:** stop ARK; preserve/rename the current `ShooterGame/Saved/` directory, restore latest verified world archive, start and verify characters, tribes, structures and dinosaurs. For save-only backups, **do not select Delete all files before restoring**: it would remove game binaries that are absent from the backup. Preserve current data outside the restore path so exact rollback does not mix old/new files.

**Panel/database damage:** prefer known-good VM archive or reconstruct matching Panel version and restore `panel.sql`, original `.env`/APP_KEY, Wings configuration and TLS. Do not generate a new APP_KEY for an existing encrypted database. Restore configuration and crontabs selectively, verify permissions and services. Keep game world backup separate.

**VM failure:** stop/preserve failed VM and restore latest full Proxmox archive. Boot and verify networking, Tailscale, Panel, Wings and game. Restore newer game save if needed. Avoid running cloned original/restored VM with identical static IP or Tailscale identity; use isolated testing or re-enroll as appropriate.

**Physical NUC/SSD failure:** install Proxmox on replacement hardware, configure storage, import external archive, restore VM, verify access and recover latest world. A tested restore is the standard for backup reliability. Do not overwrite the only working copy while testing.

## Troubleshooting and command reference

| Problem | Diagnosis / fix |
|---|---|
| Guest Agent inactive / dependency timeout | **Observed** disabled Proxmox option. Enable VirtIO agent, cold-start VM, check `/dev/virtio-ports/org.qemu.guest_agent.0`. |
| `wings --version` unknown flag | **Observed**; use `wings version`. |
| Nginx 502 | Check `php8.3-fpm` and socket `/run/php/php8.3-fpm.sock`. |
| Nginx 403 | Check source restriction, Tailscale and permissions. |
| Panel 500 | Check Laravel log, DB credentials, APP_KEY, permissions. |
| TLS warning | Use correct full MagicDNS hostname, check validity and cert paths. |
| Node red | Check `systemctl status wings`, API 8080 TLS, Panel URL/token, DNS, firewall. |
| Wings certificate file missing | Inspect symlinks to `/etc/ssl/tailscale`. |
| Docker cannot bind address | Check `tailscale0` and allocation address; ensure Tailscale started first. |
| RCON refused on first launch | May be world initialization; check game log and wait for ready message. |
| Exit 137 | Check Docker OOMKilled and kernel logs; not always OOM. |
| Server missing from Steam | Check query port, allocations, policies, client version. Try direct join. |
| Scheduled backup absent | Check cron, `pteroq`, failed jobs, backup limit and free space. |
| Restore missing files | Inspect archive; check `.pteroignore`; restore only files actually included. |

```bash
# Guest service health
systemctl is-active nginx php8.3-fpm mariadb redis-server pteroq cron tailscaled docker containerd wings
systemctl --failed
wings version
sudo journalctl -u wings -n 100 --no-pager
sudo journalctl -u pteroq -n 100 --no-pager
sudo journalctl -u docker -n 50 --no-pager
sudo tail -n 50 /var/log/nginx/pterodactyl-error.log
sudo ls -lh /var/www/pterodactyl/storage/logs/
# Use actual container name, not the literal placeholder:
sudo docker ps -a
sudo docker inspect --format='OOMKilled={{.State.OOMKilled}} ExitCode={{.State.ExitCode}}' CONTAINER_NAME
sudo journalctl -k | grep -iE 'oom|out of memory|killed process'
```

Game logs: `ShooterGame/Saved/Logs/ShooterGame.log` in Panel Files. To debug Wings, stop systemd Wings, run `sudo wings --debug`, Ctrl+C, then restart `sudo systemctl start wings`. Do not do this during gameplay without warning. Redact tokens, private IPs, hostnames, UUIDs, passwords and APP_KEY before sharing logs.

| Path | Purpose |
|---|---|
| `/var/www/pterodactyl/.env` | Panel environment and APP_KEY (secret) |
| `/etc/nginx/sites-available/pterodactyl.conf` | HTTPS web configuration |
| `/etc/pterodactyl/config.yml` | Wings node config (secret) |
| `/usr/local/bin/wings` | Wings executable |
| `/etc/systemd/system/{pteroq,wings}.service` | Background services |
| `/var/lib/pterodactyl/volumes/` | Game server files |
| `/var/lib/pterodactyl/backups/` | Local game backups |
| `/etc/ssl/tailscale/` | Certificate and private key |
| `/root/game-server-config-backups/` | Sensitive config archive location |
| `/usr/local/sbin/` | Maintenance scripts |

## Interactive configuration generator

GitHub Markdown does not execute JavaScript. Instead, [docs/index.html](docs/index.html) is a standalone static browser tool containing the customizable Netplan YAML, Panel URL/Nginx config, RAM/disk/CPU allocation, ARK INI snippets, Tailscale policy, connection commands, cron schedule and backup capacity calculator. It runs locally without a backend or external dependencies and does not upload entered values. It is an optional convenience; the static configuration files are also supplied. It does not apply any changes automatically.

**Use offline:** extract repository and open `docs/index.html` in a browser. **GitHub Pages:** push the extracted files to a repository; Settings → Pages → Deploy from a branch → main / `/docs` → Save (if Pages is available for your repo/plan). Use the published site URL. Do not put real secrets in the repository or URL. The HTML only generates example text, not administrative operations. For private infrastructure, prefer offline use.

## Deployment record and references

- Stage 1: user reported Guest Agent running and VM setup complete.
- Stage 2: Tailscale installation and tailnet approval confirmed; user proceeded to Stage 3.
- Stages 3–4: user proceeded through Panel and Wings setup; `wings version` correction confirmed.
- Stage 5: user explicitly reported completion.
- Stage 6: procedure supplied; earlier checklist marked player isolation complete, but no live policy/connection logs were independently inspected.
- Stage 7: earlier checklist marked most steps complete; configuration backup test and weekly schedule were not checked. Verify actual job results, archive contents, restore tests and external storage before relying on them.

The previous guides used interactive UI widgets and sample search images. They are not portable GitHub components. The bundled PNG illustrations recreate the relevant configurations without pretending to be real screenshots; the Guest Agent crop is the provided actual screenshot, with identifying rows excluded. The baseline release tags, resource allocations, rates and maintenance schedules are the documented plan, not a live audit. No actual passwords, IPs, machine UUIDs or certificate keys are included. The maintenance scripts are syntax-checked but not run against the live VM. Validate all templates on your own server.

### References

- [Ubuntu Server installation](https://ubuntu.com/server/docs/tutorial/basic-installation/)
- [Proxmox VE documentation](https://pve.proxmox.com/pve-docs/)
- [Pterodactyl 1.x Panel installation](https://docs.pterodactyl.io/v1/panel/getting-started)
- [Panel releases](https://github.com/pterodactyl/panel/releases)
- [Pterodactyl 1.x Wings installation](https://docs.pterodactyl.io/v1/wings/installing)
- [Wings releases](https://github.com/pterodactyl/wings/releases)
- [Docker Engine on Ubuntu](https://docs.docker.com/engine/install/ubuntu/)
- [Tailscale HTTPS certificates](https://tailscale.com/docs/how-to/set-up-https-certificates)
- [Tailscale sharing](https://tailscale.com/docs/features/sharing)
- [Tailscale grants](https://tailscale.com/docs/reference/syntax/grants)
- [ARK Egg](https://eggs.pterodactyl.io/egg/games-ark-survival-evolved/)
- [ARK dedicated server setup](https://ark.wiki.gg/wiki/Server_Setup)
- [ARK Survival Evolved server configuration](https://ark.wiki.gg/wiki/Server_configuration_%28Survival_Evolved%29)
- [GitHub Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/about-github-pages)

