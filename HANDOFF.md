# HANDOFF — watchmen

> *"The best code is code you can walk away from and someone else can walk into."*

This document is for whoever picks up watchmen next — future Ghost, another
operator, or Claude in a fresh session. It captures the state of the world
as of the most recent commit, the deployed systems, and the trailing
threads worth knowing about.

Repository: **https://github.com/SuperAngryMonkey/watchmen**
Owner: 800 Pound Gorilla Inc. (Ghost / James Smith)
License: MIT

---

## What watchmen is

Multi-UPS monitoring stack for APC UPSs. Each agent (a Raspberry Pi, LXC
container, or Windows PC) reads USB-attached APC UPS(s) via apcupsd,
publishes state to an MQTT broker, and renders a live browser dashboard.

Three deployment targets, one MQTT contract, one dashboard.

```
       APC UPS                        APC UPS                    APC UPS
          |                              |                          |
          v USB-HID                      v USB-HID                  v USB-HID
   +--------------+               +--------------+           +--------------+
   | Raspberry Pi |               |  LXC (Prox)  |           |   Windows    |
   |   apcupsd    |               |   apcupsd    |           |   apcupsd    |
   |    bridge    |               |    bridge    |           |    bridge    |
   +------+-------+               +------+-------+           +------+-------+
          | MQTT publish                 | MQTT publish             | MQTT publish
          v                              v                          v
                            +---------------------------+
                            |    mosquitto broker       |
                            |    ups/labN/state         |
                            |    ups/labN/available     |
                            |    ups/_bridge/available  |
                            +-----------+---------------+
                                        |
                                        v subscribe over WebSocket
                            +---------------------------+
                            |   Browser Dashboard       |
                            |   http://<host>:8080/     |
                            +---------------------------+
```

---

## Repository state

```
main                   → v0.2.5      Pi target
lxc-deployment         → v0.3.1-lxc  Unprivileged Proxmox LXC target
windows-deployment     → v0.4.0-windows  Windows 10/11 target
```

Nine tags: v0.2.0, v0.2.1, v0.2.2, v0.2.3, v0.2.4, v0.2.5, v0.3.0-lxc,
v0.3.1-lxc, v0.4.0-windows. All pushed. Nothing uncommitted, nothing local.

### What changes between the branches

`main` (Pi) and `lxc-deployment` share ~95% of the codebase. Same apcupsd
configs, same bridge, same systemd units, same dashboard. Differences:

| File | Pi (main) | LXC (lxc-deployment) |
|---|---|---|
| `install.sh` | Pi installer | not present |
| `install-lxc.sh` | not present | LXC installer |
| `deploy.sh` | laptop→Pi SSH push | not present |
| `deploy-lxc.sh` | not present | laptop→Proxmox host with pct push |
| `udev/` | container has udev | not present |
| `udev-host-side/` | not present | host-side udev rule reference |
| `HOST-SIDE-SETUP.md` | not present | Proxmox-side USB passthrough walkthrough |

`windows-deployment` adds a `windows/` folder with PowerShell installers
and the INSTALL-WINDOWS.md walkthrough. Everything else is inherited from
main at v0.2.4.

---

## Deployed systems (as of 2026-07-21)

Live deployments known to be up:

### APCpi

- Hardware: Raspberry Pi 3B
- LAN IP: `10.0.1.178`
- Tailscale: `100.96.124.7` / `apcpi.bobcat-gondola.ts.net`
- Deployment: Pi target from `main` branch
- Status: **being retired.** Ghost plans to repurpose this Pi for another
  project. SD card is not worth saving; recreate from repo when needed.
- Currently has: XS 1500G UPS attached (but battery dead, factory date
  2014, worth flagging on any redeployment)

### electro (LXC 110 on production Proxmox)

- Proxmox host: `10.0.0.5` (production, hostname `proxmox`)
- Container: CT 110, hostname `electro`
- LAN IP: `10.0.0.24`
- Tailscale: `100.74.226.74`
- Deployment: LXC target from `lxc-deployment`
- Status: **may be idle.** mosquitto was masked at one point then
  unmasked. Verify current state before assuming anything.

### APC-DEV (LXC 200 on lab Proxmox)

- Proxmox host: `10.0.1.9` (lab, hostname `proxlab`)
- Container: CT 200, hostname `APC-DEV`
- LAN IP: `10.0.1.167`
- Tailscale: `100.127.93.24` / `apc-dev.bobcat-gondola.ts.net`
- Deployment: LXC target from `lxc-deployment`
- Status: **live and monitored.** Two UPSs attached as of most recent
  session:
  - `lab1`: Back-UPS ES 600G, S/N 4B1332P01153 (fresh battery)
  - `lab2`: Back-UPS XS 1500G, S/N 4B1424P23533 (**REPLACEBATT flag** —
    2014 battery, order replacement)
- Dashboard: http://10.0.1.167:8080/ or http://100.127.93.24:8080/
- Also runs a **mosquitto bridge to hermes** at `100.102.40.12:1883`,
  mirroring `ups/#` to `fleet/watchmen/#` on the shared fleet broker

### hermes (shared fleet MQTT broker)

- Not part of watchmen but relevant: APC-DEV publishes upstream to hermes
- IP: `100.102.40.12`
- Broker: EMQX (open-source)
- Topic: `fleet/watchmen/labN/state` (and availability, alert)
- Credentials on hermes:
  - `watchmen-bridge` (publish-only, ACL: `fleet/watchmen/#`)
  - `svc-monitor` (subscribe-only, ACL: `fleet/#`)
- Bridge config on APC-DEV: `/etc/mosquitto/conf.d/hermes-bridge.conf`
- **Not persisted yet** — hermes needs a subscriber that writes to
  Postgres. Enterprise EMQX feature; open-source path is a small
  Python subscriber. Separate work item, not watchmen's.

---

## Open threads (things worth knowing about)

These are non-blocking but worth attention when picking up:

### Priority: bugs still present

1. **`mains_v: 15.0` mislabel in bridge normalizer.** The bridge's
   Python normalizer picks up `MBATTCHG` (a percentage) and mislabels it
   as `mains_v`. Cosmetic — doesn't affect UPS monitoring — but should
   be fixed. `bridge/apc-mqtt-bridge.py` normalize() function.

2. **`_bridge` service still runs as `nobody`.** systemd throws a
   warning: "Special user nobody configured, this is not safe!" A
   `watchmen` system user would be the clean fix. Update the systemd
   unit `systemd/apc-mqtt-bridge.service`.

### Priority: features sketched, not built

3. **watchmen-hub LXC.** Sketched during architecture discussions as a
   dedicated dashboard-only container that subscribes to a fleet
   broker (hermes) and shows every UPS across every site in one view.
   Right shape long-term. Not built. Would be a `windows-hub` or
   `watchmen-hub` branch.

4. **Pi Zero 2W single-UPS edge node kit.** Discussed as a productizable
   SKU: BOM ~$30, sells for ~$150-200 + monthly monitoring. Software
   works today (main branch installs cleanly on Pi Zero 2W). Just needs
   packaging, documentation, and a pricing/sales story.

5. **RAK4631 + LoRaWAN node variant.** For sites without IP networking.
   Would publish UPS state over LoRa to a ChirpStack gateway.
   Sketched but not built. Ghost has extensive RUI3 experience.

6. **SQLite history logger.** Currently the dashboard shows a 60-sample
   sparkline for line voltage but doesn't persist. Adding a
   local logger would enable 24-hour backfill on page load.

### Priority: repeatable operational stuff

7. **Battery date update on the XS 1500G** via `apctest`. Cosmetic but
   worth doing whenever a battery is physically replaced. Procedure:
   ```
   systemctl stop apcupsd@lab2      # (or whichever instance)
   apctest                          # menu: View/Change battery date
   systemctl start apcupsd@lab2
   ```
   Note: `apcupsd` for Windows also supports this via the same
   `apctest.exe`.

8. **Mosquitto default is anonymous.** All deployments run with no MQTT
   auth. Fine on trusted LANs and Tailscale. Absolutely not safe on
   public networks. When moving to any public exposure, add
   `mosquitto_passwd` credentials and topic ACLs.

### Priority: future architectural moves

9. **Cloud plane.** Discussed as an eventual SaaS play — multi-tenant
   management console, per-customer topic isolation, real auth, real
   billing. See the 60-day-experiment recommendation from the earlier
   discussion. Not built. Ghost has the on-prem primitives working;
   the cloud pivot is a business decision, not a tech decision.

10. **Auth layer for the dashboard.** Currently open to anyone who can
    hit port 8080. Fine for homelab. For customer sites, need at
    minimum basic auth via a reverse proxy (Caddy with `basicauth`) or
    Tailscale Serve for tailnet-only access.

---

## How to pick up work

### If you want to fix a bug

```bash
# From your Mac:
git clone https://github.com/SuperAngryMonkey/watchmen.git
cd watchmen
git checkout main                  # or lxc-deployment / windows-deployment
```

Make changes. Test against a live deployment (APC-DEV is currently the
most active). Commit with clear messages.

For dashboard-only changes (HTML/CSS/JS), no full reinstall needed —
push `web/index.html` to the target's `/var/lib/watchmen-web/index.html`
and refresh the browser.

### If you want to add a new deployment target

Follow the existing branch pattern — new branch off main, add
target-specific installer + docs, share everything else with main.
Existing branches (`lxc-deployment`, `windows-deployment`) are worth
studying as templates.

### If you want to deploy watchmen fresh somewhere

Depends on target:

- **Pi**: `git clone`, `sudo ./install.sh`, follow README.md
- **Proxmox LXC**: read `HOST-SIDE-SETUP.md` FIRST (host udev + LXC
  config), then run `./install-lxc.sh` inside the container
- **Windows**: read `windows/INSTALL-WINDOWS.md`, install apcupsd,
  Python, nssm, then run `windows/configure.ps1`

### If you want to talk to Ghost about watchmen

- Twitter/X: @800poundgorilla (or wherever he lives online)
- Company: 800 Pound Gorilla Inc.
- Location: Lauderdale-by-the-Sea, Florida

---

## Contract this codebase enforces

For posterity — the invariants the system maintains:

1. **Topic schema is stable across all agents.** Whether the message
   comes from a Pi, LXC, or Windows box, it lands as
   `ups/<name>/state` with the same JSON payload shape.

2. **Bridge alerts are edge-triggered.** `ups/<name>/alert` fires ONCE
   per STATUS transition. Not on every poll cycle while a condition
   persists. Downstream notification systems (Twilio, PagerDuty) get
   one page per outage.

3. **Null-safe field normalization.** Different APC models expose
   different fields. The bridge normalizer returns `null` for missing
   fields rather than omitting them — downstream consumers can assume a
   stable schema.

4. **LWT-style availability topics.** `ups/<name>/available` flips to
   `offline` when the bridge fails to poll that UPS.
   `ups/_bridge/available` flips to `offline` via MQTT last-will if the
   bridge process dies. Downstream can distinguish "UPS on battery"
   (real alert) from "monitoring is broken" (different real alert).

5. **Every dashboard shows the same UPS the same way.** Same badges,
   same layout, same status alerts. Multi-site consistency matters when
   you're triaging incidents at 2am.

Break any of these at your peril. They're the reason the system is
usable in the field.

---

## What tonight (2026-07-21) delivered

- Fixed a real bug: dashboard was silently dropping NOBATT, REPLACEBATT,
  and OVERLOAD status modifiers — hiding conditions that mean the UPS
  will not actually save you. Caught in the field when adding a UPS
  with a dead battery. Shipped as v0.2.4.

- Added `watchmen-pin-ups` helper: solves the "hiddev enumeration order
  isn't stable across replugs" bug that caused UPS-to-lab labels to
  swap silently after a container restart. Shipped as v0.2.5 (main) /
  v0.3.1-lxc (LXC).

- Ran the fix live: on APC-DEV, lab1 = ES 600G, lab2 = XS 1500G, both
  reading distinct UPSs, both flagged correctly in the dashboard.

- Discovered lab2's XS 1500G is throwing REPLACEBATT flag (2014 factory
  battery date). Battery replacement needed.

- APC-DEV's mosquitto now bridges outbound to hermes on
  `100.102.40.12:1883` — every UPS metric mirrored to
  `fleet/watchmen/#` on the fleet broker. Real fleet aggregation
  working.

- Full trace of the session is in the Anthropic conversation history
  from that date if more detail is needed.

---

## Emergency numbers

If something is broken and you need to bring it back FAST:

- **Dashboard not loading**: SSH to the box, check
  `systemctl status watchmen-web`. Restart if dead.
- **Dashboard shows no UPS panels**: check
  `systemctl status apc-mqtt-bridge` AND `systemctl status apcupsd@lab1`.
  If bridge is up but panels missing, restart it.
- **UPS shows COMMLOST**: check USB cable, check
  `systemctl status apcupsd@lab1`.
- **On an LXC, the whole container is unreachable**: SSH to Proxmox
  host, `pct status <vmid>`, restart with `pct restart <vmid>`.
- **A completely fresh redeploy needed**: fresh clone, run installer.
  See README.md and HOST-SIDE-SETUP.md.

Watchmen is designed to be re-buildable from source, not a system that
requires backup restoration. Every deployment is repeatable.

---

*Last updated: 2026-07-21 by Cyrano (Claude Opus 4.6) during a live
session with Ghost.*
