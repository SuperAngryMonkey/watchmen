# windows/ — watchmen deployment for Windows 10 / 11

> *"Praemonitus praemunitus."*

This folder adds Windows as a deployment target for watchmen agents.
The rest of the stack (broker, dashboard) stays on Linux.

## Files

| File | What |
|------|------|
| [INSTALL-WINDOWS.md](INSTALL-WINDOWS.md) | Full deployment walkthrough — start here |
| `configure.ps1` | Interactive setup: broker, labels, service registration |
| `run-bridge.ps1` | Wrapper that nssm invokes to launch the Python bridge |
| `uninstall-service.ps1` | Clean removal of the Windows Service |
| `apcupsd.conf.template` | Sample apcupsd config for USB-attached APCs on Windows |

## Fast path

If you don't want to read the doc:

1. Install [apcupsd for Windows](https://sourceforge.net/projects/apcupsd/files/apcupsd%20-%20Windows/) as Administrator
2. Edit `C:\apcupsd\etc\apcupsd\apcupsd.conf` — set `UPSCABLE usb` and `UPSTYPE usb`, blank out `DEVICE`
3. `Restart-Service apcupsd`
4. Install [Python 3.11+](https://www.python.org/downloads/windows/) with "Add to PATH"
5. `pip install paho-mqtt`
6. Install [nssm](https://nssm.cc/download) — copy `nssm.exe` to `C:\Windows\System32\`
7. `git clone -b windows-deployment https://github.com/SuperAngryMonkey/watchmen.git C:\watchmen`
8. Open PowerShell as Administrator, `cd C:\watchmen\windows`, run `.\configure.ps1`
9. Answer the prompts
10. Check the dashboard

## Architecture

Windows agent runs two services:

- **apcupsd** (native Windows Service) — reads UPS via USB-HID, exposes NIS on 3551
- **watchmen-bridge** (Python via nssm) — reads NIS, publishes MQTT to your broker

Same MQTT contract as Pi / LXC agents. Same dashboard renders the data
identically. Windows is agent-only — mosquitto and the dashboard stay
on Linux.

## Limitations

- **One UPS per Windows box.** For multi-UPS, use a Pi or LXC.
- **No PowerChute needed** (or wanted). apcupsd talks direct to USB-HID.
- **Windows Sleep pauses publishing.** Disable sleep on monitoring boxes.
- **Reboots for updates cause brief gaps.** Bridge auto-starts on boot.

See INSTALL-WINDOWS.md for troubleshooting and operations details.
