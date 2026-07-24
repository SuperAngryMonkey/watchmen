# CLAUDE.md — watchmen operating notes for future sessions

This file exists so future Claude sessions (or Claude Code / Cyrano
opening this repo) can get up to speed on watchmen in about 60 seconds
of context.

**Read HANDOFF.md first for the human-facing overview.** This file is
about how to work on the code, not what the code is.

---

## Immediate context

- User: Ghost (James Smith, President of 800 Pound Gorilla Inc.)
- Voice/style: Direct, no hedging. Assume high technical competence.
  Ghost knows Proxmox, LoRaWAN, Linux, Windows, embedded. Do not
  over-explain fundamentals. Voice-of-Ghost preserved in commit messages,
  README, dashboard tooling — this is a personal-product codebase, not
  enterprise.
- Style: Occasional epigraphs at the top of docs (see the watchmen
  README's `Quis custodiet ipsos custodes?`). Ghost likes them.
  Match the quote to the actual problem domain — never generic
  motivational filler.

---

## Repo layout

```
main                → Raspberry Pi target      (installer: install.sh)
lxc-deployment      → Proxmox unprivileged LXC (installer: install-lxc.sh)
windows-deployment  → Windows 10/11             (installer: configure.ps1)
```

The three branches share:

- `bridge/apc-mqtt-bridge.py` — Python NIS-to-MQTT bridge (unchanged
  across all three targets)
- `apcupsd/apcupsd-lab*.conf` — apcupsd config per instance
- `systemd/*.service` — systemd units (Pi and LXC only; Windows uses nssm)
- `web/index.html` + `web/monkey-theme.css` — dashboard (single-page,
  vanilla JS + Paho MQTT, no framework)
- `mosquitto/websockets.conf` — WebSocket listener config
- `scripts/find-apc-serials.sh` — helper to discover connected UPSs
- `scripts/characterize.sh` — dumps full HID descriptor + status for
  per-model characterization library
- `scripts/set-client.sh` — updates dashboard client/site labels
  in place without reinstall
- `scripts/pin-ups.sh` — pin UPSs to lab* labels by serial (multi-UPS
  deployments)

Deviations per branch:

- `lxc-deployment` adds `install-lxc.sh`, `deploy-lxc.sh`,
  `HOST-SIDE-SETUP.md`, and renames `udev/` to `udev-host-side/`
  (rule lives on host, not container)
- `windows-deployment` adds `windows/` folder with PowerShell scripts
  and INSTALL-WINDOWS.md

---

## Design invariants

These are load-bearing. Don't casually violate them.

1. **Topic schema**: `ups/<name>/state` (retained JSON, every poll),
   `ups/<name>/alert` (JSON, edge-triggered on STATUS transitions),
   `ups/<name>/error` (text, on poll failure), `ups/<name>/available`
   (LWT: online/offline), `ups/_bridge/available` (bridge process LWT).

2. **Bridge alerts are edge-triggered.** One alert per STATUS
   transition, NOT per poll cycle while the condition persists.
   Downstream Twilio / PagerDuty / etc. must not get spammed.

3. **Null-safe fields.** Bridge normalizer returns `null` for fields a
   particular APC model doesn't populate, not missing keys. Schema is
   stable across the fleet.

4. **Dashboard uses only Monkey Theme tokens.** No hardcoded colors
   in `web/index.html`. Colors live in `monkey-theme.css` as CSS
   variables (`--acc`, `--acc2`, `--danger`, `--txt`, `--txt2`, etc.).
   Re-theming = editing tokens, no JS changes.

5. **Config resolution order** in the dashboard (highest priority
   first): localStorage (gear icon saved) → query string → HTML
   install-time values (`__CLIENT_NAME__` sed-replaced by installer)
   → hardcoded defaults.

6. **Status badge priority** (highest priority first — surface the
   loudest failure): COMMLOST → LOWBATT → NOBATT → REPLACEBATT →
   OVERLOAD → ONBATT → ONLINE. The `if/else if` chain in
   `web/index.html` matters — reordering hides real conditions.

7. **`LOCKFILE /var/lock`** in apcupsd configs. `/var/lock` is tmpfs
   and always exists on boot. Per-instance subdirectories
   (`/var/lock/apcupsd-labN`) disappear on container restart and
   crash apcupsd. Been there.

---

## The bug I found by accident and don't want to fix again

**hiddev enumeration order is not stable.** `/dev/usb/hiddev0` and
`/dev/usb/hiddev1` are assigned in USB enumeration order, which can
change across replugs, reboots, or power cycles. Multi-UPS deployments
would silently swap which physical UPS was behind which lab* label.
Fixed with `watchmen-pin-ups` (v0.2.5 / v0.3.1-lxc) — see script for
how it works.

If Ghost mentions "the UPSs swapped" or "wrong serial on the wrong
lab", this is what he means. Run:
```bash
sudo watchmen-pin-ups          # detect and pin
sudo watchmen-pin-ups --show   # show saved mapping
sudo watchmen-pin-ups --reset  # forget mapping
```

---

## Deployed systems (as of 2026-07-21)

Full details in HANDOFF.md. Cheat-sheet:

| Host | LAN | Tailscale | Status |
|---|---|---|---|
| APCpi (Pi 3, main branch) | 10.0.1.178 | 100.96.124.7 | being retired |
| electro (LXC 110 on prox @ 10.0.0.5) | 10.0.0.24 | 100.74.226.74 | verify state |
| APC-DEV (LXC 200 on proxlab @ 10.0.1.9) | 10.0.1.167 | 100.127.93.24 | live, 2 UPSs |

APC-DEV bridges outbound to hermes (`100.102.40.12:1883`, EMQX
open-source, publish-only user `watchmen-bridge`). Mirrored topics land
on `fleet/watchmen/#`.

---

## Working on the code

### Local dev setup

Clone, checkout branch. There's no build step, no dependencies to
install for editing. The dashboard is served as a static file by
Python's `http.server`. The bridge is a standalone Python script with
`paho-mqtt` as the only external dep.

### Testing

**No unit tests.** This is deliberate. Everything is small, everything
is field-tested against real hardware. The test rig IS the deployment.

To test a dashboard change without a full reinstall:
```bash
scp web/index.html root@100.127.93.24:/var/lib/watchmen-web/index.html
```
Refresh browser.

To test a bridge change:
```bash
scp bridge/apc-mqtt-bridge.py root@100.127.93.24:/usr/local/bin/
ssh root@100.127.93.24 systemctl restart apc-mqtt-bridge
```

The dashboard event log and `journalctl -u apc-mqtt-bridge -f` are your
debugging tools.

### Commit style

- Reference the field condition that motivated the fix. Ghost values
  "why" over "what."
- Real user-facing changes get a tag and a CHANGELOG entry. Refactors
  and doc updates don't.
- Never commit secrets. Bridge configs go in systemd env override
  files, not the repo.

### Branch discipline

- Each deployment target lives on its own branch.
- Shared bug fixes get committed to `main` first, then cherry-picked to
  `lxc-deployment` and `windows-deployment`.
- CHANGELOG entries are branch-specific (each branch has its own
  version numbering: main uses v0.2.x, lxc uses v0.3.x, windows uses
  v0.4.x). This is intentional.

---

## Communication style with Ghost

- Directness over hedging. State what you're going to do, do it.
- One pushback per point, then move on. Don't lecture.
- Logic and frameworks over empathetic filler. He doesn't want
  "I understand this is frustrating"; he wants the diagnosis.
- Commands one at a time when things are going wrong, not paragraphs
  of preamble.
- Explicit "here's what I did / here's what didn't work" summaries
  after tool sequences. Ghost checks work.
- Fictional / dramatic framing OK ("that's the smoking gun") when it
  actually clarifies. Empty theater is not.
- When Ghost says "STOP" or curses, that's a signal to reduce
  friction, not add more. Simpler path, fewer steps.

---

## Things Ghost cares about

- **Real hardware, real bugs.** Bugs caught in the field are worth
  more than hypothetical improvements. See v0.2.4 (NOBATT fix caught
  by an actual dead battery).
- **Repeatability.** Every deployment must be re-buildable from the
  repo. No "please backup this SD card" workflows.
- **No proprietary bloatware.** No PowerChute, no APC-branded
  software. apcupsd (open source, battle-tested) is the trust anchor.
- **Epigraphs on docs when they fit the problem domain.** Not filler.
- **Multi-target deployment.** Pi, LXC, Windows — same MQTT contract,
  same dashboard. Not lock-in to any one OS.
- **The dashboard should surface what's actually wrong.** A UPS
  reporting NOBATT is broadcasting its own uselessness — that's a
  red badge, loud, not hidden behind "ONLINE."

---

## Things to avoid

- Do not add hardcoded colors to the dashboard.
- Do not skip CHANGELOG entries for user-facing changes.
- Do not change the MQTT topic schema without deep thought.
- Do not add auth/complexity for imagined future customer scenarios
  without Ghost's explicit go-ahead.
- Do not proactively rename things.
- Do not push directly to `main` without a proper commit + tag when
  the change is user-facing.
- Do not assume any specific UPS model. The APC lineup is broad; the
  characterization library at `scripts/characterize.sh` is the way
  we learn per-model quirks over time.

---

*Last updated: 2026-07-21 during a live session with Ghost.
Voice-of-Ghost preserved throughout.*
