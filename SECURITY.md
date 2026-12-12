# Security notes

- PCDisplaySwitch runs per-user and does not request Administrator privileges for normal operation.
- `PCDisplaySwitch.exe` embeds the application scripts together with an integrity manifest (path, size and SHA-256 of every file). The runtime folder name contains the complete SHA-256 of the embedded payload. Before a cached or freshly extracted runtime is used, every file is checked against the embedded manifest; unsafe ZIP entries (absolute, traversal, drive/stream, reserved names, duplicates, unlisted files) are rejected, extra or changed files cause a rebuild, and the completion marker is written only after verification. A valid previous runtime is kept if extraction fails. Windows PowerShell 5.1 is started with `-ExecutionPolicy Bypass` for that process only.
- MultiMonitorTool is downloaded from the official NirSoft HTTPS URL and checked against a pinned size and SHA-256. If NirSoft publishes a new build at that URL the check fails and the download is refused; the pinned values must then be updated.
- ControlMyMonitor is downloaded from the official NirSoft HTTPS URL (host allow-list, redirect check, archive safety, PE structure, minimum version 1.43). **It is UNPINNED in this release**: no independently verified SHA-256 was available, and none was guessed. While unpinned, PCDisplaySwitch warns in the log, records the hash it first accepted and refuses to keep using an executable that later differs from that record. This detects change; it does not prove the file is the genuine NirSoft release. The pin is a documented release gate (`RELEASE_CHECKLIST.md`).
- Downloaded ZIP archives are checked for traversal/expansion issues before extraction.
- User settings, calibration, logs and downloaded tools are stored under the current user's LocalAppData directory.
- Do not use Strict Second screen only until the PC layout has been saved and the PC recovery path has been tested on the target machine.

## Publisher identity and code signing

- The file metadata (`AssemblyCompany`, `AssemblyCopyright`) names the maintainer, Matin Shahabadi. AssemblyCompany metadata is only a text field; it is **not** proof of a verified Windows publisher.
- A verified publisher exists only when `PCDisplaySwitch.exe` carries a valid Authenticode signature from a certificate issued to that publisher. The build supports signing (SHA-256, RFC 3161 timestamp) when a certificate is supplied through `PCDS_SIGNING_CERT_PATH`, `PCDS_SIGNING_CERT_PASSWORD` and `PCDS_SIGNTOOL_PATH`, verifies the signature and signer name, and records the result in `RELEASE_MANIFEST.json`. Certificates and passwords are never stored in the source, logs or artifacts.
- This build is **not** Authenticode-signed unless `RELEASE_MANIFEST.json` says `signing.status: signed-verified`. SmartScreen or organization policy may warn or block unsigned files. Do not bypass security policy on a managed device without administrator approval. Verify downloads against `SHA256SUMS.txt`.
- Before attaching logs to an issue or support request, review hardware IDs, usernames, file paths and process details for personal information.

## Release status

See `BUILD_MANIFEST.json`, `TEST_REPORT.md` and `RELEASE_CHECKLIST.md`. The channel is derived from verified evidence; a build with missing Windows or hardware validation is never labelled Stable. It has not completed an external security review.
