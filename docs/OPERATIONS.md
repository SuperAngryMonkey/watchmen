# OPERATIONS — watchmen

This covers the `main` branch (Raspberry Pi target). The LXC and Windows branches have their own installers and docs. The README's "Quick start", "Operations and maintenance" and "Troubleshooting" sections hold the full command set; this is the condensed runbook.

## Locations (on an installed box)

| What | Where |
|---|---|
| apcupsd configs | `/etc/apcupsd/apcupsd-<name>.conf`, unit `apcupsd@<name>` |
| Bridge | `/usr/local/bin/apc-mqtt-bridge.py`, unit `apc-mqtt-bridge` (user `nobody`) |
| Broker config | `/etc/mosquitto/conf.d/websockets.conf` |
| Dashboard | `/var/lib/watchmen-web/index.html`, unit `watchmen-web` on `:8080` |
| udev rules | `/etc/udev/rules.d/99-apc-ups.rules` |

## Install / deploy

```bash
sudo ./install.sh                 # on a fresh Pi OS Lite: apt installs apcupsd, mosquitto, paho-mqtt; lays down units and dashboard
PI_HOST=<pi-address> ./deploy.sh  # from a workstation: scp tarball, extract, run installer, print dashboard URL
scripts/set-client.sh ...         # change dashboard client/site labels after install
scripts/pin-ups.sh                # pin each UPS to a stable name by serial
```

## Config (names only)

Bridge environment (set via `systemctl edit apc-mqtt-bridge`): `MQTT_HOST`, `MQTT_PORT`, `MQTT_USER`, `MQTT_PASS`, `MQTT_TOPIC_PREFIX`, `POLL_INTERVAL`, `UPS_HOSTS` (`name@host:port,...`). Start the override with an empty `Environment=` line so it replaces rather than merges.

## Health checks

```bash
systemctl status 'apcupsd@*' apc-mqtt-bridge mosquitto watchmen-web
mosquitto_sub -t 'ups/#' -v          # state every poll, retained availability
```

`ups/_bridge/available = offline` means the bridge is down; `ups/<name>/available = offline` means that UPS can't be polled.

## Logs

`journalctl -u apcupsd@<name>`, `journalctl -u apc-mqtt-bridge`, `journalctl -u mosquitto`.

## Routine tasks

- **Battery replaced:** update the battery date with `apctest` (stop that `apcupsd@<name>` first).
- **Remove a UPS:** stop/disable its `apcupsd@<name>` and drop it from `UPS_HOSTS`.
- **Characterize a new model:** `scripts/characterize.sh`; record which fields it populates (README section "Per-model field characterization").

## Troubleshooting (summary)

- `apcupsd@<name>` won't start: check the lockfile setting (`LOCKFILE /var/lock`, a directory) and the device path from udev.
- Dashboard "CONNECT FAILED": mosquitto not listening on 9001 or the WebSocket config not loaded.
- Bridge `ConnectionRefusedError` for some UPSs: their apcupsd instances aren't running.
- Stale panel: check `available` for that UPS and the bridge log.

## Backups

No state beyond config files; the dashboard keeps only in-browser history. Back up `/etc/apcupsd/`, the bridge override and the udev rules if a box must be rebuilt identically.
