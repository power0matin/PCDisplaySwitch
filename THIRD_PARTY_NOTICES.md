# Third-party notices

## Dastkhat font

- Project: Dastkhat, published by Dastyar.
- Release used: v1.220.
- Source: https://github.com/dastyar-io/dastkhat-font
- License: SIL Open Font License 1.1 (OFL-1.1).
- Original copyright attribution retained in the bundled license: Copyright 2015 The Vazirmatn Project Authors and Copyright 2026 The Dastkhat Project Authors.
- `assets/fonts/Dastkhat-Regular.ttf` and `assets/fonts/Dastkhat-Bold.ttf` are bundled from release v1.220 and copied to the per-user cache on first start. If a bundled file fails its integrity check, the application can still download the Regular face from the official repository.
- The full OFL text is included in `OFL.txt`. Dastkhat is derived from Vazirmatn; the upstream font project provides additional source and attribution information.

## NirSoft utilities

- MultiMonitorTool: https://www.nirsoft.net/utils/multi_monitor_tool.html (pinned size and SHA-256 in `PCDisplaySwitch.ps1`).
- ControlMyMonitor: https://www.nirsoft.net/utils/control_my_monitor.html. Official page checked for this release: version 1.43. **UNPINNED**: no independently verified SHA-256 is pinned; see `SECURITY.md` and `RELEASE_CHECKLIST.md`. Recorded-hash change detection is not a substitute for a verified pin.
- Both utilities are downloaded by the user's computer directly from NirSoft's official HTTPS site when required. Their binaries are not embedded in, modified by, or re-hosted inside this package, and this project does not redistribute them.
- NirSoft's published terms for ControlMyMonitor describe it as freeware that may be distributed free of charge, not sold or distributed as part of a commercial product, and, if distributed, only with all files unmodified. NirSoft's own terms apply; this notice makes no legal determination about any other use.

## Microsoft Windows components

- The application uses Windows PowerShell 5.1, WPF, WinForms, Windows display APIs and .NET Framework components available on supported Windows installations.
- These components are not bundled in this package; Microsoft platform terms apply.

## PCDisplaySwitch source code and artwork

- The PCDisplaySwitch source code and the seven owner-created artwork files listed in `ARTWORK-RIGHTS.md` are licensed under the MIT License. Copyright (c) 2026 Matin Shahabadi. See `LICENSE` for the complete terms.
- The seven covered artwork files are `assets/workspace-hero.jpg`, `assets/pc-mode.png`, `assets/console-mode.png`, `assets/logo.png`, `assets/logo-symbol.png`, `assets/logo.svg`, and `assets/pcdisplayswitch.ico`.
- The Dastkhat font files are expressly excluded from this MIT grant and remain under OFL-1.1. NirSoft utilities and Microsoft components likewise retain their own applicable terms. The project MIT License does not override third-party licenses.
- The project owner confirmed that no official PlayStation logo was used in the three project images. PlayStation is a trademark of Sony Interactive Entertainment; PCDisplaySwitch is not affiliated with or endorsed by any console maker.

## Build tooling

- `PCDisplaySwitch.exe` is compiled from `launcher/PCDisplaySwitch.Launcher.cs` and `launcher/PayloadIntegrity.cs` for .NET Framework 4.x using the Mono C# compiler. The launcher contains no third-party code.

## Flag images
`assets/flags/*.png` are rendered from flag-icons (MIT, (c) Panayiotis Lipiridis), https://github.com/lipis/flag-icons
