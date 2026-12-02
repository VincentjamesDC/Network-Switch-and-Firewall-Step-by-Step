# Cloudflare Zero Trust SASE — Deployment and Operations README

**Environment:** Cloudflare Zero Trust (free-tier implementation), Cloudflare One Client (WARP), `cloudflared` on an Ubuntu VM, and FortiGate inter-VLAN firewalling  
**Project period:** November 23–December 2, 2026  
**Status:** Remote access to tested resources on VLAN 10 and VLAN 20 confirmed working on December 2, 2026  
**Sensitivity:** Sanitized. All actual organization identifiers, hosts, IP addresses, ports other than standard service examples, credentials, token values, and user emails are intentionally omitted.

> **Evidence convention:** **Confirmed** means supported by the project discussion; **Reproduction guidance** indicates a reusable implementation procedure that may not be the exact command originally executed; **Verify in dashboard** means an exact saved setting was not available in the conversation.

## 1. Objective and scope

Provide authorized remote employees on Windows and macOS with secure access to office resources without opening inbound VPN ports on the office firewall. A Linux VM inside the office runs Cloudflare Tunnel; managed clients connect via Cloudflare One Client (WARP). Cloudflare Gateway policies control which users and traffic are allowed. The FortiGate continues to enforce internal VLAN boundaries.

A **separate discussed goal** was to make traffic to an external site appear to originate from the office public IP (office Internet exit/full tunnel). This was **not** established by the verified VLAN-access tests. Do not label the office egress requirement as completed without a separate public-IP test and corresponding egress design. Routing client traffic through Cloudflare by itself does not guarantee office-public-IP egress.

## 2. Topology

```text
Remote Windows/macOS client
  └─ Cloudflare One Client (WARP; WireGuard chosen in testing)
       └─ Cloudflare Zero Trust / Gateway
            └─ Private-network route linked to Cloudflare Tunnel
                 └─ Ubuntu VM running cloudflared on office VLAN 10
                      └─ Office LAN / FortiGate 400F routing and policies
                           ├─ VLAN 10: initial tested internal resources
                           └─ VLAN 20: additional tested internal resources
```

- The `cloudflared` VM resides on **VLAN 10**.
- FortiGate is the inter-VLAN security boundary in this deployment.
- The tunnel is initiated **outbound** from the connector; an inbound Internet port-forward for the connector is not normally required.
- Remote users must be enrolled in the correct Cloudflare organization and their traffic must match both the client routing configuration and an authorized Gateway policy.

## 3. Inventory / safe placeholders

| Item | Placeholder / note |
|---|---|
| Zero Trust team | `<TEAM_NAME>` |
| Tunnel | `<TUNNEL_NAME>` |
| Connector VM | `<CONNECTOR_VM>` (Ubuntu, VLAN 10) |
| Connector IPv4 | `<CONNECTOR_VM_IP>` |
| VLAN 10 CIDR | `<VLAN10_CIDR>` |
| VLAN 20 CIDR | `<VLAN20_CIDR>` |
| Verified Windows target | `<VERIFIED_VLAN20_WORKSTATION_IP>` |
| Authorized user email | `<AUTHORIZED_USER_EMAIL>` |
| FortiGate interfaces | `<VLAN10_INTERFACE>`, `<VLAN20_INTERFACE>` |

Keep the real mapping in an access-restricted internal inventory, not in a widely shared README. Validate subnet boundaries using the actual subnet mask; never assume the VLAN number equals an IP octet.

## 4. Deployment history — what was done

1. **Cloudflare account and organization:** Regained account access and created the Zero Trust team/organization.
2. **Remote enrollment:** Installed/enrolled the Mac first and a Windows PC afterward. Initial “sign-in restricted to members” problems were addressed by allowing the appropriate email-based one-time PIN (OTP) login path. Some OTP messages were delayed or delivered to spam; additional employee email access and policies were discussed/configured.
3. **WARP transport:** WireGuard worked. MASQUE was initially blocked on the corporate network; a FortiGate Application Control entry for Cloudflare-related proxy traffic was set to **Monitor** during troubleshooting, after which MASQUE connectivity reportedly improved. The operational client protocol should be verified in the current device profile rather than assumed.
4. **Tunnel connector:** A `cloudflared` tunnel was created and connected on an Ubuntu Linux VM in VLAN 10. Its service was configured for boot-time startup so a power loss/reboot would not require manual intervention.
5. **Office private-network routing:** VLAN 10 access was working initially. Access to VLAN 20 was added/tested through tunnel routes, WARP routing settings, Cloudflare policies, and FortiGate inter-VLAN controls. Exact current CIDRs and policy order require dashboard verification.
6. **Gateway identity and network policies:** Separate access-policy concepts were used for VLAN 10 and VLAN 20. A broad earlier policy appeared to record traffic instead of the more specific expected policy; policy evaluation and matching were investigated. A logged policy name is not proof of the actual network route used.
7. **FortiGate rule:** A policy was created allowing the connector VM in VLAN 10 to reach permitted VLAN 20 resources. For ordinary intra-office VLAN routing, NAT was discussed as generally **disabled**; source/destination address objects and service restrictions must match the deployment.
8. **Verification:** The initial VLAN 20 remote tests used an incorrectly supplied workstation IP, producing misleading failures. On **December 2, 2026**, after confirming the real destination with the colleague, remote connectivity to the VLAN 20 workstation worked. VLAN 10 remained accessible.

## 5. Reproduction guide: Cloudflare organization and enrollment

1. Sign in to the Cloudflare Zero Trust dashboard and configure the organization/team name.
2. Configure an identity/login method appropriate for the organization. The project used email **one-time PIN (OTP)** for client enrollment. Limit eligible identities and domains rather than granting access to everyone with an email address.
3. Download **Cloudflare One Client (formerly WARP)** on each remote Mac/Windows device; enroll it into `<TEAM_NAME>` using the permitted identity.
4. Check the enrolled identity, assigned device profile, WARP connection status, and whether the required traffic mode permits private network access.
5. Invite or authorize other employees in the intended identity and policy scope. OTP delivery may be affected by mail spam filtering; verify the requested address and mailbox before changing firewall configuration.

**Verification:** Each client displays connected status and the correct organization/user, and appears in the device inventory. A connected client alone does not prove access to a specific private VLAN.

## 6. Reproduction guide: Ubuntu cloudflared connector

These commands document typical administration and a reproducible procedure, **not a claim that every command was originally executed verbatim**.

### 6.1 Basic Linux prerequisites

```bash
ip -br addr
ip route
resolvectl status
sudo apt update
```

Confirm the VM has a correct static IP, gateway, working DNS, and outbound connectivity. The actual Ubuntu deployment was on a VM; earlier ESXi installation and DNS issues were tracked separately from the Cloudflare-specific misrouting investigation.

### 6.2 Create and attach tunnel

In the current Zero Trust dashboard, create a **Cloudflare Tunnel** of type `cloudflared`, then follow its Linux install instructions. **Never paste a tunnel token into a ticket, README, or screenshot.** Cloudflare's token-based remote-management instructions may provide a command similar to:

```bash
# Example only: insert the protected token from the dashboard locally
sudo cloudflared service install <TUNNEL_TOKEN>
```

If the service is already installed, do not blindly reinstall it: verify which tunnel and unit it uses first. Installation via package repository / `.deb` differs by host architecture and chosen deployment method; consult Cloudflare's current instructions.

### 6.3 Service startup and checks

```bash
cloudflared --version
sudo systemctl enable --now cloudflared
systemctl is-enabled cloudflared
sudo systemctl status cloudflared --no-pager
sudo journalctl -u cloudflared -n 50 --no-pager
```

Expected: service **enabled**, service **active/running**, dashboard tunnel **healthy/connected**. `cloudflared` normally makes outbound connections (Cloudflare documents tunnel traffic commonly on port 7844 over UDP or TCP, depending on transport); verify permitted egress and security logging rather than broadly disabling protections.

For a reboot test, use an approved maintenance window. Confirm that `cloudflared` automatically returns online and that the route remains healthy.

## 7. Private network routes vs client split tunnels vs Gateway policies

**All three are separate configuration dimensions.**

| Layer | Purpose | Check |
|---|---|---|
| **Tunnel private-network routes** | Tell Cloudflare which tunnel connects to a destination IP/CIDR | VLAN 10 and VLAN 20 destination CIDRs point to the intended healthy tunnel |
| **WARP Split Tunnels / device profile** | Decide whether a remote client's packets enter WARP | Both destination CIDRs are routed into WARP, considering Include vs Exclude mode and other overlap |
| **Gateway network policies** | Decide which authorized identities / devices may send permitted traffic | Correct user/device, destination CIDR, protocol and service; deny by default for unrelated resources |
| **FortiGate internal policy** | Allow connector-side traffic to cross from VLAN 10 to intended VLAN 20 resources | Correct incoming/outgoing interfaces, connector source, destination host/subnet, service, logging |
| **Destination host firewall** | Permit application traffic at the destination | Windows Firewall SMB rule or other requested application listener |

### Private-network configuration

1. Open the Cloudflare Tunnel configuration and add/verify the **IP/CIDR routes** for the required internal networks. Ensure they point to the correct virtual network and connected tunnel.
2. Check the assigned WARP **device profile** and its **Split Tunnels** mode. In **Include** mode, explicitly include intended internal ranges; in **Exclude** mode, ensure these ranges are not bypassed or masked by larger exclusions.
3. Inspect the source and destination criteria on Gateway **network policies**. A client does not permanently “switch to” a VLAN-specific policy; **each connection** is assessed against matching policies. Review rule precedence and broad rules before changing a rule just because its name showed in activity logs.
4. Test **known, verified host IP addresses**. Avoid basing network changes on a target address provided informally without confirmation.

**Historical note:** During troubleshooting, an overly broad split-tunnel exclusion was removed. Its removal did **not** fix the issue by itself; the destination workstation IP was subsequently found to be wrong. Do not copy the historical change as a universal requirement.

## 8. FortiGate — minimum-privilege policy design

A typical connector-to-resource rule should be narrower than allowing the entire two VLANs to communicate:

```text
Policy name:        CF_Tunnel_to_VLAN20_Approved_Resources
Incoming interface: <VLAN10_INTERFACE>
Outgoing interface: <VLAN20_INTERFACE>
Source address:     <CONNECTOR_VM_IP>/32
Destination:        <APPROVED_TARGET_IP>/32 or approved hosts
Service:            TCP/445 only if SMB is required; add only approved services
Action:             ACCEPT
Schedule:           Always (or approved schedule)
NAT:                DISABLED for standard inter-VLAN internal access
Log allowed traffic: ENABLED per policy
```

- `/32` is a **single IPv4 host**. If FortiGate reports host bits will be truncated, the specified network address and mask do not agree; correct the address object rather than accepting an unintended subnet.
- Policy evaluation order matters; avoid any-any access created only to speed up troubleshooting.
- **Important:** A `cloudflared`-mediated connection may be seen by internal hosts as originating from the connector, not from the original remote WARP virtual IP. Verify actual source in FortiGate logs and use Cloudflare identity rules as an additional security layer.
- Do not enable NAT merely to make an internal VLAN accessible unless routing/address overlap specifically requires it.

## 9. Acceptance tests

### Windows remote client

```powershell
# Check local workstation identity before testing remote destination
hostname
ipconfig /all

# Verify client-to-target path (use the confirmed target IP)
Test-NetConnection <VERIFIED_VLAN20_WORKSTATION_IP> -Port 445 -InformationLevel Detailed
Test-NetConnection <VERIFIED_VLAN10_HOST_IP> -Port <APPROVED_SERVICE_PORT>
```

For the VLAN 20 TCP 445 test, `InterfaceAlias: CloudflareWARP` and a WARP next hop indicate the Windows route selected WARP. `TcpTestSucceeded: True` is the decisive end-to-end result for TCP 445. ICMP/Ping failure on its own does **not** mean SMB is unavailable.

### Ubuntu connector

```bash
ip route get <VERIFIED_VLAN20_WORKSTATION_IP>
ping -c 4 <VERIFIED_VLAN20_WORKSTATION_IP>
nc -vz -w 5 <VERIFIED_VLAN20_WORKSTATION_IP> 445
```

If needed: `sudo apt install netcat-openbsd -y`. Treat ping and TCP results separately. A connector-to-host success narrows a subsequent remote-client failure to the Cloudflare/client side; it does not automatically prove every Gateway policy is correct.

### Acceptance record

| Test | December 2 status |
|---|---|
| WARP remote access to tested VLAN 10 resource | **PASS (reported)** |
| WARP remote access to verified VLAN 20 workstation | **PASS (reported)** |
| cloudflared tunnel connection | **PASS (reported)** |
| Approved FortiGate cross-VLAN path | **PASS for tested target** |
| All possible internal protocols and destinations | **NOT TESTED** |
| All users and device profiles | **NOT TESTED** |
| External site sees the office public IP | **NOT VERIFIED** |

## 10. Post-incident configuration audit

- [ ] Confirm the VLAN 10 and VLAN 20 tunnel routes use exact approved CIDRs.
- [ ] Confirm current WARP split-tunnel mode and remove unintended broad exceptions.
- [ ] Review **all** Gateway allow policies for identity scope, rule order, CIDR, and necessary services.
- [ ] Restrict the FortiGate connector-to-VLAN20 rule to approved targets and ports; verify NAT state.
- [ ] Ensure logging is enabled appropriately in Gateway and FortiGate without recording secrets in shared documentation.
- [ ] Confirm the intended WARP protocol and review FortiGate Application Control **Monitor** exceptions created during MASQUE troubleshooting; restore inspection/enforcement where compatible.
- [ ] Confirm cloudflared restarts on host reboot, security updates are applied, and tunnel token is protected.
- [ ] Check destination Windows Firewall and SMB permissions; avoid using SMB access as a blanket proof of all services.
- [ ] Separately design/test an **office public-IP egress** solution if still required.
- [ ] Retest with host identity and IP confirmed by `hostname` and `ipconfig /all`.

## 11. Operating commands reference

```bash
# Ubuntu VM: service inspection
systemctl status cloudflared --no-pager
systemctl is-enabled cloudflared
sudo journalctl -u cloudflared -n 100 --no-pager
sudo systemctl restart cloudflared     # Disruptive briefly; use with change approval

# Ubuntu VM: routing and connectivity
ip route
ip route get <VERIFIED_TARGET_IP>
getent hosts <INTERNAL_HOSTNAME>
ping -c 4 <VERIFIED_TARGET_IP>
nc -vz -w 5 <VERIFIED_TARGET_IP> 445
```

```powershell
# Windows WARP client
hostname
ipconfig /all
route print
Test-NetConnection <VERIFIED_TARGET_IP> -Port 445 -InformationLevel Detailed
```

## 12. References

Official Cloudflare documentation (reviewed December 2, 2026):

- [Set up Cloudflare Tunnel](https://developers.cloudflare.com/tunnel/get-started/)
- [Connect an IP/CIDR to Cloudflare](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/private-net/cloudflared/connect-cidr/)
- [Split Tunnels](https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/configure/route-traffic/split-tunnels/)
- [Device profiles](https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/configure/device-profiles/)
- [Cloudflare One Client troubleshooting](https://developers.cloudflare.com/cloudflare-one/troubleshooting/warp-client/)
- [Set up Gateway network filtering](https://developers.cloudflare.com/cloudflare-one/traffic-controls/get-started/network/)
- [Update cloudflared](https://developers.cloudflare.com/tunnel/guides/update-cloudflared/)

**Companion document:** `README_Cloudflare_SASE_Troubleshooting_Lessons.md`
