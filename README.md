# PCDisplaySwitch

Windows tool that switches a monitor between a **PC** (DisplayPort) and a **game console** (HDMI) with one click. It changes the monitor's input over DDC/CI and restores the Windows display layout: both monitors active, the first monitor as the Windows primary display, and the previous window positions.

The user interface is available in Persian (فارسی) and English. Other language choices remain disabled until translations are included. Full documentation: [`README_FA.md`](README_FA.md).

> **Status: Preview (v1.0.5).** The maintainer reports that Windows PowerShell 5.1 runtime validation and physical-hardware validation have been completed successfully on their own setup. The source tree does not yet include the digest-bound `windows-results.json` and hardware-result JSON required by the automated release gate, so the results are maintainer-attested rather than independently machine-verifiable by the build. This does not certify every monitor or signal path. The executable is not Authenticode-signed, and ControlMyMonitor does not have an independently verified SHA-256 pin. See [`RELEASE_CHECKLIST.md`](RELEASE_CHECKLIST.md) and [`WINDOWS_VALIDATION.md`](WINDOWS_VALIDATION.md).

## Features

- PC mode and Console mode, each with Safe and Strict behaviour.
- Whenever both monitors are active, the first monitor is the Windows primary display (Console mode intentionally keeps the second monitor primary).
- Input switching by DDC/CI (ControlMyMonitor) with read-back and visual confirmation; layout handling by NirSoft MultiMonitorTool.
- Snapshots and rollback, recovery script (`Recover-PC-Display.ps1`), tray icon, optional auto-start.

## Requirements

Windows 10 / 11, Windows PowerShell 5.1, a monitor with DDC/CI and two inputs.

## Download & Install

**Current version: 1.0.5 Preview.** Choose the Windows x64 package that fits your use case.

| Package | Download | Downloads |
| --- | --- | --- |
| Windows x64 ZIP (recommended) | [![Windows ZIP x64](https://img.shields.io/badge/Windows-ZIP%20x64-0078D4?logo=windows&logoColor=white)](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/PCDisplaySwitch-1.0.5-win-x64.zip) | [![Downloads](https://img.shields.io/github/downloads-pre/power0matin/PCDisplaySwitch/v1.0.5/PCDisplaySwitch-1.0.5-win-x64.zip?displayAssetName=false&label=Downloads&color=green)](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/PCDisplaySwitch-1.0.5-win-x64.zip) |
| Windows x64 standalone EXE | [![Windows EXE x64](https://img.shields.io/badge/Windows-EXE%20x64-0078D4?logo=windows&logoColor=white)](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/PCDisplaySwitch.exe) | [![Downloads](https://img.shields.io/github/downloads-pre/power0matin/PCDisplaySwitch/v1.0.5/PCDisplaySwitch.exe?displayAssetName=false&label=Downloads&color=green)](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/PCDisplaySwitch.exe) |

Extract the ZIP and run `Install.cmd` to install for the current Windows user, or run `PCDisplaySwitch.exe` directly for portable use. The standalone EXE can also be run directly without extracting the ZIP.

Verify downloaded files against [`SHA256SUMS.txt`](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/SHA256SUMS.txt) before running them. See the [complete v1.0.5 release](https://github.com/power0matin/PCDisplaySwitch/releases/tag/v1.0.5) for all assets and release notes.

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


## Advanced automation

The Setup page includes optional advanced settings:
- Custom global PC and Console hotkeys.
- Optional VCP 0x60 input command on Windows suspend and confirmed power-off. Logoff, restart and unclassified shutdowns are skipped using System event 1074. It does not change Windows topology or claim visual confirmation.
- Optional local HTTP API, disabled by default and bound only to `127.0.0.1`, protected by a Bearer token.

Endpoints: `GET /api/status`, `POST /api/switch/pc`, and `POST /api/switch/console`. A `202 Accepted` response means the command was queued, not completed. Keep the token out of source control and logs. The API has no CORS support and is not a security boundary against other processes running as the same Windows user.
