# Windows validation guide

Target: Windows 10/11 x64 with Windows PowerShell 5.1. No other Windows version, edition, language pack or PowerShell host is claimed to work until it has been tested and the result recorded.

The maintainers' build environment is Linux and cannot execute Windows PowerShell 5.1, WPF or physical monitor checks. The maintainer has separately reported successful completion of the Windows runtime and real-hardware validation for the published v1.0.5 build.

## Maintainer-reported validation — 2026-12-19

- Windows runtime validation: **PASS (maintainer-reported)**.
- The exact PowerShell edition/version used for the manual validation has not been recorded in this repository.
- Physical hardware acceptance on the maintainer's own PC/monitor setup: **PASS (maintainer-reported)**.
- Scope: the tested setup only; this is not a certification of every monitor, GPU driver, firmware, adapter, dock or cable path.
- Evidence limitation: the raw `windows-results.json`, completed hardware-results JSON and exact `package_digest` have not been committed to this source tree. Until those files are attached to the exact tested package digest, `build/build_release.py` cannot independently promote the automated Windows and hardware gates to PASS.

The checklist below remains the repeatable test procedure and evidence template. A maintainer-reported result must not be confused with an automated, digest-bound build result.

## 1. Automated Windows runtime run

1. Extract the release ZIP, run `Install.cmd` (per-user, no administrator rights).
2. In a Windows PowerShell 5.1 window:

```
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\PCDisplaySwitch\Test-PCDisplaySwitch.ps1" -ResultsPath "$env:USERPROFILE\Desktop\windows-results.json"
```

3. Expected: `FAIL: 0` and `SKIP: 0`. Any skip means something was not executed, and the evidence is rejected by the build.
4. Keep the console output and `windows-results.json`. The build accepts the file only if it came from Windows PowerShell 5.1, in Package mode, for the same source digest, with no failures or skips.

## 2. Installation and upgrade checklist

- [ ] Clean user: `Install.cmd` creates `%LOCALAPPDATA%\Programs\PCDisplaySwitch` and the Start Menu shortcuts; no UAC prompt.
- [ ] `installed.json` shows the same version and channel as `BUILD_MANIFEST.json`.
- [ ] Install over a running copy is refused with a clear message.
- [ ] Upgrade from 1.0.2: settings and calibration still present; old files replaced; no `.previous`/`.staging` folders left.
- [ ] Simulated failed upgrade (lock a file in the install folder): the previous installation still starts.
- [ ] Put an unrelated file in `Start Menu\Programs\PCDisplaySwitch`, uninstall: the file and folder remain, shortcuts are removed.
- [ ] Normal uninstall keeps `%LOCALAPPDATA%\PCDisplaySwitch\settings.json`; `Uninstall.cmd` plus `-RemoveUserData` removes it only when requested.
- [ ] After uninstall no `PCDisplaySwitch-uninstall-*.exe` remains in `%TEMP%` (allow a few seconds).
- [ ] `PCDisplaySwitch.exe --verify-runtime` exits 0; corrupt a file under `%LOCALAPPDATA%\PCDisplaySwitch\runtime\<tag>` and run it again: the runtime is rebuilt and exits 0.

## 3. Application checklist

- [ ] UI starts (WPF loads), Persian text is right-aligned, English left-aligned, at 100/125/150/200% DPI.
- [ ] System Tray icon, menu, minimize-to-tray, exit.
- [ ] Hotkeys (Ctrl+Alt+P / Ctrl+Alt+5 as documented).
- [ ] Single instance: a second launch activates the first.
- [ ] Settings and calibration persist across restart.
- [ ] Start with Windows shortcut created and removed correctly.

## 4. Hardware acceptance checklist

Record the monitor model, GPU and driver, cable type, adapter/dock/KVM if any.

- [ ] `ddc-detection`: DDC/CI detected, VCP 0x60 readable.
- [ ] `input-dp`, `input-hdmi`: each input switches to the matching source and visual confirmation succeeds.
- [ ] `safe-mode`, `strict-mode`: topology behaves as documented; Strict only after PC layout saved.
- [ ] `snapshot-recovery`: snapshot is taken before switching; rollback and `Recover-PC-Display.ps1` restore the PC layout.
- [ ] `disconnect-reconnect`: unplug and replug the monitor; layout recovers.
- [ ] `sleep-resume`: sleep and resume with each input active.
- [ ] `topology-restore`: primary display, positions and orientation restored.
- [ ] `resolution-refresh-preserved`: resolution, refresh rate and colour format unchanged after a PC to Console to PC round trip.

Fill `qa/hardware-results.template.json` (copy it, set each `status` to PASS or FAIL, add tester, date and hardware) and pass it with `--hardware-results`.

## 5. Recovery checklist

- [ ] Kill the app mid-switch; relaunch; snapshot state is offered or restored.
- [ ] `Recover-PC-Display.ps1` run from the install folder restores the PC layout.
- [ ] Console input with no signal does not leave the PC without a usable display.

## Compatibility and known limitations

- Input switching uses DDC/CI VCP feature 0x60 through ControlMyMonitor. The monitor must expose DDC/CI and accept the vendor's input values; values differ between models, so each input is calibrated by visual confirmation.
- Docks, USB-C/DP adapters, HDMI-to-DP converters, KVM switches and some cables block or alter DDC/CI. Some graphics drivers (a known AMD driver issue is documented by NirSoft) fail DDC/CI calls.
- A monitor may report a changed input only after a delay, or not at all; read-back is therefore not treated as proof without visual confirmation.
- Monitors may turn DDC/CI off in their OSD, or after firmware updates.
- Switching away from the PC input can make Windows detach the display; this is why Safe mode, snapshots and recovery exist. Behaviour with NVIDIA/AMD/Intel colour, HDR or VRR settings has not been validated.
- Windows 10/11 x64 and Windows PowerShell 5.1 are the only targets. Windows on ARM, Windows Server, Constrained Language Mode and AppLocker/WDAC-managed machines are untested.
- The installed folder is protected by your user's NTFS permissions only; the launcher verifies its cached runtime, not the installed copy.


## 6. Advanced automation acceptance

- [ ] Change both hotkeys, restart the application, and verify persistence.
- [ ] Configure duplicate hotkeys and verify validation rejects them.
- [ ] Reserve a hotkey in another application and verify no half-registered pair remains.
- [ ] Verify lifecycle switching is inactive by default.
- [ ] Enable Sleep/Shutdown switching for each target; verify the physical input manually and confirm Windows topology is unchanged.
- [ ] Verify user logoff and restart do not trigger a switch; verify a confirmed power-off event 1074 does. Verify the app skips the shutdown action if event 1074 cannot be read or classified.
- [ ] Verify API binds only to 127.0.0.1 and rejects missing or invalid Bearer tokens.
- [ ] Verify status, PC and Console endpoints, queue saturation, port conflicts and shutdown cleanup.
- [ ] Disconnect the saved secondary monitor and verify window recovery falls back to the current primary display without changing resolution or refresh rate.
- [ ] Confirm the API token is absent from application logs and diagnostic exports.
