# FortiGate 200E — Boot Failure Recovery via TFTP

> **Status:** Successfully recovered to the FortiOS web GUI using the bootloader's TFTP recovery workflow.  
> **Device:** Fortinet FortiGate 200E (`FG-200E`)  
> **Recovery date:** 22 November 2026 (Philippines)  
> **Firmware:** FortiOS **7.4.6**, build **2726** (Mature)  
> **Purpose:** Lab / training; factory-default configuration desired.

## Overview

This is a documented recovery of a FortiGate 200E that powered on but would not load FortiOS. Its **STATUS** LED blinked green, **POWER** was solid green, **ALARM** and **HA** were off, and neither ping nor the web GUI responded. Serial-console output showed:

```text
FortiGate-200E
Boot up, boot device capacity: 1527278.
Open boot device failed.
```

Booting the backup firmware also failed. A boot-device format attempt did not resolve the issue. Recovery succeeded by transferring a matching FortiOS image from a Windows PC running **Tftpd64** to the FortiGate bootloader through its **MGMT** Ethernet port and choosing **`D`** (save as default firmware). The initial startup created/formatted the shared data partition, displayed the CLI login prompt, and eventually the web GUI.

**Root cause:** Not conclusively established. The symptoms were consistent with unreadable/corrupted boot firmware or a boot-device problem; successful firmware programming and startup show that the device remained writable at the time of recovery. The device had been unused for an extended period, but long storage without power is **not proof** of the cause.

> [!WARNING]
> **Destructive recovery:** Bootloader TFTP firmware recovery can reset the configuration to factory defaults. Do not run this on a production firewall without an approved outage, a backup, and an appropriate recovery plan. This write-up describes one successful **lab-device** recovery.

## Contents

- [Recovery evidence](#recovery-evidence)
- [Requirements](#requirements)
- [Network topology](#network-topology)
- [Windows: configure Tftpd64](#windows-configure-tftpd64)
- [macOS alternative: dnsmasq TFTP server](#macos-alternative-dnsmasq-tftp-server)
- [FortiGate bootloader: download and install](#fortigate-bootloader-download-and-install)
- [Verify after recovery](#verify-after-recovery)
- [Troubleshooting](#troubleshooting)
- [Security and publication notes](#security-and-publication-notes)
- [References](#references)

## Recovery evidence

| Checkpoint | Observed result |
|---|---|
| Bootloader's download port | `MGMT` |
| Temporary FortiGate IP | `192.168.10.1/24` |
| TFTP server IP | `192.168.10.10/24` |
| DHCP | Disabled |
| VLAN | None |
| Bootloader-to-server ping | **5/5 replies** |
| TFTP download | **88,898,793 bytes** downloaded |
| Firmware validation | Bootloader proceeded past integrity verification |
| Installation mode | `D`: save as default firmware |
| Boot stage | `Initializing firewall...` → `System is starting...` |
| Storage initialization | `Formatting shared data partition ... done!` |
| Access recovered | Console login and HTTPS web GUI |
| GUI firmware | `v7.4.6 build2726 (Mature)` |
| Management interface | `192.168.1.99/24`; `ping https ssh` enabled |

### Screenshots

**CLI system status and management interface**

![Console system verification](screenshots/01-fortios-console-verification.png)

**TFTP download, firmware programming, and startup**

![TFTP transfer and successful boot](screenshots/02-tftp-transfer-and-boot.png)

**Bootloader TFTP parameters**

![Bootloader TFTP configuration](screenshots/03-bootloader-tftp-settings.png)

**Bootloader successfully pinging TFTP server**

![Ping diagnostics](screenshots/04-bootloader-ping-test.png)

**Tftpd64 server interface**

![Windows Tftpd64 interface](screenshots/05-tftpd64-interface.png)

**Recovered FortiOS dashboard**

![Recovered FortiOS dashboard](screenshots/06-fortios-dashboard.png)

> Note: The Tftpd64 screenshot shows its default installation directory (`C:\Program Files\Tftpd64`). That is the **observed screenshot**, not a requirement. For a repeatable setup, the instructions below use a dedicated `C:\TFTP` folder. The exact directory actually used for this successful transfer is not established by the screenshots.

## Requirements

- FortiGate 200E and power cable.
- Compatible **serial console cable** and terminal program (MobaXterm, PuTTY, `screen`, or equivalent).
- Ethernet cable connecting the host computer to the **bootloader-selected firmware download port**. In this case it was **MGMT**, not WAN1.
- Windows laptop with Tftpd64 **or** Mac with a working TFTP server.
- Correct, authorized firmware image for **FGT_200E**. In this incident:

```text
FGT_200E-v7.4.6.M-build2726-FORTINET.out
```

The source file was found in an internal archive. **Do not upload the proprietary FortiOS firmware binary to GitHub.** Obtain images through authorized channels and verify model/version and image authenticity where possible. The bootloader should reject incompatible/invalid firmware images, but verification at transfer time is not a substitute for source trust.

## Network topology

```text
                  Console / serial (9600, 8N1)
            +-----------------------------------+
            |                                   |
    +-------+--------+                +---------+---------+
    | Windows PC or  | Ethernet/TFTP  | FortiGate 200E    |
    | Mac            +----------------+ MGMT port         |
    | 192.168.10.10  |  UDP 69 +      | 192.168.10.1      |
    | /24            |  transfer ports| /24 (bootloader)   |
    +----------------+                +-------------------+
```

**Temporary recovery-only addressing:**

| Setting | Host PC/Mac | FortiGate bootloader |
|---|---|---|
| IPv4 | `192.168.10.10` | `192.168.10.1` |
| Subnet mask | `255.255.255.0` | `255.255.255.0` |
| Gateway | Not required | `0.0.0.0` if permitted; this incident used `192.168.10.10` |
| VLAN | Untagged | None |
| Physical interface | Host Ethernet | `MGMT` (confirmed by bootloader) |

> The bootloader IP is **not** the recovered FortiOS management IP. After recovery, the actual `mgmt` interface in this case was `192.168.1.99/24`.

## Windows: configure Tftpd64

### 1. Download and install

1. Download **Tftpd64 (64-bit)** from its official project page: <https://pjo2.github.io/tftpd64/>. Releases are also listed at <https://github.com/PJO2/tftpd64/releases>.
2. Run the installer. Accept the license and proceed through the setup wizard. A portable build is also available.
3. Open Tftpd64. If required by the environment, run as administrator and approve Windows Firewall access only for the isolated Ethernet network.
4. Open **Settings → Global** and enable **TFTP Server**. Disable unrelated services such as DHCP, DNS, and Syslog unless needed. **Do not enable DHCP for this recovery**.
5. In the TFTP settings, select a base directory and restrict access to that directory (for example, **Read-only** or **Standard** instead of unrestricted access). Restart Tftpd64 if requested.

### 2. Put the firmware in a dedicated folder

Create `C:\TFTP`, then copy the **unextracted** `.out` firmware file into it. A short name is convenient:

```text
C:\TFTP\image.out
```

Renaming is optional; in the **actual successful transfer**, the bootloader requested the longer file name:

```text
FGT_200E-v7.4.6.M-build2726-FORTINET.out
```

The firmware name entered in the bootloader **must match the name present in the TFTP root** exactly. Do not decompress the `.out` file.

### 3. Assign a static host IP

1. Press **Win + R**, enter `ncpa.cpl`, and open the active **Ethernet** adapter's properties.
2. Open **Internet Protocol Version 4 (TCP/IPv4)**.
3. Select manual addressing: IP `192.168.10.10`, mask `255.255.255.0`. Leave gateway/DNS empty for the isolated link.
4. In Tftpd64 set **Current Directory / Base Directory** to `C:\TFTP` and **Server interfaces** to **`192.168.10.10`** (the correct Ethernet adapter).
5. Verify that the TFTP service is enabled. The transfer list may be blank until the FortiGate requests a file.

Windows Firewall must permit TFTP for the isolated network. TFTP begins on UDP/69 and uses additional dynamically negotiated UDP endpoints during transfer. Prefer an application-specific firewall rule and avoid permanently disabling the system firewall.

## macOS alternative: dnsmasq TFTP server

This **alternative was not used in the documented successful recovery**; it is provided for Mac operators. macOS does not run Tftpd64 natively. `dnsmasq` can serve TFTP without enabling DNS or DHCP.

### 1. Install dnsmasq

If Homebrew is installed:

```bash
brew install dnsmasq
```

Homebrew package page: <https://formulae.brew.sh/formula/dnsmasq>. For Homebrew setup, see <https://brew.sh/>.

### 2. Prepare the firmware folder

```bash
mkdir -p "$HOME/fortigate-tftp"
cp /path/to/FGT_200E-v7.4.6.M-build2726-FORTINET.out \
  "$HOME/fortigate-tftp/image.out"
ls -lh "$HOME/fortigate-tftp/image.out"
```

Substitute the actual path to the firmware. Keep the original file intact.

### 3. Configure the Mac's Ethernet IP

Use **System Settings → Network → [your Ethernet adapter] → Details → TCP/IP → Configure IPv4: Manually**:

- IP: `192.168.10.10`
- Mask: `255.255.255.0`
- Router: blank

Connect that adapter directly to the FortiGate's selected firmware-download port (`MGMT` in this case). Avoid conflicting IPs or active VPNs. If you need an Ethernet adapter, a USB-C to Ethernet dongle is fine.

### 4. Start a temporary TFTP-only server

Run the following in Terminal, **after** configuring `192.168.10.10` on Ethernet:

```bash
sudo "$(brew --prefix)/sbin/dnsmasq" \
  --no-daemon \
  --port=0 \
  --listen-address=192.168.10.10 \
  --bind-interfaces \
  --enable-tftp \
  --tftp-root="$HOME/fortigate-tftp" \
  --log-facility=-
```

- `--port=0` disables DNS listening.
- `--enable-tftp` enables only the needed TFTP file service; no DHCP ranges are configured.
- `--no-daemon` and `--log-facility=-` keep log output visible in Terminal.
- macOS may prompt for firewall permission. Allow the server only on the **isolated lab link**.
- Keep this Terminal window open while the FortiGate downloads the image.
- In the bootloader's firmware filename prompt, enter **`image.out`** for this Mac example.

If the executable is not found, verify with `brew --prefix` and `find "$(brew --prefix)" -name dnsmasq`. A permissions or binding error may indicate that another service occupies UDP/69, the IP isn't assigned, or macOS protections are interfering.

**After transfer:** press **Ctrl+C** in Terminal to stop the server. Keep TFTP disabled when not needed. TFTP provides **no authentication or encryption**.

> Alternative: Some macOS releases also include Apple's built-in `tftpd`, but it is disabled by default and service-management behavior varies across versions. The Homebrew method above is less dependent on that built-in service.

### 5. Open the serial console on a Mac

Use a serial-terminal app, or the built-in `screen` command:

```bash
ls /dev/cu.*
screen /dev/cu.usbserial-XXXX 9600
```

Replace the device name with the actual USB serial device shown on your Mac. Use **9600 baud, 8 data bits, no parity, 1 stop bit, no flow control**. To exit `screen`, press **Ctrl+A**, then **K**, and confirm termination. Bootloader steps below are the same on Windows and macOS.

## FortiGate bootloader: download and install

### 1. Interrupt boot

1. Connect the serial console (Windows recovery used **MobaXterm on COM6**, 9600/8N1).
2. Power on or power-cycle the lab firewall as appropriate.
3. At `Press any key to display configuration menu...`, press a key.
4. The main menu includes options similar to:

```text
[C]: Configure TFTP parameters.
[R]: Review TFTP parameters.
[T]: Initiate TFTP firmware transfer.
[F]: Format boot device.
[B]: Boot with backup firmware and set as default.
[I]: System configuration and information.
[Q]: Quit menu and continue to boot.
[H]: Display this list of options.
```

**Do not choose `F` as a prerequisite to TFTP.** It is destructive and was not needed for the successful transfer documented here.

### 2. Configure parameters with `C`

Bootloader option letters can vary by hardware/bootloader. This was the menu observed:

```text
[P]: Set image download port.
[D]: Set DHCP mode.
[I]: Set local IP address.
[S]: Set local subnet mask.
[G]: Set local gateway.
[V]: Set local VLAN ID.
[T]: Set remote TFTP server IP address.
[F]: Set firmware image file name.
[R]: Review TFTP parameters.
[N]: Diagnose networking (ping).
[Q]: Quit this menu.
```

The successful recovery used:

| Option | Recorded value |
|---|---|
| Download port | `MGMT` |
| DHCP | `disabled` |
| Local VLAN | `none` |
| Local IP | `192.168.10.1` |
| Subnet mask | `255.255.255.0` |
| Local gateway | `192.168.10.10` (recorded; unnecessary for same-subnet TFTP) |
| Remote TFTP server | `192.168.10.10` |
| Image filename | `FGT_200E-v7.4.6.M-build2726-FORTINET.out` |

For the `image.out` example, enter `image.out` instead. Press `R` to review settings and verify that the **physical port is MGMT** before testing.

### 3. Diagnose connectivity with `N`

Choose the ping diagnostic and ping the remote TFTP server (`192.168.10.10`). The captured result was:

```text
Reply from 192.168.10.10: time=50ms ttl=128
...
Successfully receive 5 of out 5 packets from 192.168.10.10.
```

The ping test reported 5/5 successful responses (the `time=50ms` text is the bootloader's displayed result, **not** evidence of a typical 50 ms LAN latency).

If ping fails, verify physical MGMT link, host subnet, active adapter, and firewall/ICMP rules before attempting transfer.

### 4. Initiate TFTP transfer with `T`

Quit the configuration menu, then select `T` from the main menu. The observed console included:

```text
Please connect TFTP server to Ethernet port "MGMT".
Total 88898793 bytes data downloaded.
Verifying the integrity of the firmware image.
Total 262144kB unzipped.
Save as Default firmware/Backup firmware/Run image without saving:[D/B/R]?d
Programming the boot device now.
Reading boot image 3064662 bytes.
Initializing firewall...
System is starting...
Resizing shared data partition...done
Formatting shared data partition ... done!
Starting system maintenance...
Scanning /dev/sda1... (100%)
Scanning /dev/sda3... (100%)
```

Select **`D`** to save the firmware as default. If a write/erase/verification failure occurs, record the complete console log instead of retrying blindly: the storage hardware may be defective.

### 5. Wait for the login prompt

The device reached:

```text
FortiGate-200E login:
```

Sign in as `admin` and follow the initial password setup prompt. A bootloader recovery restores factory-default configuration, so previously configured admin settings may no longer exist.

## Verify after recovery

Run these **read-only** commands at the FortiOS CLI:

```shell
get system status
get system performance status
show system interface mgmt
```

In this recovery, output confirmed:

```text
Branch point: 2726
Release Version Information: GA
FortiOS x86-64: Yes
Current HA mode: standalone
Last reboot reason: power cycle
```

The `mgmt` interface showed:

```text
config system interface
    edit "mgmt"
        set vdom "root"
        set ip 192.168.1.99 255.255.255.0
        set allowaccess ping https ssh
        set type physical
        set dedicated-to management
        set role lan
    next
end
```

To open the GUI:

1. Move the host Ethernet address to **`192.168.1.10/24`**.
2. Keep the cable connected to **MGMT**.
3. Browse to **`https://192.168.1.99`**.
4. Log in with the administrator credentials configured during recovery.

The supplied GUI screenshot verifies **FortiOS `v7.4.6 build2726 (Mature)`**, device mode **NAT**, and a responsive dashboard. The console performance snapshot shows approximately 4 GB of RAM with ~19.7% used; no license updates were available in the isolated lab environment.

**Recommended additional test (not evidenced in supplied screenshots):** During a maintenance window, perform a normal reboot using `execute reboot` and ensure the firewall returns to the GUI **without TFTP**. This confirms persistent boot across a second boot cycle. Do not record this as completed until actually tested.

## Troubleshooting

| Symptom | Likely cause / safe next check |
|---|---|
| `Open boot device failed` | The bootloader cannot access a bootable image. Backup boot and recovery may be needed; storage failure is also possible. |
| Backup firmware fails | Both firmware images/partitions may be unusable; attempt a correct bootloader TFTP reinstall if storage remains writable. |
| Bootloader ping fails | Wrong Ethernet port, wrong subnet, cable issue, or host ICMP/firewall rules. |
| TFTP timeout | Confirm server is running, correct IP/port, UDP/69 and negotiated UDP ports permitted, correct host adapter. |
| File not found | TFTP root or filename mismatch. Filename must exactly match the bootloader's value. |
| Firmware validation fails | Wrong hardware model, damaged file, unsupported image or untrusted source; do not flash unverified files. |
| Firmware downloads but cannot be programmed | Flash/storage write problem is possible. Capture the console error and investigate hardware. |
| Console login works but GUI fails | Confirm FortiOS `mgmt` IP, `allowaccess https`, host subnet, cable, and HTTPS URL. |
| Expired/missing FortiGuard services | Firmware may run for offline training while subscriptions, cloud connectivity, and security-definition updates remain unavailable. |

## Security and publication notes

- This repository intentionally **does not include** the proprietary FortiOS firmware image.
- The included screenshots were copied from the incident and selected hardware identifiers were masked for public sharing. Check them again before publishing to your organization or GitHub.
- Avoid publishing admin passwords, configuration backups, VPN secrets, public IPs, FortiCare credentials, serial numbers, or unique MAC addresses.
- Use TFTP only on an isolated network; stop the TFTP service after recovery.
- An unlicensed or outdated FortiGate is suitable for isolated learning, but should not be relied on as a production internet-facing security appliance without lifecycle, patch, and subscription review.

## References

- [Fortinet — Installing firmware from system reboot (FortiOS 7.4.4)](https://docs.fortinet.com/document/fortigate/7.4.4/administration-guide/556915/installing-firmware-from-system-reboot)
- [Fortinet — Configuration backups and reset](https://docs.fortinet.com/document/fortigate/7.4.3/administration-guide/702257/configuration-backups-and-reset)
- [Tftpd64 — Official project and downloads](https://pjo2.github.io/tftpd64/)
- [Tftpd64 — Configuration wiki](https://github.com/PJO2/tftpd64/wiki/Tftpd64-setup)
- [Homebrew — dnsmasq package](https://formulae.brew.sh/formula/dnsmasq)

---

**Result:** Bootloader TFTP transfer → firmware written → FortiOS CLI recovered → HTTPS GUI accessible. The precise original boot-failure cause and long-term flash-storage health remain unconfirmed.
