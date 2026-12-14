# Localization audit (Phase 1)

Inventory: `l10n-inventory.csv` lists 393 source lines containing Persian text.
It is line-based: it includes log messages and omits English-only UI literals.

## Integration risks
1. `PCDisplaySwitch.ps1` ~1490: only keys in `$DefaultSettings` are loaded. Add `UiLanguage` there or the next save drops it.
2. ~62-68: legacy ScreenShift files are copied at startup. Run language detection with that order in mind.
3. A legacy folder holding only layout files (no settings.json) currently counts as a new profile.
4. `Install-PCDisplaySwitch.ps1` ~84 uses an explicit file list. Add the localization script and `locales\`.
5. `build/build_release.py` inspects script contents. Check its assertions before replacing literals.

## Plan
2. Add keys and en-US/fa-IR text, wire selector, persistence, RTL/LTR.
3. Add 12 locales, flags, in-app language preference.
4. Tests, packaging, regression.

## Testing first run
Run `tests\Start-FreshProfile.ps1`. Run it again to check persistence; delete the temporary folder to reset.
