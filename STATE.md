# STATE — watchmen live deployments

Factual snapshot of what's actually running, where, as of **2026-07-21**.
Update this file when deployments change. HANDOFF.md is for context;
this is for what-is-running-right-now.

---

## Repository

**GitHub:** https://github.com/SuperAngryMonkey/watchmen

| Branch | HEAD | Tag | Target |
|---|---|---|---|
| `main` | `c54c6a3` | v0.2.5 | Raspberry Pi |
| `lxc-deployment` | `69c7fe9` | v0.3.1-lxc | Unprivileged Proxmox LXC |
| `windows-deployment` | `704e80d` | v0.4.0-windows | Windows 10/11 |

**Tags on GitHub:** v0.2.0, v0.2.1, v0.2.2, v0.2.3, v0.2.4, v0.2.5,
v0.3.0-lxc, v0.3.1-lxc, v0.4.0-windows.

**Uncommitted / unpushed as of this snapshot:** none. Working tree clean.

---

## Deployment 1 — APCpi

**Retiring — Pi being repurposed for another project.**

| Field | Value |
|---|---|
| Hardware | Raspberry Pi 3B |
| Hostname | APCpi |
| LAN IP | 10.0.1.178 |
| Tailscale IP | 100.96.124.7 |
| Tailscale name | apcpi.bobcat-gondola.ts.net |
| Branch | main |
| Version at last install | pre-v0.2.4 |
| UPS attached | XS 1500G (battery dead, 2014 date) |
| Dashboard | http://10.0.1.178:8080/ |

**Action:** wipe SD card, re-flash Pi for next project.
See HANDOFF.md — Ghost decided card is not worth saving.

---

## Deployment 2 — electro

**Status: verify before assuming state.**

| Field | Value |
|---|---|
| Host type | Unprivileged Proxmox LXC |
| Proxmox host | 10.0.0.5 (production, hostname `proxmox`) |
| Container ID | 110 |
| Container hostname | electro |
| LAN IP | 10.0.0.24 |
| Tailscale IP | 100.74.226.74 |
| Branch | lxc-deployment |
| Version at last install | v0.3.0-lxc-ish (pre-pin-ups) |
| UPS attached | (verify) |
| Dashboard | http://10.0.0.24:8080/ |

**Known history:** mosquitto was `mask`ed at one point, then `unmask`ed
during 2026-05 session. Verify service state before assuming dashboard
is functional.

**To pick up:** SSH to proxmox → `pct enter 110` → check `systemctl
is-active mosquitto watchmen-web apc-mqtt-bridge apcupsd@lab1`.

---

## Deployment 3 — APC-DEV (primary lab)

**Status: live, monitored, fully upgraded.**

| Field | Value |
|---|---|
| Host type | Unprivileged Proxmox LXC |
| Proxmox host | 10.0.1.9 (lab, hostname `proxlab`) |
| Container ID | 200 |
| Container hostname | APC-DEV |
| LAN IP | 10.0.1.167 |
| Tailscale IP | 100.127.93.24 |
| Tailscale name | apc-dev.bobcat-gondola.ts.net |
| Branch | lxc-deployment |
| Version at last install | v0.3.1-lxc (with pin-ups helper) |
| Dashboard | http://10.0.1.167:8080/ |
| Dashboard via Tailscale | http://100.127.93.24:8080/ |

### UPSs attached (as of 2026-07-21)

| Label | Model | Serial | Battery | Status |
|---|---|---|---|---|
| lab1 | Back-UPS ES 600G | 4B1332P01153 | Fresh (2026-05 replaced) | ONLINE |
| lab2 | Back-UPS XS 1500G | 4B1424P23533 | Original (2014 date) | **ONLINE REPLACEBATT** — order replacement |

hiddev mapping pinned via `watchmen-pin-ups` (config in
`/var/lib/watchmen/ups-pinning.map` if run; otherwise DEVICE lines
in `/etc/apcupsd/apcupsd-lab*.conf`).

### Fleet bridge (outbound to hermes)

- Config: `/etc/mosquitto/conf.d/hermes-bridge.conf` (perms `640`, `root:mosquitto`)
- Remote: 100.102.40.12:1883 (hermes, EMQX open-source)
- Auth: `watchmen-bridge` (publish-only, ACL `fleet/watchmen/#`)
- Topic remap: local `ups/#` → remote `fleet/watchmen/#`
- Direction: outbound only, no data flows back into local topics

**To undo the fleet bridge entirely:**
```bash
pct exec 200 -- rm /etc/mosquitto/conf.d/hermes-bridge.conf
pct exec 200 -- systemctl restart mosquitto
```

---

## Deployment 4 — Windows 10/11

**Not currently deployed anywhere. Code is ready.**

Repo has the tooling at `windows-deployment` / v0.4.0-windows. First
Windows deployment will be the field test.

To deploy: see `windows/INSTALL-WINDOWS.md`.

---

## hermes (shared fleet MQTT broker — not part of watchmen)

Listed here because APC-DEV publishes to it. Watchmen doesn't own or
manage hermes.

| Field | Value |
|---|---|
| Tailscale IP | 100.102.40.12 |
| Broker | EMQX (open-source edition) |
| Port | 1883 (TCP), verify WebSocket port separately |
| Topic namespace received from watchmen | fleet/watchmen/# |
| Users | `watchmen-bridge` (publish-only), `svc-monitor` (subscribe-only) |
| Persistence | **not yet configured.** EMQX open-source lacks Postgres sink. Small Python subscriber TODO on hermes side. |

---

## Access paths (from Ghost's Mac)

For quick reference:

```bash
# SSH direct via Tailscale (works because Mac is user-owned, not tagged)
ssh root@100.127.93.24                # apc-dev
ssh root@100.96.124.7                 # apcpi (until wiped)
ssh root@100.74.226.74                # electro
ssh root@100.86.245.30                # prod proxmox host
ssh root@100.105.71.57                # lab proxmox (proxlab)

# LAN alternates
ssh root@10.0.1.167                   # apc-dev on lab LAN
ssh root@10.0.0.5                     # prod proxmox
ssh root@10.0.1.9                     # lab proxmox (proxlab)

# Push a file to an unprivileged LXC via its Proxmox host
scp <file> root@10.0.1.9:/tmp/x && ssh root@10.0.1.9 "pct push 200 /tmp/x <path-in-container>"
```

---

## Open action items (from this session)

Nothing blocking. In priority order:

1. **Replace battery on lab2 XS 1500G** (2014 factory battery, REPLACEBATT
   flag actively firing)
2. **Run `watchmen-pin-ups` on APC-DEV** to save the baseline mapping
   (if not already done)
3. **Wipe APCpi SD card** when Ghost is ready to repurpose the Pi
4. **Verify electro deployment state** — hasn't been touched in weeks

Nothing here needs to happen tonight.

---

*Snapshot taken: 2026-07-21 during a live session with Ghost.*
