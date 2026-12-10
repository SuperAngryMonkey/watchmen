# SECURITY — watchmen

Public repository. Site-specific details (addresses, serials, hostnames) are kept out of git; `HANDOFF.md`, `CLAUDE.md` and `STATE.md` are gitignored for that reason.

## Data

UPS telemetry only: status, load, battery, runtime, model/serial fields, events. No personal data.

## Auth model (defaults)

- **MQTT:** anonymous. The native listener binds to `127.0.0.1:1883`; the WebSocket listener on `:9001` listens on all interfaces. The config documents turning on `allow_anonymous false` with a mosquitto password file before deploying anywhere but a trusted lab LAN.
- **Dashboard:** unauthenticated static page from `python3 -m http.server 8080 --bind 0.0.0.0`.
- Anyone who can reach port 9001 can read all UPS topics and, with anonymous access, publish to them (including spoofed `state`/`alert` messages).

## Secrets

None in the repo. If broker auth is enabled: `MQTT_USER` / `MQTT_PASS` in the bridge's systemd override, and the mosquitto password file on the box (created with `mosquitto_passwd`, see README). The dashboard takes credentials from the query string (`?user=...&pass=...`) or saved settings in `localStorage`, so they end up in browser history / storage on the viewing machine.

## Hardening already in place

- Bridge and dashboard run as `nobody`; the bridge talks NIS over TCP, so it needs no hiddev group membership.
- Native MQTT is localhost-only.

## Exposure surface and third parties

- Ports 8080 (dashboard) and 9001 (MQTT over WebSocket) on the LAN.
- apcupsd NIS ports (3551+) per instance.
- The dashboard loads the Paho MQTT client from cdnjs and fonts from Google Fonts.

## Known gaps (also on the README roadmap)

- No TLS or auth on Mosquitto by default.
- No auth layer in front of the dashboard (reverse proxy or Tailscale Serve planned).
- Bridge runs as `nobody` rather than a dedicated `watchmen` system user.
