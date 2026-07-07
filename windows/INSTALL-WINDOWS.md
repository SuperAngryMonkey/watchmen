# Deploying watchmen on Windows 10 / 11

> *"Praemonitus praemunitus."* — forewarned is forearmed.

This branch adds Windows as a deployment target for watchmen agents.
The Windows agent reads a USB-attached APC UPS via `apcupsd` for
Windows, publishes state to your central mosquitto broker over MQTT,
and runs as a Windows Service.

The rest of the watchmen stack (broker, dashboard) still lives on Linux
(APCpi, LXC, whatever your central hub is). Windows is agent-only.

---

## What this deployment looks like

```
+-----------------------------+                     +--------------------------+
|                             |                     |                          |
|   Windows 10/11 PC          |                     |  APC-DEV LXC (or wherever |
|   ---------------------     |                     |  your mosquitto lives)   |
|   APC UPS via USB           |                     |                          |
|          |                  |                     |                          |
|          v                  |                     |                          |
|   apcupsd Windows Service   |                     |    mosquitto broker      |
|   (reads USB-HID)           |                     |                          |
|          |                  |                     |          ^               |
|          v                  |                     |          |               |
|   TCP 3551 (localhost)      |     over LAN/       |          |               |
|          |                  |    Tailscale/       |          |               |
|          v                  |    VPN              |          |               |
|   apc-mqtt-bridge.py        |=====================|==>     TCP 1883          |
|   (Windows Service via nssm)|                     |                          |
|                             |                     |                          |
+-----------------------------+                     +--------------------------+
                                                          |
                                                          v
                                                    Dashboard renders
                                                    ups/<name>/state
                                                    same as any Pi/LXC agent
```

The Windows agent is architecturally identical to a Pi or LXC agent —
it just runs the bridge on a different OS. Same MQTT topic schema, same
payload shape. Dashboard doesn't care.

---

## What you'll install

Three components, in order:

1. **apcupsd for Windows** — reads USB-HID, exposes NIS on port 3551
   - Battle-tested code (same daemon that runs on Linux)
   - Registers itself as a Windows Service automatically
   - Free, open-source, no APC-branded software required

2. **Python 3.11 or 3.12** — for the MQTT bridge
   - Standard Python.org installer, "Add to PATH"
   - `paho-mqtt` is the only dependency

3. **nssm** (Non-Sucking Service Manager) — wraps the Python bridge as a Windows Service
   - Because Windows doesn't do "run this Python script at boot" natively
   - nssm handles restart-on-crash, logging, and startup ordering

Then `watchmen-bridge` runs at boot, reads from apcupsd, publishes to
your mosquitto.

---

## Step 1 — Install apcupsd for Windows

Download the installer from SourceForge:

```
https://sourceforge.net/projects/apcupsd/files/apcupsd%20-%20Windows/
```

Get the latest `apcupsd-*-win32.exe` (works on 64-bit Windows too).
Version 3.14.14 is fine — same version we run on Linux.

Run installer as Administrator. Accept defaults:
- Install location: `C:\apcupsd`
- Service registration: yes (this is important)
- Config editor: not needed, we'll edit manually

**Verify the service registered:**

```powershell
Get-Service apcupsd
```

Should show `Status: Running`.

---

## Step 2 — Configure apcupsd

Edit `C:\apcupsd\etc\apcupsd\apcupsd.conf`. The stock config assumes
serial cable — we're using USB. Change these lines:

```ini
UPSNAME     lab1
UPSCABLE    usb
UPSTYPE     usb
DEVICE      
POLLTIME    30
LOCKFILE    C:\apcupsd\var
NETSERVER   on
NISIP       127.0.0.1
NISPORT     3551
```

`DEVICE` intentionally blank — apcupsd auto-discovers the first
USB-attached APC. If you have multiple UPSs on this Windows box (rare
but possible), pinning by device requires the Linux-style hiddev path
which doesn't apply on Windows. You'd use two separate Windows PCs, one
UPS each, or move to a Linux LXC for the multi-UPS scenario.

Save. Restart the service:

```powershell
Restart-Service apcupsd
```

Verify it's reading the UPS:

```powershell
& "C:\apcupsd\bin\apcaccess.exe" -h 127.0.0.1:3551
```

You should see model, serial, line voltage, battery, etc. If not,
check the log at `C:\apcupsd\etc\apcupsd\apcupsd.events`. Common
issues:
- USB cable not plugged in
- APC drivers not installed (Windows usually handles this
  automatically for USB-HID devices, but not always)
- Another service holding the USB device

---

## Step 3 — Install Python 3.11 or 3.12

Download the installer from python.org:

```
https://www.python.org/downloads/windows/
```

Run as Administrator. **Check "Add python.exe to PATH"** on the first
screen. Otherwise you'll fight PATH forever.

Verify:

```powershell
python --version
pip --version
```

Install the MQTT client library:

```powershell
pip install paho-mqtt
```

Version 2.x is fine, the bridge uses the v1-compatible API.

---

## Step 4 — Install nssm

Download from https://nssm.cc/download — get the latest release (2.24
is stable, prereleases have HTTP support if you need it).

Extract the zip. You want `nssm.exe` from either `win32\` or `win64\`
(match your OS). Copy `nssm.exe` to `C:\Windows\System32\` so it's
on PATH.

Verify:

```powershell
nssm version
```

Should print `NSSM 2.24-101 ...`.

---

## Step 5 — Deploy the watchmen bridge

Clone this repo (or unzip a release) somewhere sane. Recommended:

```
C:\watchmen\
```

You'll want at minimum:
- `C:\watchmen\bridge\apc-mqtt-bridge.py`  (from the repo)
- `C:\watchmen\windows\run-bridge.ps1`     (this branch)
- `C:\watchmen\windows\install-service.ps1` (this branch)

If you cloned via git:

```powershell
cd C:\
git clone -b windows-deployment https://github.com/SuperAngryMonkey/watchmen.git
```

---

## Step 6 — Configure the bridge and install as service

The setup script prompts for broker host, client/site labels, and
registers the Windows Service.

Run PowerShell as Administrator:

```powershell
cd C:\watchmen\windows
.\configure.ps1
```

It prompts for:
- **MQTT broker host** — your mosquitto's IP (e.g. `10.0.1.167` for
  APC-DEV, or a Tailscale IP for remote deployments)
- **MQTT broker port** — usually `1883`
- **UPS instance name** — the label used in MQTT topics (default `lab1`)
- **Client name** — shown in dashboard alerts (e.g. `Office`, `Pat Gallager`)
- **Site name** — location tag

The script writes `C:\watchmen\bridge\bridge-config.env`, registers the
Windows Service via nssm, and starts it.

Verify:

```powershell
Get-Service watchmen-bridge
```

Should show `Status: Running`.

Check the log:

```powershell
Get-Content C:\watchmen\bridge\bridge.log -Tail 20
```

You should see messages like:
```
[2026-05-17T15:00:00Z] connected to 10.0.1.167:1883
[2026-05-17T15:00:30Z] published ups/lab1/state (line_v=120.0, battery_pct=100)
```

---

## Step 7 — Verify at the dashboard

Open your watchmen dashboard (wherever it lives — APCpi, APC-DEV,
watchmen-hub, etc.):

```
http://10.0.1.167:8080/
```

Within 30 seconds a new panel labeled `LAB1` (or whatever you called
it) should appear. Model, serial, live line voltage, battery percent.

Smoke test: pull the UPS's mains cord. Within 5 seconds the panel
should flip to orange `ON BATTERY`. Plug back in, returns to green
`ONLINE`. Same behavior as the Linux agents.

---

## Operations and maintenance

### Restart the bridge service

```powershell
Restart-Service watchmen-bridge
```

Or via nssm's own controls:

```powershell
nssm restart watchmen-bridge
```

### Restart apcupsd itself

```powershell
Restart-Service apcupsd
```

### View recent bridge log

```powershell
Get-Content C:\watchmen\bridge\bridge.log -Tail 50
```

nssm rotates logs; recent activity is in `bridge.log`, historical in
`bridge.log.old`.

### View apcupsd events

```powershell
Get-Content 'C:\apcupsd\etc\apcupsd\apcupsd.events' -Tail 30
```

### Change broker or client labels

Re-run `configure.ps1` — it detects existing config and offers to
update it. Or edit `C:\watchmen\bridge\bridge-config.env` directly and
restart the service.

### Uninstall

```powershell
cd C:\watchmen\windows
.\uninstall-service.ps1
```

Removes the `watchmen-bridge` service. Doesn't touch apcupsd (that's
still a working UPS monitor even without watchmen).

---

## Troubleshooting

### Bridge service starts but no messages appear at broker

Check `bridge.log` first:

```powershell
Get-Content C:\watchmen\bridge\bridge.log -Tail 30
```

Common errors:
- `Connection refused` — broker host is wrong, or mosquitto isn't
  listening on the expected port
- `Name or service not known` — broker hostname doesn't resolve
- `Connection timed out` — network path blocked (firewall, VPN not
  connected, etc.)
- `Not authorized` — mosquitto requires auth; add credentials to
  the config file

### Bridge crashes on start

Check `bridge.err.log` for the Python traceback:

```powershell
Get-Content C:\watchmen\bridge\bridge.err.log
```

Most common: `ModuleNotFoundError: No module named 'paho'`. Fix:
```powershell
pip install paho-mqtt
```
Then restart the service.

### apcupsd shows "COMMLOST" or won't read UPS

- Try a different USB port
- Check Device Manager for the UPS under "Human Interface Devices"
  or "Universal Serial Bus controllers" — if it shows a yellow bang,
  Windows didn't install the driver
- Some brand-new APCs need a USB re-plug after the first apcupsd
  service start (kernel enumeration race)
- Verify APC is on: line voltage should show as `0` when unplugged
  even if apcupsd reads the device — different from "no device"

### Windows Firewall blocking outbound MQTT

Rare but possible with corporate firewall configurations:

```powershell
New-NetFirewallRule -DisplayName "watchmen MQTT out" `
    -Direction Outbound -Protocol TCP `
    -RemoteAddress 10.0.1.167 -RemotePort 1883 `
    -Action Allow
```

Adjust `RemoteAddress` and `RemotePort` to match your broker.

### Bridge and apcupsd fight each other during install

Rare, but the install order matters: **apcupsd first**, then bridge.
If you install in reverse and apcupsd's service registration fails
because port 3551 is somehow held, restart the machine and let
apcupsd claim the port first.

---

## Notes and limitations

- **Multi-UPS on one Windows box is not well supported.** apcupsd for
  Windows was designed for the "one workstation, one UPS" case. For
  monitoring multiple UPSs on one host, use a Linux Pi or LXC.

- **This deployment does not need PowerChute, PowerChute Business Edition,
  or any APC-branded software.** apcupsd talks directly to the UPS
  via USB-HID.

- **Windows Sleep/Hibernate stops the bridge.** If the machine sleeps,
  publishing pauses. nssm restarts the bridge on wake. Consider disabling
  sleep for monitoring boxes.

- **Windows automatic reboots for updates will stop the bridge briefly.**
  The service comes back on next boot. If uptime matters, configure
  Windows Update to defer restarts.

- **apcupsd doesn't support all APC models on Windows.** Older serial-only
  UPSs work, most USB models work, some newer "smart" APCs with
  proprietary protocols may not. If `apcaccess` shows model/serial but
  no data, that's the tell.
