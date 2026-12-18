# Release checklist

A build is labelled by what has actually been verified, never by intent:

| Channel | Requirements |
| --- | --- |
| Preview | Static tests pass (PowerShell checks, launcher integrity tests, build-gate tests, launcher smoke test). |
| Release Candidate | Preview + Windows runtime results from Windows PowerShell 5.1 for this exact source digest. |
| Stable | Release Candidate + every gate below is PASS. |

`build/build_release.py` computes the highest channel supported by evidence. For target v1.0.5, explicitly request `--channel preview`. The published GitHub Release is intentionally listed with `prerelease=false`, while the build artifact remains evidence-classified as Preview; GitHub's release-listing flag does not change the channel recorded in the artifact manifest. Stable remains blocked until every mandatory gate is PASS.

## Gates

| Gate | How it is satisfied | State in this source tree |
| --- | --- | --- |
| Static tests | Run automatically by the build; exit code, result file and counts are validated. | Automatic |
| Windows runtime | The maintainer reports that the v1.0.5 package passed Windows runtime validation. Preserve the test output and pass its JSON result with `--windows-results`; it must match the exact package digest (see `WINDOWS_VALIDATION.md`). | MAINTAINER-REPORTED PASS; digest-bound JSON pending |
| Hardware validation | The maintainer reports that the real-hardware acceptance test passed on their own setup. Add the monitor, GPU/driver and signal-path details to a completed copy of `qa/hardware-results.template.json`, with every required result PASS, and pass it with `--hardware-results`. | MAINTAINER-REPORTED PASS; digest-bound JSON pending |
| Authenticode | Provide `PCDS_SIGNING_CERT_PATH` (+ `PCDS_SIGNING_CERT_PASSWORD`, `PCDS_SIGNTOOL_PATH`). The build signs with SHA-256 and an RFC 3161 timestamp, verifies the signature and checks the signer name before marking the publisher verified. | UNRESOLVED (no certificate) |
| ControlMyMonitor pin | Download the official archive, verify it, then set `$CmmPinnedVersion`, `$CmmPinnedZipSha256`, `$CmmPinnedExeSha256` in `PCDisplaySwitch.ps1`. Never guess a hash. | UNRESOLVED (unpinned) |
| Project license | MIT License is present and documented for project source code and owner-created artwork; third-party terms remain separate. | PASS |
| Artwork rights | Owner confirmation covers all seven artwork files; see `ARTWORK-RIGHTS.md`. | PASS |

## Remaining release actions

1. Preserve the already completed Windows and hardware test results as JSON evidence bound to the exact tested package digest, then pass them to the build as `--windows-results` and `--hardware-results`.
2. Obtain and use an Authenticode certificate, then verify the signature and publisher identity.
3. Independently verify and pin ControlMyMonitor's archive and executable SHA-256 values; do not guess hashes.

The MIT project license and all seven artwork ownership records are resolved. They are not remaining release blockers.

## Producing a build

```
python3 build/build_release.py --channel preview               # Explicit Preview pre-release
python3 build/build_release.py --windows-results windows.json --channel preview  # Keep this target release on Preview
```

Secrets: certificates, private keys and passwords are read only from the environment, must live outside the source tree, and are never written to the manifest, logs or archives.

Evidence binds to the *source digest* (all shipped files except the regenerated reports). The rebuilt Release Candidate differs from the tested Preview only in those reports and the channel label; run `PCDisplaySwitch.exe --verify-runtime` once on the exact file you publish.
