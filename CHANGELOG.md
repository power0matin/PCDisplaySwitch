# Changelog

## 1.0.5

- Add configurable, validated global PC/Console hotkeys with conflict rollback.
- Add opt-in input-source switching on Windows suspend and confirmed power-off; classify System event 1074 and skip logoff, restart and unclassified shutdowns. It sends only calibrated VCP 0x60 commands and does not change Windows display topology or claim visual confirmation.
- Add an opt-in loopback-only HTTP automation API with Bearer authentication, bounded command queue, status endpoint and orderly shutdown.
- Add an advanced automation settings dialog and harden saved workspace restoration with snapshot bounds checks and fallback to the current primary display when a saved monitor is unavailable.
- Add Persian/English language selection with a frameless selector overlay, blurred application backdrop and pointer feedback on selectable controls.
- Replace theme, language and window-control glyphs with vector icons; add a state-aware Maximize/Restore control and localized tooltips.
- Fix HDMI confirmation to require verified return to DisplayPort; discard queued lifecycle callbacks after timeout and require exact case-insensitive monitor-name fallback matching.


## 1.0.4

- Release licensing: the project source code and seven owner-created artwork files are documented under the MIT License; Dastkhat and other third-party components retain their own terms.
- Fix: whenever both monitors are active, the first monitor (the selected input-capable display, "نمایشگر ورودی") is now always the Windows primary/main display. Previously PC MODE restored whichever monitor had been primary when the layout was saved, so the second monitor could stay primary.
- PC MODE always restores the first monitor as primary; the stored PC primary ID is migrated to it automatically.
- Saving the PC layout first makes the first monitor primary, then captures the layout.
- Switching to Console MODE from a PC session first makes the first monitor primary, so the saved state and rollback are consistent.
- On startup, if both monitors are active and Console MODE is not active, the first monitor is made primary.
- Rendering fix: the main window no longer uses `TextFormattingMode=Display` (GDI-style pixel-hinted text, which made the Persian font look jagged and over-sharpened) and now uses Ideal formatting with automatic anti-aliasing. All images and the hero background use `BitmapScalingMode=HighQuality` (Fant) instead of the default low-quality downscaler, the per-image pixel snapping is removed, and the hero logo no longer uses a partial-opacity layer. The title and hero logos are shipped at 128/256 px so they are no longer downscaled about 20x.
- Assets: the PC and Console mode illustrations are replaced with the new images (transparent PNG, 640x800 canvas).
- Assets: new Production Assets logo. `logo.png` and `logo.svg` use the dark app-icon tile (title bar), `logo-symbol.png` is the transparent symbol used in the hero banner, and `pcdisplayswitch.ico` (window, tray, shortcuts and the EXE icon) is the multi-size Windows DarkTile icon.
- A window snapshot saved while the second monitor was primary is no longer applied (its coordinates belong to a different arrangement); a new one is captured on the next Console switch.

## 1.0.3

Release-pipeline, integrity and installer hardening. Application behaviour (PC/Console switching, Safe/Strict modes, snapshots, UI) is unchanged.

- Build: the release channel is derived from verified evidence (Preview / Release Candidate / Stable) instead of being hardcoded; test exit codes and structured results are validated; PASS, FAIL, SKIP and NOT_RUN are distinct; static, Windows-runtime and hardware validation are tracked separately.
- Build: version and channel are declared once; the launcher version is generated and the installer reads version/channel from `BUILD_MANIFEST.json`.
- Build: optional Authenticode signing (SHA-256, RFC 3161 timestamp, signature and signer verification) driven by environment variables; secrets are never written to artifacts; source-tree scan for secrets and stale outputs.
- Launcher: runtime identity uses the full SHA-256 payload digest; extracted and cached runtimes are verified against an embedded manifest (names, sizes, hashes, extra files, reparse points); unsafe ZIP entries are rejected; the completion marker is written last; a valid previous runtime survives a failed extraction; new `--verify-runtime` switch; the temporary uninstaller copy removes itself.
- Launcher metadata names Matin Shahabadi (AssemblyCompany/AssemblyCopyright). This is metadata, not a verified publisher.
- ControlMyMonitor: official-host/HTTPS/redirect checks, malformed-pin detection and, while unpinned, a loud warning plus recorded-hash change detection. The pin itself remains unresolved.
- Installer: copies and verifies exactly the files listed in the manifest; restores a leftover backup from an interrupted upgrade; reports the real signature state.
- Uninstaller: removes only the shortcuts PCDisplaySwitch created and the Start Menu folder only when empty.
- Header now shows the release channel from the manifest instead of "PUBLIC BUILD".
- Documentation: `RELEASE_CHECKLIST.md`, `WINDOWS_VALIDATION.md`, `ARTWORK-RIGHTS.md`; compatibility and limitation notes.
- The AppUserModelID `HyperSentryLabs.PCDisplaySwitch` is intentionally unchanged to keep existing taskbar identity.

## 1.0.2

- Fix the connection diagram on the overview page: Console is now paired with HDMI and PC with DisplayPort, matching the mode cards.
- Footer: tagline on the left, version on the right, with spacing.
- Hero status line shows Persian text for common events instead of raw English log messages; the activity log itself is unchanged.

## 1.0.1

- Fonts: bundle Dastkhat Regular and Bold (SIL OFL 1.1) so bold text uses the real Bold face instead of synthetic emboldening; switch WPF text to pixel-aligned (Display) formatting and raise the smallest captions to 11 px.
- Taskbar: give the process its own AppUserModelID so the PCDisplaySwitch icon is shown instead of the PowerShell icon.
- Scrollbars: page, activity-log and dropdown scrollbars now sit on the right edge of the content area, next to the sidebar, with spacing from the cards.
- Monitors: show names from the display's EDID (maker and model, e.g. "Samsung S27R650") instead of "Generic PnP Monitor"; cards also show the Display number, current resolution and refresh rate. Stored identities are unchanged.
- Dialogs: rounded header corners, space for the drop shadow so it is no longer clipped, rounded buttons with hover state and a rounded close button.
- About page: the two link buttons now have icons, clear titles and visible addresses.

## 1.0.0 - PCDisplaySwitch

First release under the name PCDisplaySwitch (previously ScreenShift 0.3.2 RC2).

- Rename the product, scripts, data folder, tray, shortcuts and mutex to PCDisplaySwitch; copy existing settings and layouts from the ScreenShift data folder on first run.
- Add `PCDisplaySwitch.exe`: a single-file, windowless launcher with icon and version information that embeds the application, unpacks it per user and starts it with Windows PowerShell 5.1. Supports `--install`, `--uninstall`, `--start-minimized`, `--desktop-shortcut`, `--no-launch` and `--remove-user-data`.
- Installer, uninstaller and Windows auto-start create and recognise shortcuts that point to the executable.
- Add the PCDisplaySwitch logo (PNG, SVG and multi-size ICO) and show it in the title bar and the hero banner.
- Replace the PC and Console mode images with real-photo cut-outs on transparent backgrounds; remove the console logo from the artwork.
- Fix Persian text rendering on the left: WPF alignment is flow-relative under RightToLeft, so Persian text, navigation, dialogs and startup error windows now use the start edge (visual right) while English text stays left-to-right.
- Fix two syntax errors in `Test-PCDisplaySwitch.ps1` that stopped it from running and update its version check; add checks for the executable, logo and rename.
- Add an optional SHA-256 pin for the ControlMyMonitor download (`$CmmPinnedZipSha256`).

## Earlier versions (released as ScreenShift)

### 0.3.2-rc.2 - Public UI and hardware-neutral onboarding

- Add a dedicated About page with a concise product description, purpose, compatibility notes, privacy summary, developer website and GitHub profile.
- Make Persian text blocks right-aligned across their available width while preserving intentionally centered controls; normalize generated WPF visual children after render and on page changes.
- Fix Persian text rendering on the left: WPF alignment is flow-relative under RightToLeft, so Persian text, navigation, dialogs and startup error windows now use the start edge (visual right) while English text stays left-to-right.
- Apply a hand cursor to standard clickable WPF controls, including buttons, check boxes, ComboBoxes, list items and menu items.
- Remove monitor-model requirements from Auto Configure; retain explicit display identity, distinct-display, attachment, DDC/CI and visual-confirmation checks.
- Use generic display-role labels and allow first-run discovery to preselect two distinct active displays when known device names are not present.
- Shorten dashboard copy and remove hardware-specific ASUS/Essential/PS5 wording from the public UI; internal state identifiers and switching logic remain compatible with existing user settings.
- The project owner subsequently confirmed MIT licensing for the project source and seven owner-created artwork files; third-party components retain their own licenses.
- Keep the display-switching, snapshot, rollback and recovery algorithms unchanged apart from user-facing wording.

## 0.3.1-rc.1 - Installer test assertion correction

- Fix the per-user installer regression assertion: the installer builds `%LOCALAPPDATA%\Programs\PCDisplaySwitch` through two explicit `Join-Path` statements, so the test now validates both statements independently instead of expecting one literal path on one line.
- Validate that `installed.json` records the final install root and `current-user` scope.
- Keep the installer implementation and runtime install flow unchanged; this is a false-negative test correction, not an installer behavior change.
- Bump the patch version from `0.3.0` to `0.3.1` while retaining the public release-candidate channel.
- Preserve the RTL, theme palette, WPF startup, display-switching, DDC/CI, topology, snapshot and recovery behavior from RC2.

## 0.3.0-rc.2 - RTL and theme refinement

### UI direction and layout
- Traverse both WPF logical and generated visual trees, then reapply script-aware direction/alignment after the first render.
- Keep Persian and mixed-script UI text RTL/right-aligned while pure English/technical tokens remain LTR; preserve intentionally centered controls.
- Place the PC mode card on the right and PS5 mode card on the left, and arrange the connection strip in Persian reading order.

### Theme and contrast
- Add a dedicated semantic success-button palette for PS5 instead of reusing the status-text SuccessBrush as a button background.
- Improve light/dark palette contrast for subtle, success and warning text and dark primary actions.
- Bind the workflow subtitle and font-success status to theme resources instead of fixed color values.

### Validation
- Fix version metadata assertions for RC2.
- Fix the progress-overlay test so `$safeStep` and `$total` are matched as literal source variables rather than expanded under StrictMode.
- Keep the display switching, monitor topology, DDC/CI calibration and recovery functions unchanged.

## 0.3.0-rc.1 - Public Release Candidate

### RC1 startup hotfix
- Run deferred startup and asynchronous font callbacks in the main script scope so their application functions remain resolvable after WPF dispatch.
- Keep per-operation callback data in explicit script-scoped state and clean up the font timer/client after completion or timeout.
- Preserve the PC/PS5 switching, DDC/CI calibration and monitor-topology implementation unchanged.

### Performance
- Show the WPF window before monitor/tool discovery and defer those tasks until after first render.
- Switch the Dastkhat font path to cache-first loading; download and apply the font asynchronously after the first visible frame.
- Keep WPF responsive while waiting for external tools with a DispatcherFrame-based yield and concurrent stdout/stderr draining.
- Reduce process polling frequency to lower wake-ups while keeping progress animation responsive.
- Reduce PS5 window-watcher enumeration frequency and release the cached blur surface after workflows.

### UI/UX
- Remove the global `NoWrap` TextBlock constraint so long Persian and mixed-script labels wrap naturally.
- Make script-aware text alignment explicit while preserving centered controls.
- Refine the title bar: right-aligned window controls, explicit hand cursor, WindowChrome hit testing, hover/pressed states and full empty-area drag behavior.
- Refine rounded hero banner clipping and right-aligned copy.
- Add separate semantic Light/Dark palettes for cards, dialogs, combo popups, activity selection, hero logo, busy overlay and status colors.

### Distribution
- Add a per-user installer and uninstaller, Start Menu shortcuts and optional desktop shortcut.
- Preserve user settings, calibration, logs and downloaded tools during normal uninstall.
- Add privacy, security, license-status and public-release notes.
- Extend Windows validation to parse installer/uninstaller scripts and validate packaged release files.
- Ensure installer backup cleanup is best-effort after the new version is installed, so a locked old backup does not produce a false installation failure.
- Replace user-specific paths in regression samples with generic example paths.

### Compatibility and safety
- Keep the existing PC/PS5 switching core, DDC/CI calibration, Safe Mode default and Strict Second screen only opt-in behavior unchanged.
- No direct change is made to NVIDIA color format, bit depth, dynamic range, refresh rate or display timing.

### Known release-candidate limitations
- WPF/PowerShell application is not yet a compiled, signed EXE or MSI.
- Windows runtime, installer, theme rendering, physical monitor switching and NVIDIA color retention require real Windows/hardware verification.
- The PCDisplaySwitch application license has not yet been assigned in this package.

### Diagnostics
- Record native API initialization, XAML load, first render and initial discovery completion timings in the local application log.
