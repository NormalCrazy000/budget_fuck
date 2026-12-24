# trivy-scan: Vulnerability and secret scan with Trivy

Scan the Dart dependencies for known vulnerabilities and the repository for secrets, with the same script in CI and locally.
A git hook also stops a push that contains a secret, before it reaches the public repository.

## Decisions

- **Trivy 0.77.0**, Linux x86_64, pinned by version and by the SHA-256 of the archive: `c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6` (`trivy_0.77.0_Linux-64bit.tar.gz`, from the GitHub release).
- **No `trivy-action` or `setup-trivy`**: their tags were hijacked in March 2026. One script downloads and checks the binary, in CI and locally.
- **Nothing installed in the system**, no `sudo`: binary and vulnerability database live in `.tools/trivy/`, ignored by git. Other platforms: stop with a clear message.
- **Scope**: `pubspec.lock` (dev dependencies included) and secrets. Android/Gradle dependencies are not scanned; the docs say so.
- **What fails the scan**: any secret, of any severity, and HIGH or CRITICAL vulnerabilities, even without a fix. Lower ones are only printed.
- **Signing files are matched by name**: Trivy does not recognise `key.properties`, `*.jks` and `*.keystore` as secrets (tested), so the script fails if one of them is among the scanned files.
- **Only files that belong in the repository are scanned**: tracked files plus new files not ignored by git. The local signing files and `build/` give no false alarms.
- **CI**: separate workflow, on push and pull request to `main` and once a week. It does not block releases by itself: its result is checked before tagging.
- **Pre-push hook**: secrets and signing files only, no vulnerabilities, so it is fast and needs no network once Trivy is downloaded. It checks every commit being pushed, not only the last one: a secret removed by a later commit would still be published.
- **The hook fails closed**: if Trivy cannot be downloaded or run, the push stops with a message. `git push --no-verify` skips it on purpose.
- **Exceptions** go in `.trivyignore.yaml`, each with a `statement` (reason) and `expired_at`. The file is created only when the first exception is needed.
- **Updating Trivy is manual**, Dependabot does not see it: change version and SHA-256 together, choosing a release at least two weeks old with no published advisory affecting it.

## Changes

- `scripts/security_scan.sh` (new), Bash with `set -euo pipefail`
  - Setup: if the pinned version is missing from `.tools/trivy/<version>/`, download the archive to a temporary file, check the SHA-256, and only then extract the binary. A wrong checksum is an error and leaves nothing behind.
  - `./scripts/security_scan.sh`: full scan. Copy the files in scope (`git ls-files -co --exclude-standard`, skipping deleted ones) to a temporary directory and run on it:
    - signing files by name;
    - secrets, without a `--severity` filter, because it would hide the minor ones;
    - vulnerabilities, all printed, with `--include-dev-deps`; failure only for HIGH and CRITICAL.
    Run every check even if one fails, then exit with an error if any failed.
  - `./scripts/security_scan.sh --pre-push <remote>`: read the refs from stdin in git's `pre-push` format. Skip deleted refs. For each commit not yet on the remote (`git rev-list <sha> --not --remotes=<remote>`), export the added or modified files to `<tmp>/<commit>/`, merge commits included, then run the signing files and secrets checks. Nothing new to push: exit with success.
  - Handle file names with spaces and pushes with many files. Always delete the temporary directory (`trap`).
  - Pass `.trivyignore.yaml` with `--ignorefile` and its absolute path, only if it exists.
  - Never print a secret in clear text.
- `.githooks/pre-push` (new, executable): calls `scripts/security_scan.sh --pre-push "$1"`. Enabled once per clone with `git config core.hooksPath .githooks`.
- `.github/workflows/security.yml` (new)
  - Triggers: push and pull request to `main`, weekly `schedule`, `workflow_dispatch`.
  - `permissions: contents: read`, no repository secrets, `timeout-minutes: 10`.
  - Steps: `actions/checkout` pinned to commit `34e114876b0b11c390a56381ad16ebd13914f8d5` (v4.3.1) with `persist-credentials: false`, then `./scripts/security_scan.sh`.
- `.gitignore`: add `/.tools/`.
- `README.md`: in "Testing", how to run the scan, how to enable the hook, and what is not covered.
- `CLAUDE.md`: script in "Main commands"; new workflow in "CI/CD"; hook, exceptions and Trivy update rule in a short "Security scan" section; in "Branching", check the scan result before a release.
- No change to `ci.yml`, `flutter_ci.yml`, `scripts/release.sh` or app code. The hook also runs on the pushes made by `release.sh`.

## Checks before merging

In a throwaway repository, with fake secrets generated on the spot and never committed here:

- clean repository: the full scan passes;
- a fake token or private key: the full scan fails; so does each of `key.properties`, `*.jks` and `*.keystore` when tracked;
- ignored `android/key.properties` and `android/app/release.jks`: the full scan passes;
- a `pubspec.lock` with a HIGH vulnerability fails; with only a MEDIUM one it passes and prints it;
- a secret added in one commit and removed in the next: the push is blocked;
- new branch, new tag, deleted branch, merge commit and file names with spaces: the hook works;
- wrong SHA-256 in the script: it stops and does not run the binary.

Then `shellcheck` on the script and the hook, if available, and a green `security.yml` on the pull request.

## Manual steps (user)

- After the merge, run `git config core.hooksPath .githooks` in each local clone.
