# PCDisplaySwitch 1.0.4 — Test Report

**Release channel: Preview.** The channel is computed from the evidence below; it is not a claim of readiness beyond it.

## Static validation (executed in the build environment)

- `powershell-package-checks` (pwsh): **PASS** — pass 310, fail 0, skip 5
- `launcher-payload-integrity` (mono): **PASS** — pass 56, fail 0, skip 0
- `build-gate-unit-tests` (python-unittest): **PASS** — pass 44, fail 0, skip 0

Windows PowerShell 5.1, WPF and hardware are **not** available to the build environment. Results are PASS, FAIL, SKIP or NOT_RUN; a skipped or not-run check is never counted as a pass.

## Windows runtime validation: NOT_RUN

NOT_RUN — no Windows PowerShell 5.1 evidence was supplied for this source digest.

Checks skipped in the build run because they need Windows:
  - WPF XAML runtime load: Requires Windows (WPF is unavailable on this platform).
  - Transparent PNG validation: Requires Windows System.Drawing (GDI+).
  - Windows PowerShell 5.1 parses all shipped scripts: Requires Windows.
  - Launcher verifies its embedded payload (--verify-runtime): Requires Windows.

## Hardware validation: NOT_RUN

NOT_RUN — no hardware acceptance evidence was supplied. No hardware result has been simulated or assumed.

## Code signing

Unsigned. Authenticode signing is pending: no certificate was supplied. The publisher is not verified.

## Gates

| Gate | Status | Detail |
| --- | --- | --- |
| static_tests | PASS | PowerShell package checks, launcher integrity tests, build-gate tests. |
| windows_runtime | NOT_RUN | No Windows PowerShell 5.1 evidence supplied. |
| hardware_validation | NOT_RUN | No hardware acceptance evidence supplied. |
| authenticode_signing | UNRESOLVED | No code-signing certificate supplied; the build is unsigned. |
| controlmymonitor_pin | UNRESOLVED | Unpinned: no independently verified SHA-256 available. |
| project_license | PASS | MIT is documented for project-owned source and artwork; third-party terms remain separate. |
| artwork_rights | PASS | Owner confirmation covers all seven artwork files. |

See `RELEASE_CHECKLIST.md` for the owner actions that close each open gate and `WINDOWS_VALIDATION.md` for the Windows and hardware procedures.
