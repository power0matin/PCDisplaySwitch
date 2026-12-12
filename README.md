# PCDisplaySwitch

Windows tool that switches a monitor between a **PC** (DisplayPort) and a **game console** (HDMI) with one click. It changes the monitor's input over DDC/CI and restores the Windows display layout: both monitors active, the first monitor as the Windows primary display, and the previous window positions.

The user interface is in Persian (فارسی). Full documentation: [`README_FA.md`](README_FA.md).

> **Status: Preview / GitHub pre-release.** Windows PowerShell 5.1 runtime validation and physical hardware validation are not complete. The executable is not Authenticode-signed, and ControlMyMonitor does not have an independently verified SHA-256 pin. See [`RELEASE_CHECKLIST.md`](RELEASE_CHECKLIST.md) and [`WINDOWS_VALIDATION.md`](WINDOWS_VALIDATION.md).

## Features

- PC mode and Console mode, each with Safe and Strict behaviour.
- Whenever both monitors are active, the first monitor is the Windows primary display (Console mode intentionally keeps the second monitor primary).
- Input switching by DDC/CI (ControlMyMonitor) with read-back and visual confirmation; layout handling by NirSoft MultiMonitorTool.
- Snapshots and rollback, recovery script (`Recover-PC-Display.ps1`), tray icon, optional auto-start.

## Requirements

Windows 10 / 11, Windows PowerShell 5.1, a monitor with DDC/CI and two inputs.

## Install

Download the `PCDisplaySwitch-1.0.4-win-x64.zip` Preview pre-release from the **Releases** page, extract it and run `Install.cmd` (or run `PCDisplaySwitch.exe` directly). Check the download against `SHA256SUMS.txt`.

## Build from source

Needs Python 3, Mono (`mcs` and the 4.5 reference assemblies) and PowerShell 7 (`pwsh`). On Ubuntu:

```bash
sudo apt-get install -y mono-devel libmono-system-windows-forms4.0-cil libmono-system-io-compression4.0-cil libmono-system-drawing4.0-cil
# Install PowerShell 7 separately and make sure `pwsh` is on PATH.
PCDS_OUT=dist python3 build/build_release.py --channel preview
```

The build runs the static test suites and writes `PCDisplaySwitch.exe`, the `win-x64` and `source` archives, `SHA256SUMS.txt` and `RELEASE_MANIFEST.json` to `dist/`. The release channel (Preview / Release Candidate / Stable) is computed from the evidence supplied; see [`RELEASE_CHECKLIST.md`](RELEASE_CHECKLIST.md). Optional Authenticode signing is configured with `PCDS_SIGNING_CERT_PATH`, `PCDS_SIGNING_CERT_PASSWORD` and `PCDS_SIGNTOOL_PATH`.

## Privacy and security

See [`PRIVACY.md`](PRIVACY.md) and [`SECURITY.md`](SECURITY.md). Third-party components and fonts: [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md), [`OFL.txt`](OFL.txt).

## License

The project source code and the seven owner-created artwork files listed in [`ARTWORK-RIGHTS.md`](ARTWORK-RIGHTS.md) are licensed under the MIT License; see [`LICENSE`](LICENSE) and [`LICENSE-STATUS.md`](LICENSE-STATUS.md). Dastkhat and other third-party components retain their own applicable licenses and terms; see [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

PlayStation is a trademark of Sony Interactive Entertainment. PCDisplaySwitch is not affiliated with or endorsed by any console maker.
