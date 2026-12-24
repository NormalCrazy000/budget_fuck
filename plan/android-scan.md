# android-scan: Vulnerability scan of the Android libraries

Scan the Android libraries that Gradle puts in the APK, which `pubspec.lock` does not list.
Trivy needs a `gradle.lockfile`: it is generated in a temporary copy and never committed.

## Decisions

- **New option** `./scripts/security_scan.sh --android`. The normal scan and the pre-push hook stay fast and do not need the Android SDK.
- **Scope**: `releaseRuntimeClasspath` of `:app`, direct and transitive libraries. Not covered: Gradle plugins and build tools, and the native code inside the Flutter engine.
- **Dependency locking is enabled by a Gradle init script** written by the scan in its temporary directory: no change to `android/`, and normal builds and releases are not affected.
- **Works on a temporary copy** of the files, so a local Flutter different from the CI one cannot rewrite `pubspec.lock`.
- **Same failure rule as today**: HIGH and CRITICAL fail, lower ones are only printed, exceptions go in `.trivyignore.yaml`.
- **Fails closed**: a Gradle error, a missing lockfile or one without `io.flutter` entries is a failure, never "0 vulnerabilities".
- **CI**: a second job in `security.yml`, in parallel with `scan`: on every push and pull request to `main`, once a week and by hand. No repository secrets.
- **Before a release**: check that the last `scan-android` run on `main` is green and recent. It does not block the release by itself.

## Changes

- `scripts/security_scan.sh`: with `--android`, copy the working tree, run `flutter pub get`, `flutter build apk --release --config-only` (it creates `gradlew`, which git ignores) and `./gradlew :app:dependencies --configuration releaseRuntimeClasspath --write-locks` with the init script. Then scan only the lockfile. Pass `-PskipDependencyChecks=true`: a newer local Flutter otherwise rejects the project's Gradle version.
- `scripts/security_scan.sh`: share the "print all, fail on HIGH/CRITICAL, check that the file was read" logic between `pubspec.lock` and `gradle.lockfile`.
- `.github/workflows/security.yml`: job `scan-android` with Java 17 and Flutter 3.47.8, actions pinned by commit, `timeout-minutes: 15`.
- `scripts/security_scan_test.sh`: fake `flutter` and `gradlew` that write a chosen lockfile, so the tests need no Android SDK.
- `README.md`, `CLAUDE.md`: the new option, its requirements, the pre-release check, and the updated list of what is not covered. When upgrading Flutter, align its version in this workflow too.

## Checks before merging

- Lockfile with `com.google.code.gson:gson:2.8.5` (HIGH): fails. Clean lockfile: passes.
- Gradle error, missing lockfile, lockfile without `io.flutter`: each fails.
- Real run locally: passes, `git status` stays clean, no lockfile left in `android/`.
- `scan-android` green on the pull request: the trial used local Flutter 3.50.1, not the CI version.
