# Changelog

## v0.3.1-lxc — 2026-07-21 — Stable UPS-to-lab pinning by serial

Multi-UPS LXC deployments were vulnerable to a subtle bug: `/dev/usb/hiddev0`
and `/dev/usb/hiddev1` are assigned in USB enumeration order, which is NOT
stable across replugs, reboots, or power cycles. A config that pinned lab1 to
`/dev/usb/hiddev0` would silently start reading a different UPS after any USB
re-enumeration event, scrambling the lab-to-serial mapping.

Caught in the field: a two-UPS deployment where lab1 and lab2 swapped physical
UPSs after a container restart. Values kept flowing so nothing crashed, but the
UPS identity behind each lab label changed — dashboards showed correct data
against the wrong lab number.

### What's new

- `scripts/pin-ups.sh` installed as `watchmen-pin-ups` — helper that reads
  the live (serial → hiddev) mapping via apcaccess and writes a persistent
  map at `/var/lib/watchmen/ups-pinning.map`. On subsequent runs, it detects
  when a serial has landed on a different hiddev than it "should" and updates
  DEVICE lines in `/etc/apcupsd/apcupsd-labN.conf` to re-pin correctly.
- `install-lxc.sh` and `install.sh` now install the helper as
  `/usr/local/bin/watchmen-pin-ups`
- Install epilog mentions the helper for multi-UPS deployments

### Usage

Run once after a working multi-UPS deployment, then re-run whenever the
mapping seems off:

```bash
sudo watchmen-pin-ups              # detect and pin
sudo watchmen-pin-ups --show       # show saved mapping
sudo watchmen-pin-ups --reset      # forget mapping (next run redetects)
```

The first run saves whatever the current mapping is as the baseline. Later
runs reconcile against that baseline and rewrite DEVICE lines only when a
UPS has physically shifted.

### Backward compatibility

Single-UPS deployments don't need this — `apcupsd@lab1` will auto-discover
the only UPS, no matter which hiddev it lands on. Existing deployments keep
working; the fix is opt-in via running `watchmen-pin-ups`.

### What this does NOT do

- **Doesn't create udev symlinks** — a "proper" fix would be host-side udev
  rules that create `/dev/ups-labN-hid` symlinks by serial, bind-mounted into
  the container. That's a bigger refactor of the LXC passthrough model.
  This helper is the pragmatic fix — accepts hiddev instability, re-pins on
  demand.
- **Doesn't prevent the initial ambiguity** — if you unplug two UPSs and
  plug them back in the wrong order, the helper re-pins correctly, but
  there's no way to know the "right" order without running it.

## v0.3.0-lxc — 2026-04-30 — LXC deployment variant

Added unprivileged Proxmox LXC deployment as a parallel target to the
Raspberry Pi installation. Same code, same MQTT contract, same dashboard;
different deployment surface.

### What's new

- `install-lxc.sh` — container-side install, parallel to `install.sh` for Pi
- `deploy-lxc.sh` — laptop-side deploy that uses `pct push` / `pct exec`
  rather than direct SSH to the container
- `HOST-SIDE-SETUP.md` — Proxmox-host configuration walkthrough:
  udev rule for device ownership in mapped UID range, `lxc.cgroup2.devices.allow`
  rules, `lxc.mount.entry` lines for hiddev nodes
- `udev/` renamed to `udev-host-side/` to clarify the rule belongs on the
  host, not inside the container

### Why unprivileged LXC

Defense in depth. A container compromise in privileged mode means root on
the host; unprivileged means uid 100000 with no host privileges. The
container-side install is identical regardless — only the host-side USB
passthrough needs adjustment. One-time setup per Proxmox host, covers all
current and future APC UPSs.

### Branch strategy

This is on the `lxc-deployment` branch, branched from `main` at v0.2.1.
The Pi `install.sh` / `deploy.sh` / `udev/` paths are preserved unchanged
for users still deploying to Raspberry Pis. Once the LXC variant is
field-tested against a real Proxmox UPS deployment, the branches can
either be merged (with platform detection in a single installer) or kept
separate as parallel deployment targets.

## v0.2.4 — 2026-05-17 — Surface NOBATT / REPLACEBATT / OVERLOAD

The dashboard was silently dropping critical status modifiers. A UPS
reporting `ONLINE NOBATT` was being rendered as a healthy green "ONLINE"
badge, hiding that it will not provide backup power when mains fails.

Status badge priority now puts NOBATT, REPLACEBATT, and OVERLOAD ahead of
the bare ONLINE check, all rendered with red badges. Fleet summary updated
to count these as alerts.

New simulator commands: `sim labN nobatt`, `sim labN replacebatt`,
`sim labN overload` for testing without unplugging hardware.

See main branch CHANGELOG for full rationale.

## v0.2.3 — 2026-05-02 — Config page (gear icon)

A gear icon in the dashboard header now opens a config modal where you can
edit settings without SSHing in or running watchmen-set-client.

### What's new

- Gear icon top-right of header, next to the clock
- Modal with form fields for client name, site, MQTT broker host/port,
  topic prefix, and stale threshold
- Settings persist in browser localStorage (`watchmen.config.v1`)
- Reset button clears everything back to install-time defaults
- Save reloads the page so broker/topic changes take effect cleanly

### Resolution order

Settings now resolve through four layers (highest priority first):

1. localStorage (saved via gear icon)
2. Query string (`?broker=`, `?client=` etc.)
3. HTML install-time values (`__CLIENT_NAME__` replaced by install)
4. Hardcoded defaults

Each layer is independent — you can override per-visit via query string
without touching localStorage, or per-browser via gear icon without
touching the installed HTML.

### Why localStorage

v1 shape: per-browser state, no backend, no auth, no new service. The
watchmen-web HTTP server stays a static-file server. When you eventually
need fleet-wide shared settings, the storage layer swaps to a server-side
JSON file or MQTT retained topic; the UI doesn't change.

## v0.2.2 — 2026-05-02 — Client and site labels in dashboard header

When you start deploying watchmen to multiple sites, looking at "WATCHMEN"
on every dashboard tells you nothing about *which* deployment you're looking
at. This release adds configurable client and site labels in the header.

### What's new

- Dashboard header now shows `WATCHMEN // Power Monitor // <client name>`
  with the site/location underneath, replacing the generic "APC UPS Fleet //
  Lab" placeholder
- Browser tab title updates to `WATCHMEN // <client name>` so you can find
  the right tab when juggling multiple deployments
- Three ways to set the labels:
  1. **Interactive prompt during `./install.sh`** or `./install-lxc.sh` —
     the installer asks for client and site names and bakes them in
  2. **Environment variables during install** — set `WATCHMEN_CLIENT` and
     `WATCHMEN_SITE` for non-interactive deploys
  3. **Query string** at view time — `?client=Acme&site=Rack%202` overrides
     for one-off testing
- New helper script `watchmen-set-client` lets you change labels on a
  deployed dashboard without reinstalling:
  ```
  sudo watchmen-set-client "Pat Gallager" "Surfside 6H"
  ```

### Why this matters

Visual identification of deployment context is the difference between
"which dashboard is this?" and "this is clearly Acme's." When you eventually
have five customers and your own house all running watchmen, the header
label is the first thing your eye lands on.

### Backward compatibility

Existing deployments keep working unchanged — the JS gracefully handles the
case where the placeholders weren't substituted (falls back to "APC UPS
Fleet" and `location.hostname`).

## v0.2.1 — 2026-04-25 — Renamed to `watchmen`

Rebranded from `gorilla-power` to `watchmen`. Functionally identical to v0.2.0;
just a name change.

### What changed

- Repo name: `gorilla-power` → `watchmen`
- Dashboard wordmark: `GORILLA` → `WATCHMEN`
- Web service: `gorilla-web.service` → `watchmen-web.service`
- Install path: `/var/lib/gorilla-web/` → `/var/lib/watchmen-web/`
- Browser tab title and JS client ID updated to match

### Migrating an existing v0.2.0 deployment

For Pis already running the old service names:

```bash
# Stop and disable the old service
sudo systemctl disable --now gorilla-web

# Re-run the installer (idempotent, drops in new units and paths)
sudo ./install.sh

# Enable the renamed service
sudo systemctl enable --now watchmen-web

# Optional cleanup of the old install dir
sudo rm -rf /var/lib/gorilla-web /etc/systemd/system/gorilla-web.service
sudo systemctl daemon-reload
```

The `apc-mqtt-bridge` and `apcupsd@labN` services are unchanged.

## v0.2.0 — 2026-04-25 — First successful field deployment

First end-to-end working deployment on APCpi (Raspberry Pi 3B, Pi OS Lite Bookworm)
talking to a Back-UPS XS 1500G via USB-HID. Live data flowing from UPS through
apcupsd → MQTT → WebSocket → browser dashboard.

### Bugs fixed during deployment

- **install.sh path resolution.** `HERE="$(dirname "$0")/.."` resolved to one
  directory above the project root, breaking every `install -m` call.
  Fixed: `HERE="$(dirname "$0")"`.
- **apcupsd config v1.1 magic line.** apcupsd 3.14.14 emits a warning when
  the first line of a config file isn't `## apcupsd.conf v1.1 ##`. Now baked
  into all `apcupsd-labN.conf` files.
- **LOCKFILE path.** Was set to `/var/lock/apcupsd-labN` which apcupsd
  interpreted as a directory and then failed to write inside. Changed to
  `/var/lock` (apcupsd creates `LCK..apcupsd-labN` inside it).
- **systemd unit Type.** `Type=forking` with `PIDFile=` had timing issues —
  apcupsd would fork, exit cleanly, but systemd couldn't find the PID file
  before its timeout. Switched to `Type=simple` with `apcupsd -b` (foreground
  flag). Robust on all tested kernels.
- **Bridge default targets.** Originally polled all four lab instances by
  default, generating `Connection refused` errors for slots that don't have
  a UPS. Now defaults to `lab1` only; users add more via `systemctl edit`.
- **Conflicts directive on @ unit.** Default `apcupsd.service` (the
  Debian-package single-UPS unit) needs a hard conflict with the @ instances
  to prevent it from being unmasked or auto-started during package upgrades.

### Deployment tested against

- Raspberry Pi 3B with Pi OS Lite Bookworm, kernel 6.x
- apcupsd 3.14.14 (Debian Trixie package)
- mosquitto 2.0.21
- python3-paho-mqtt 2.1.0
- Back-UPS XS 1500G (FW 866.L8.D, USB FW L8, USB-HID via 940-0127B cable)

### Fields confirmed populated by Back-UPS XS 1500G

`MODEL`, `SERIALNO`, `FIRMWARE`, `STATUS`, `LINEV`, `LOADPCT`, `BCHARGE`,
`TIMELEFT`, `BATTV`, `NOMINV`, `NOMBATTV`, `NOMPOWER`, `LOTRANS`, `HITRANS`,
`SENSE`, `MBATTCHG`, `MINTIMEL`, `MAXTIME`, `LASTXFER`, `NUMXFERS`, `TONBATT`,
`CUMONBATT`, `XOFFBATT`, `SELFTEST`, `STATFLAG`, `BATTDATE`, `ALARMDEL`.

Better field coverage than predicted — `NOMPOWER` and `BATTV` both present.

### Known minor issues

- `apc-mqtt-bridge.service` runs as `nobody` user — systemd warns
  "Special user nobody configured, this is not safe!" Functional but should
  be moved to a dedicated `watchmen` system user in v0.3.

### Next steps tracked

- Phase 2: RS-232 / GPIO UART support
- Phase 3: ChirpStack MQTT broker integration over Tailscale
- Phase 4: RAK4631 + LoRaWAN node variant
- Phase 5: SQLite history logger for 24h sparkline backfill

## v0.1.0 — 2026-04-23 — Initial drop

Initial project scaffold:
- 4x apcupsd instances per Pi (NIS ports 3551-3554)
- Python MQTT bridge (native NIS protocol, no apcaccess subprocess)
- Mosquitto with WebSocket listener on 9001
- WATCHMEN dashboard (Monkey Theme, single-page HTML)
- udev rules for serial-pinning UPSs
- find-apc-serials and characterize.sh helper scripts
- One-shot install.sh and remote deploy.sh
