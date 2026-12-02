# Cloudflare SASE — Troubleshooting Log, Root Cause, and Lessons Learned

**Incident window:** November 23–December 2, 2026  
**Final status:** Remote access to verified test resources on VLAN 10 and VLAN 20 working  
**Primary VLAN 20 incident root cause:** **Incorrect destination workstation IP supplied during testing**  
**Sensitivity:** Sanitized — no real workstation addresses, gateway addresses, internal names, employee emails, tunnel tokens, or management details.

> **Purpose:** Preserve the useful diagnostics and reasoning from the deployment, including steps that did not turn out to be the cause. The sequence below is reconstructed from our conversations; where exact command output or configuration state was unavailable, it is explicitly described as a discussion or proposed check, not a verified action.

## 1. Problem statement

A remote Windows client enrolled in Cloudflare WARP could reach an office resource on **VLAN 10** but initially appeared unable to reach a Windows workstation on **VLAN 20** via TCP port **445** (SMB). The Cloudflare Tunnel connector was an Ubuntu VM on VLAN 10. A FortiGate policy had already been created for connector-to-VLAN20 access.

An earlier onboarding problem (OTP / identity enrollment) and a separate MASQUE transport problem had been resolved or improved during the wider setup. The VLAN 20 failure was ultimately a **false negative caused by testing the wrong destination IP**.

## 2. Symptoms and observations

| Observation | Interpretation at the time | Final interpretation |
|---|---|---|
| VLAN 10 accessible from WARP | Tunnel and some policies worked | Correct for tested host |
| VLAN 20 test failed | Possible Cloudflare routing / Gateway / FortiGate fault | Wrong host IP was being tested |
| Windows `Test-NetConnection` selected `CloudflareWARP` | Client traffic entered WARP | Correct, but not proof of full end-to-end reachability |
| Ping to supplied VLAN 20 IP timed out | ICMP unanswered | Not evidence the *real workstation* was unreachable |
| TCP/445 to supplied IP failed | SMB path/service failure suspected | The target supplied for testing was incorrect |
| Expected VLAN 20-specific policy had no activity | Suspected identity/policy-switch problem | Could reflect first-match/broad-policy behavior; not demonstrated as the actual outage cause |
| Connector-side VLAN 20 TCP/445 was reportedly working during testing | LAN inter-VLAN path likely available | Supported focusing on destination verification and remote side |
| Correct IP confirmed with colleague; VLAN 20 became reachable | Retest result | **Decisive incident resolution** |

## 3. Timeline (reconstructed)

### A. Initial Cloudflare enrollment

- Account access was recovered and the Zero Trust organization/team was created.
- A Mac and then a Windows PC were enrolled.
- **Problem:** “Sign-in restricted to members” appeared; an OTP-based email login path was eventually identified and used.
- **Related issue:** Some one-time PIN emails appeared in spam or were not received promptly by certain addresses.
- **Lesson:** Verify identity permissions, accepted email address, spam folder, and OTP method before diagnosing connectivity as a tunnel failure.

### B. WARP transport issue — MASQUE vs WireGuard

- **Observed:** WireGuard connected; MASQUE initially failed on a more restrictive network.
- FortiGate Application Control blocked Cloudflare proxy-related application signatures.
- **Change reported:** Cloudflare proxy signatures were set to **Monitor**; MASQUE was then reported working.
- **Lesson:** Transport failures can occur *before* private-network policies are relevant. Inspect FortiGate application/security logs; avoid a blanket “allow everything” workaround. After restoring operation, evaluate whether the temporary Monitor rule should be narrowed or returned to an enforcement setting.

### C. Tunnel and route setup

- An Ubuntu VM inside VLAN 10 hosted the connected `cloudflared` tunnel.
- WARP remote access to VLAN 10 was confirmed.
- VLAN 20 access required consideration of **three independent Cloudflare layers**: private-network route, WARP Split Tunnels, and Gateway network policy, plus FortiGate's VLAN 10 → VLAN 20 rule.
- A question arose about whether a device must reauthenticate or “switch” from a VLAN 10 policy to a VLAN 20 policy.
- **Clarification:** Gateway network policies are checked against traffic; the WARP device does not permanently change its user policy merely because the destination subnet changes. Policy logs can show a broad rule taking precedence over a specific one.

### D. The misleading VLAN 20 connectivity test

- The remote Windows test used a target IP that a colleague had supplied.
- `Test-NetConnection <SUPPLIED_IP> -Port 445 -InformationLevel Detailed` showed:
  - `InterfaceAlias: CloudflareWARP`
  - A WARP-assigned source and WARP virtual next hop
  - `PingSucceeded: False`
  - `TcpTestSucceeded: False`
- This made it reasonable to explore routing, filtering, Windows Firewall, and SMB, but **did not establish that the intended host had failed**.
- A broad overlapping WARP Split Tunnels exclusion was removed during investigation, but the reported failure persisted.
- Cloudflare logs showed activity on a broader policy when a separate VLAN 20 rule was expected. This was investigated but was **not established as the root cause**.
- The Ubuntu-to-VLAN20 TCP 445 path had reportedly worked in local tests. This suggested the connector's local route was not the fundamental obstacle for the tested reachable host.

### E. Root cause identified — December 2, 2026

1. The user independently reconfirmed the target workstation IP with the colleague.
2. The colleague's earlier address turned out to be **incorrect**.
3. The test was repeated against the correct workstation address.
4. **VLAN 20 became reachable over the existing Cloudflare SASE path.**

**Root cause:** bad test input (wrong destination address), not a confirmed Cloudflare routing or FortiGate policy failure.

**Important nuance:** The success after the correct address was used supports the working final path, but by itself does **not** prove that every earlier configuration change was unnecessary or that all versions of the earlier configuration would have worked. The exact counterfactual was not tested. Audit any changes made during investigation.

## 4. Layered diagnostic model

```text
[1] Verify target identity and IP directly at target
    ↓
[2] Confirm the application/port actually listens at that target
    ↓
[3] Test Ubuntu connector → target IP and port
    ↓
[4] Check FortiGate VLAN source/destination/security logs
    ↓
[5] Check Cloudflare Tunnel health and private-network CIDR route
    ↓
[6] Check WARP device profile / Split Tunnels / Windows route
    ↓
[7] Check Cloudflare Gateway network-policy match and identity
    ↓
[8] Retest from WARP client; record results and matched rule
```

**Never skip Step 1.** It is inexpensive and protects the rest of the diagnosis from being built on a bad assumption.

## 5. Commands used / recommended and what they tell you

### 5.1 At the actual Windows workstation (most important)

```powershell
hostname
ipconfig /all
Get-NetIPAddress -AddressFamily IPv4
```

Confirm **hostname, interface, IPv4 address, subnet mask, VLAN, and default gateway**. If permitted, confirm its DHCP lease or switch access-port/VLAN assignment. Compare against the address supplied to the remote tester.

For SMB specifically on the target:

```powershell
Get-Service LanmanServer
Get-NetTCPConnection -LocalPort 445 -State Listen -ErrorAction SilentlyContinue
```

Check Windows Firewall rules for the correct network profile; do not open SMB to the public Internet.

### 5.2 From the Ubuntu cloudflared connector

```bash
ip route get <VERIFIED_TARGET_IP>
ping -c 4 <VERIFIED_TARGET_IP>
nc -vz -w 5 <VERIFIED_TARGET_IP> 445
```

If `nc` is missing:

```bash
sudo apt update
sudo apt install netcat-openbsd -y
```

**Reasoning:** If the connector can reach the correct target/port but WARP cannot, the investigation should move toward Cloudflare routes, device policy, Gateway filtering, and client-side routing. If the connector cannot reach it, inspect the actual LAN/firewall/host path first. An ICMP timeout is not proof TCP/445 fails.

### 5.3 From the remote WARP client (Windows)

```powershell
Test-NetConnection <VERIFIED_TARGET_IP> -Port 445 -InformationLevel Detailed
route print
Get-NetRoute -AddressFamily IPv4
```

Interpret carefully:

| Field | Meaning |
|---|---|
| `InterfaceAlias: CloudflareWARP` | Windows selected the WARP interface for its outgoing attempt |
| `SourceAddress` | The local source address selected for this test; may be a WARP virtual address |
| `NetRoute (NextHop)` | The next hop selected by the OS; virtual WARP next hop is not office FortiGate next hop |
| `PingSucceeded: False` | No ICMP echo reply; Windows Firewall often blocks ICMP |
| `TcpTestSucceeded: False` | TCP handshake to **that exact IP/port** failed; cause remains unknown |
| `TcpTestSucceeded: True` | Successful TCP connectivity to **that exact IP/port** |

A successful WARP route selection **does not prove** that Cloudflare delivers the packet to the connector, and a failed test to an **incorrect IP** says nothing definitive about the intended host.

### 5.4 On Ubuntu: tunnel service diagnostics

```bash
cloudflared --version
systemctl is-enabled cloudflared
sudo systemctl status cloudflared --no-pager
sudo journalctl -u cloudflared -n 100 --no-pager
```

If the service isn't running, investigate logs, DNS, system time, outbound security policy, and tunnel credentials. Do not paste tokens or full logs with sensitive details into public channels.

### 5.5 Cloudflare dashboard checks

1. **Tunnel health:** Is the correct `cloudflared` connector online?
2. **Private-network routes:** Is the exact VLAN 20 destination route bound to the healthy tunnel and right virtual network?
3. **Device profile:** Is the remote user matched to the expected profile? Which Split Tunnels mode and route exceptions apply?
4. **Gateway network policies:** Which rule actually matched? Check rule priority, identity, destination CIDR, protocol and port.
5. **Gateway logs:** Correlate the specific destination/port and timestamp, not just a policy's descriptive name.

**Important concept:** Network policy matches do not automatically add private network routes; split-tunnel rules do not automatically authorize traffic; FortiGate rules do not configure WARP clients.

### 5.6 FortiGate checks

Conceptual policy audit:

```text
Source interface:   VLAN 10 / connector side
Destination iface:  VLAN 20
Source IPv4:        <CONNECTOR_IP>/32
Destination IPv4:   <VERIFIED_TARGET_IP>/32
Service:            TCP/445 (for SMB test)
NAT:                Off for ordinary internal routing
Logging:            Enabled
```

Review traffic logs filtered to the **verified** destination IP and test timestamp. Check whether the traffic is accepted or denied, what rule matched, and whether a valid response returned. Policies with a broad source/destination/service scope that were added for debugging should be removed or narrowed after approved verification.

## 6. Hypotheses considered versus outcome

| Suspected cause | Evidence / test | Disposition |
|---|---|---|
| WARP not routing toward VLAN 20 | `Test-NetConnection` selected `CloudflareWARP` | Not supported as the direct explanation for the incorrect-IP attempt |
| VLAN 20 missing private route | Proposed dashboard inspection | Not proven to be the failure; final target was reachable |
| Device needs reauthentication for separate VLAN rule | Question discussed | Not required merely to choose a different destination-based Gateway rule |
| Broad policy matched before specific policy | Cloudflare activity appeared on broad policy | Plausible policy ordering issue; not demonstrated as outage cause |
| Overlapping split-tunnel exclusion | Broad exclusion removed; initial failure remained | Not demonstrated as root cause |
| FortiGate VLAN policy or NAT issue | Connector-to-VLAN20 path reportedly worked; target later reachable | Not demonstrated as root cause |
| Windows target SMB/firewall issue | TCP 445 test initially failed against supplied IP | Wrong IP invalidated conclusion about intended workstation |
| **Wrong destination workstation IP** | Colleague reconfirmed IP; correct target became accessible | **Confirmed root cause of apparent VLAN 20 failure** |

## 7. What was valuable about the troubleshooting

1. **Route selection is not end-to-end reachability.** `CloudflareWARP` in `Test-NetConnection` confirms the interface choice, not application success.
2. **A failed port test applies only to the address actually tested.** Treat the target IP as a hypothesis to verify.
3. **Keep routing and authorization distinct.** Private CIDR routes, WARP Split Tunnels, Cloudflare Gateway identity policies, and FortiGate policies have different jobs.
4. **Policy activity does not mean the client “switched VLAN policies.”** Rule match order can explain why a broader policy logs connections.
5. **ICMP and TCP results are different.** A Windows host may block ping while permitting TCP/445.
6. **Test as close to the resource as possible.** Connector-side tests isolate the LAN before Cloudflare-side changes.
7. **Temporary security changes need cleanup.** MASQUE Monitor exceptions and broad allow rules may outlive the incident if not audited.
8. **Maintain a test target inventory.** Ask for hostname + locally verified IP and the intended port, not an address relayed from memory.

## 8. Standard runbook for future incidents

### Before any firewall change

- [ ] Confirm affected user's identity, WARP connection, device profile, timestamp.
- [ ] Verify destination host **on the host itself** (`hostname`, `ipconfig /all`).
- [ ] Confirm VLAN, IP, mask, default gateway, and target TCP port/service.
- [ ] Test locally from the connector and record results.
- [ ] Test from WARP and record `InterfaceAlias`, `TcpTestSucceeded`, and time.
- [ ] Correlate Cloudflare Gateway logs and FortiGate logs using the same destination/port/time.

### After the issue is resolved

- [ ] Retest VLAN 10 and VLAN 20 from an authorized remote PC.
- [ ] Review policy changes made while the destination IP was wrong.
- [ ] Narrow or revert provisional access exceptions, subject to change control.
- [ ] Confirm tunnel service auto-start and healthy status after reboot.
- [ ] Document verified hostname-to-IP mapping in a restricted inventory.
- [ ] Record **what was actually proven**; do not assume all VLANs, hosts, or services were tested.

## 9. Suggested incident record for internal ticket

**Issue:** WARP remote client appeared unable to access VLAN 20 Windows workstation (SMB TCP/445).  
**Impact:** Remote-access validation was delayed; no verified production service outage from this incident.  
**Initial evidence:** VLAN 10 passed; attempted VLAN 20 TCP/445 failed with WARP route selected.  
**Findings:** The target address supplied for the VLAN 20 test was incorrect.  
**Corrective action:** Reconfirmed workstation IPv4 address and retested the intended target.  
**Result:** VLAN 20 access succeeded; VLAN 10 remained operational.  
**Preventive action:** Verify target hostname/IP locally before any cross-network troubleshooting; audit temporary Cloudflare/FortiGate adjustments.  
**Root cause category:** Test-data / endpoint identification error.

## 10. Reference links

- [Cloudflare: Private IP/CIDR network routes](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/private-net/cloudflared/connect-cidr/)
- [Cloudflare: Split Tunnels](https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/configure/route-traffic/split-tunnels/)
- [Cloudflare: Device profiles](https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/configure/device-profiles/)
- [Cloudflare: Client troubleshooting](https://developers.cloudflare.com/cloudflare-one/troubleshooting/warp-client/)
- [Cloudflare: Gateway network filtering](https://developers.cloudflare.com/cloudflare-one/traffic-controls/get-started/network/)

**Companion:** `README_Cloudflare_Zero_Trust_SASE_Setup.md`


---

## 11. Lecture notes — Gateway Allow, Block, and default-deny behavior

**Topic:** Why private VLAN access continued to work with Gateway Network Allow policies disabled, and how to build identity-based isolation.

**Context (December 2, 2026):** After VLAN 20 became reachable using the *correct* workstation IP, we performed additional policy-isolation tests. The VLAN 20 private-network route remained configured. Its destination was removed from the broader `Allow-IT-on-BOH-LAN` policy, and the separate `Allow-IT-on-IT-NET` policy was disabled. TCP/445 remained reachable. Even after **all** Gateway Network policies were disabled, the same TCP test still succeeded. This is a separate **security-policy observation**, not a recurrence of the wrong-IP incident.

### 11.1 Learning objectives

At the end of this lesson, an administrator should be able to:

1. Explain the difference between a tunnel route, a client routing decision, a Gateway Network policy, and an on-premises firewall policy.
2. Explain why an Allow policy alone is **not** a whitelist for a private VLAN.
3. Construct a rule order that allows named identities to defined destinations and denies other identities.
4. Validate that Gateway filtering is actually being applied, rather than assuming a dashboard rule is enforced.

### 11.2 The four independent controls

| Layer | Question answered | Example |
|---|---|---|
| Tunnel private-network route | Where should Cloudflare send traffic for a destination CIDR? | VLAN 20 route points to the connected Ubuntu `cloudflared` tunnel |
| WARP client routing / Split Tunnels | Does the remote client send this destination through WARP? | `Test-NetConnection` reports the `CloudflareWARP` interface |
| Gateway Network policy | Is this identity/traffic permitted **at Cloudflare**? | IT users allowed to VLAN 20; others blocked |
| FortiGate firewall policy | Is connector-originated traffic permitted between internal networks? | Narrow rule permitting connector IP to authorized VLAN 20 hosts/services |

**Key principle:** A **route is not an authorization**. A FortiGate inter-VLAN Allow rule may make the onward path possible, but it does not create identity restrictions at Cloudflare. Conversely, a Gateway Allow decision cannot override a FortiGate Deny decision.

### 11.3 Why connectivity worked with all Gateway Network policies disabled

Cloudflare Gateway's documented **default Network action is Allow** when no active rule matches. Therefore, disabling the two Allow rules and the final Block rule leaves traffic *unblocked at that Gateway policy layer*. If the WARP route, private route, connector, FortiGate rule, and destination service all work, TCP/445 may succeed.

This explains the test result without treating the Allow rules as defective. It does **not** prove that the FortiGate rule is the only permission involved, or that Gateway inspected the connection: proxy settings and logs must also be checked.

**Crucial distinction:** An Allow rule without an effective deny rule says *“these matching connections are allowed”*, not *“all other connections are denied.”*

### 11.4 First-match precedence and the catch-all Block rule

Gateway **Network** policies are evaluated in precedence order (top to bottom in this example), with the **first matching rule** deciding the Network policy action. A lower-priority Block rule will not override an earlier matching Allow rule.

| Order | Example rule | Identity / source criterion | Destination criterion | Action |
|---|---|---|---|---|
| 1 | `Allow-IT-on-IT-NET` | Approved IT identities | VLAN 20, only required hosts/services | **Allow** |
| 2 | `Allow-IT-on-BOH-LAN` | Approved BOH and/or IT identities | VLAN 10, only required hosts/services | **Allow** |
| 3 | `Default deny for private traffic` | **No identity restriction** (all identities reaching this rule) | **VLAN 10 OR VLAN 20** | **Block** |

**Worked example A — authorized IT user to an approved VLAN 20 host:** Matches rule 1 → Allowed at Gateway → FortiGate and destination host still must permit the connection.

**Worked example B — BOH user to VLAN 20:** Does not match rule 1 or rule 2 (assuming rule 2 is *only* VLAN 10) → Matches rule 3 → Blocked.

**Worked example C — unknown enrolled identity to VLAN 10:** Does not meet the identity restriction in rule 2 → Matches rule 3 → Blocked.

**Worked example D — Block mistakenly placed first:** Destination VLAN 20 matches Block before the identity-specific Allow → Even approved IT users are blocked.

**Worked example E — all three rules disabled:** No active Gateway Network rule matches → Network filtering defaults to Allow (if traffic is proxied and no other security control blocks it).

### 11.5 Building the deny rule correctly

Use **Destination IP** network selectors with the actual approved CIDRs (do not copy sensitive real addresses into publicly shared notes):

```text
(Destination IP in <VLAN10_CIDR>) OR
(Destination IP in <VLAN20_CIDR>)
Action: Block
Identity conditions: None
Priority: Below the specific Allow policies
```

Why **OR**? A single destination address may belong to either VLAN's subnet, but not normally both disjoint subnets. Combining two distinct destinations with AND would not match either one.

**Scope caution:** Avoid blanket `10.0.0.0/8` or `192.168.0.0/16` rules unless those entire ranges are actually intended to be protected. An overbroad rule can break unrelated private traffic; an underbroad rule can leave an unintended path open. Do not assume that a policy called “Default deny for private traffic” actually covers both VLANs—open and inspect its criteria.

### 11.6 Why a “default deny” rule appeared in the dashboard

The December 2 dashboard screenshot showed three policy rows, all **disabled** at the time:

1. `Allow-IT-on-IT-NET` — Allow
2. `Allow-IT-on-BOH-LAN` — Allow
3. `Default deny for private traffic` — Block

The Block rule's **name does not prove** that it was automatically created by Cloudflare, nor does the name prove its actual destination conditions. Its exact conditions and origin were not verified in the screenshot. The administrator should inspect the rule before enabling it.

### 11.7 Enforcement requirements and validation

A dashboard rule will only control a particular test if that traffic actually passes through the relevant Cloudflare Gateway **proxy/filtering path**. Check the organization's traffic/proxy settings for TCP and UDP inspection, the WARP device profile, and any bypass/exclusion conditions. A tunnel route alone is not proof of policy inspection.

**Suggested controlled test:**

1. Preserve a known-good connection and record the current policy order/configuration; coordinate any production change.
2. Verify the target host's IP directly and select a **dedicated test workstation**.
3. Confirm Gateway TCP proxying and private-network routes, and that the WARP client routes the target through WARP.
4. Enable accurately scoped Allow policies, followed by a lower-priority Block policy for both VLANs.
5. On an approved IT WARP identity, establish a **new** connection and run `Test-NetConnection <VERIFIED_VLAN20_TEST_IP> -Port 445` → expected **True** if the target service is listening and downstream controls permit it.
6. On an identity *not* matched by any Allow rule, run the same **new** TCP test → expected **False**.
7. Confirm Gateway Network logs show the **actual matching policy and action** for each fresh test; inspect FortiGate logs to identify downstream policy matches. Do not infer effective enforcement solely from a failed ping or a blocked port.
8. Remove temporary test exceptions and maintain a documented approved policy baseline.

**Troubleshooting guide if a supposed Block still permits TCP/445:** confirm the rule is enabled; check the source identity and destination/port selectors; verify priority; confirm the target CIDR; validate WARP routing, TCP proxy/inspection, any bypass behavior, new-versus-existing connection state, and Gateway logs. Keep the FortiGate rules narrowly scoped as defense in depth.

### 11.8 Review questions and answers

**Q1. Is a VLAN 20 private route still needed if Gateway Network rules exist?**  
**A:** Yes. The route delivers traffic to the proper tunnel; the policy determines whether matching traffic should be allowed.

**Q2. Do I need one Block rule per Allow rule?**  
**A:** No. One correctly scoped catch-all Block rule after the Allow rules can deny every other identity for the covered destinations.

**Q3. Does an identity-free Block for VLAN 10 and VLAN 20 override my earlier Allow policies?**  
**A:** No—provided the specific Allow policies are higher priority and match the authorized connection. The first matching Network policy determines the action.

**Q4. Does a working FortiGate VLAN 10 → VLAN 20 rule mean identity isolation works?**  
**A:** No. It means the internal firewall may permit the connector's traffic. Verify Cloudflare's identity-based decisions separately.

**Q5. Why did TCP/445 succeed after all Gateway Network rules were disabled?**  
**A:** Unmatched Network traffic defaults to Allow at that Cloudflare layer; the configured route and downstream internal permissions remained usable.

### 11.9 Official references for this lesson

- [Cloudflare — Order of enforcement and default actions](https://developers.cloudflare.com/cloudflare-one/traffic-controls/order-of-enforcement/)
- [Cloudflare — Gateway Network policies and proxy requirement](https://developers.cloudflare.com/cloudflare-one/traffic-controls/network-policies/)
- [Cloudflare — Common Network policies, including private-network restrictions](https://developers.cloudflare.com/cloudflare-one/traffic-controls/network-policies/common-policies/)
- [Cloudflare — Connect an IP/CIDR and protect private networks](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/private-net/cloudflared/connect-cidr/)

**Lecture takeaway:** **Allow the few, block the rest, and verify enforcement with logs.** Route availability and access authorization are separate security decisions.
