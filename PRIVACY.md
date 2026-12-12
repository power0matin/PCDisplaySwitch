# Privacy notice

PCDisplaySwitch is a local Windows desktop utility. It does not include telemetry, analytics, advertising, user accounts or cloud synchronization.

## Data stored locally

The application stores settings, monitor identities, input-source calibration, display/window layout snapshots, logs, downloaded helper tools and font cache under:

`%LOCALAPPDATA%\PCDisplaySwitch`

The diagnostic log and exported monitor/DDC reports can contain display hardware IDs, monitor names, Windows usernames in file paths, process names, timestamps and command results. Review and redact these fields before sharing a diagnostic report publicly.

## Network access

On first use, PCDisplaySwitch may download:

- Dastkhat v1.220 from the official `dastyar-io/dastkhat-font` GitHub repository.
- MultiMonitorTool and ControlMyMonitor from NirSoft's official HTTPS website. A small record of the ControlMyMonitor file hash (`ControlMyMonitor.observed.json`) is stored locally for change detection.

Downloads are checked by the application before use. The application does not upload local logs or user documents to these services.

## Data removal

Normal uninstall preserves `%LOCALAPPDATA%\PCDisplaySwitch`. The explicit `-RemoveUserData` switch removes this folder, including settings, calibration, logs, downloaded tools and font cache.

## Unpacked application files

When started from `PCDisplaySwitch.exe`, the embedded application files are unpacked to `%LOCALAPPDATA%\PCDisplaySwitch\runtime` and verified against an embedded manifest; the launcher also writes a small `launcher.log` there. The runtime cache is not part of your settings and is pruned by later versions or removed with `-RemoveUserData`. On first start after upgrading from ScreenShift, settings and saved layouts are copied from `%LOCALAPPDATA%\ScreenShift` if present; the old folder is left in place.
