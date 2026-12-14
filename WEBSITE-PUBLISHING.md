# Website publishing checklist — PCDisplaySwitch 1.0.5 Preview

The release channel is recorded in `RELEASE_MANIFEST.json` (next to the archives) and `BUILD_MANIFEST.json`. Publish the channel exactly as recorded; do not describe a Preview or Release Candidate as Stable.

## Listing

- Product: PCDisplaySwitch
- Version: 1.0.5 (Preview; publish as a GitHub Pre-release, not Stable)
- Publisher/maintainer: Matin Shahabadi. Describe the publisher as verified only if `RELEASE_MANIFEST.json` shows `signing.status: signed-verified`.
- Platform: Windows 10/11 x64
- Runtime: PCDisplaySwitch.exe (embeds the application, runs it with Windows PowerShell 5.1 + WPF)
- Download: `PCDisplaySwitch-1.0.5-win-x64.zip` (contains `PCDisplaySwitch.exe`, `Install.cmd`, `Uninstall.cmd`, documentation and `SHA256SUMS.txt`)
- Source package: `PCDisplaySwitch-1.0.5-source.zip`
- Project license: MIT for PCDisplaySwitch source code and the seven owner-created artwork files. Dastkhat, NirSoft utilities and Microsoft components retain their own applicable terms; see `LICENSE`, `LICENSE-STATUS.md` and `THIRD_PARTY_NOTICES.md`.
- Website: https://matinshahabadi.ir/
- Maintainer profile: https://github.com/power0matin

## Before you publish

Work through `RELEASE_CHECKLIST.md` and `WINDOWS_VALIDATION.md`. Remaining technical gates: Windows runtime validation, hardware acceptance, Authenticode signing and the ControlMyMonitor integrity pin. Project licensing and the seven artwork ownership records are confirmed.

## Product limits to disclose

- Two physical displays: one input-switchable display and one Windows desktop display.
- Input switching needs DDC/CI and VCP `0x60`; some displays, docks, adapters, KVMs, cables or graphics drivers do not expose it.
- The executable is not Authenticode-signed unless the manifest says otherwise; Windows may show a SmartScreen warning.
- Do not claim universal monitor compatibility or hardware certification.
- PlayStation is a trademark of Sony Interactive Entertainment; PCDisplaySwitch is not affiliated with or endorsed by any console maker.

## Distribution integrity

- Host the ZIP files over HTTPS and publish `SHA256SUMS.txt` next to them.
- Do not alter a ZIP after publishing its SHA-256.
- Publish only the exact package whose hashes match `RELEASE_MANIFEST.json`.
