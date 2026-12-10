# DESIGN — watchmen

The README has the long-form version (Architecture, MQTT topic schema, Design choices). This is the short reference.

## Goal

Monitor several APC UPSs from one small box, publish their state on a stable MQTT contract, and show it on a live browser dashboard — as a lab characterization bench and as the base for site UPS monitoring.

## Architecture

```
APC UPS --USB-HID--> apcupsd@<name> (one instance per UPS, NIS on 3551, 3552, ...)
                         |
                         v  NIS protocol over TCP (native, no apcaccess subprocess)
                  apc-mqtt-bridge.py  (poll every POLL_INTERVAL s, default 30)
                         |
                         v  MQTT :1883 (localhost)
                     mosquitto  --WebSocket :9001-->  web/index.html dashboard
                                                       (served by python http.server :8080)
```

| Component | File(s) | Notes |
|---|---|---|
| apcupsd instances | `apcupsd/apcupsd-labN.conf`, `systemd/apcupsd@.service` | Template unit, `Type=simple` with `apcupsd -b` (foreground) |
| Stable device names | `udev/99-apc-ups.rules`, `scripts/pin-ups.sh`, `scripts/find-apc-serials.sh` | Each UPS pinned to a name by USB serial |
| Bridge | `bridge/apc-mqtt-bridge.py`, `systemd/apc-mqtt-bridge.service` | Python + paho-mqtt; runs as `nobody` |
| Broker | `mosquitto/websockets.conf` | Native listener on `127.0.0.1:1883`, WebSocket listener on `:9001` |
| Dashboard | `web/index.html`, `web/monkey-theme.css`, `systemd/watchmen-web.service` | Single page; Paho JS client from cdnjs; Google Fonts |
| Tooling | `install.sh`, `deploy.sh`, `scripts/characterize.sh`, `scripts/set-client.sh` | Pi installer, push-to-Pi, per-model field capture, relabel dashboard |

## MQTT contract

- `{prefix}/{name}/state` — full normalized JSON, retained.
- `{prefix}/{name}/alert` — published only on status transitions (edge-triggered).
- `{prefix}/{name}/available` — `online`/`offline`, retained; `offline` when a poll fails.
- `{prefix}/_bridge/available` — set `offline` by MQTT last-will if the bridge dies.

Prefix defaults to `ups`.

## Key decisions

- **Native NIS client** instead of `apcaccess`: no fork per UPS per poll, and the bridge doesn't need hiddev group membership.
- **Edge-triggered alerts**: one notification per outage, not one per poll.
- **Null-safe normalization**: missing fields are `null`, not absent, so consumers get one schema across APC models.
- **Separate availability topics** so "UPS on battery" and "monitoring broken" are different alert classes.
- **Dashboard config precedence**: saved settings (gear icon → `localStorage`) → query string → labels baked in at install → defaults.
- **Three deployment targets on three branches** (`main` = Raspberry Pi, `lxc-deployment`, `windows-deployment`) sharing the bridge, dashboard and MQTT schema; fixes are cherry-picked from `main`.
- **Powered USB hub recommended** to avoid enumeration-transient `COMMLOST` events.

## Known limitation in code

- README roadmap notes a `mains_v` mislabel in the bridge normalizer (picks up `MBATTCHG`).
