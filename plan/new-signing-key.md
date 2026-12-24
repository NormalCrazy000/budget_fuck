# new-signing-key: New release key and signature check

The original signing key has no backup, so releases move to a new key that is backed up from day one.
The release workflow also checks who signed the APK before publishing it.

## Decisions

- **New key**, not a recovery of the old one. Android refuses to update an app signed with another key, so users must uninstall the old version once.
- **Same `applicationId`** (`io.github.normalcrazy000.budgettracker`). Data moves with the existing Backup & restore screen: export, uninstall, install, import. No app code changes.
- **Two secrets instead of four**: `KEYSTORE_BASE64` and `KEYSTORE_PASSWORD`. The keystore is PKCS12, which has one password for both file and key. The alias is not secret: it is always `release`, written in the workflow.
- **The expected fingerprint is a repository variable**, `RELEASE_CERT_SHA256`, not a value in the workflow: forks sign with their own key and must not have to edit the workflow. A certificate fingerprint is public.
- **When the check runs**:
  - signing secrets missing: unchanged (failure if `REQUIRE_RELEASE_SIGNING` is `true`, otherwise debug key with a warning), and the signature check is skipped;
  - secrets present, `RELEASE_CERT_SHA256` set: the APK fingerprint must match, otherwise the workflow fails and publishes nothing;
  - secrets present, variable missing: failure if `REQUIRE_RELEASE_SIGNING` is `true`, otherwise a warning.
- **First release with the new key: v3.0.0**, a major version because it cannot be installed over the previous ones.
- Past releases stay as they are.

## Changes

- `.github/workflows/flutter_ci.yml`
  - "Setup release signing": stop reading `KEY_ALIAS` and `KEY_PASSWORD`; write `keyAlias=release` and use the keystore password as `keyPassword`. Fail with a clear message if `KEYSTORE_BASE64` is set but `KEYSTORE_PASSWORD` is not. Keep the `\` escaping.
  - New step "Check APK signature", after "Build APK" and before "Create GitHub Release": read the SHA-256 certificate digest with `apksigner verify --print-certs` (latest version in `$ANDROID_HOME/build-tools`) and compare it with `RELEASE_CERT_SHA256`. Ignore case and colons, because `keytool` prints `AA:BB:…` and `apksigner` prints `aabb…`. An unreadable or empty digest is a failure.
- `android/app/build.gradle.kts`: no change, it still reads the four values from `android/key.properties`.
- `README.md`
  - "Signing your own release builds": generate a PKCS12 keystore with alias `release`; list the two secrets and the `RELEASE_CERT_SHA256` variable, with the command that prints the fingerprint.
  - New short note on updating from v2.8.0 or earlier: export a backup, check that the file exists outside the app, uninstall, install v3.0.0, import with "Replace all".
- `CLAUDE.md`: update "CI/CD" (new step) and "Release signing" (two secrets, the variable, the new key since v3.0.0, backup in KeePass).

## Checks before merging

- Run the shell code of the new step locally on the published v2.8.0 APK: it must pass with that APK's own fingerprint (also in uppercase with colons), and fail with any other fingerprint.
- Run the shell code of "Setup release signing" locally with a throwaway keystore whose password contains `\`, then build a release APK and check its fingerprint.
- `flutter analyze` with the Flutter version pinned in CI, and `flutter test`.

## Manual steps (user)

Before the release, in this order:

1. Export a backup from the installed app and copy the file off the phone.
2. Create the key, outside the repository (the command asks for the password):

   ```bash
   mkdir -p -m 700 ~/.config/budget_tracker
   keytool -genkeypair -storetype PKCS12 -keystore ~/.config/budget_tracker/release.jks \
     -alias release -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=normalcrazy"
   ```

3. Save the `release.jks` file **and** its password in KeePass. Export the file from KeePass and check that this copy opens; the command also prints the SHA-256 fingerprint:

   ```bash
   keytool -list -v -keystore <file exported from KeePass>
   ```

4. In GitHub → Settings → Secrets and variables → Actions:
   - replace `KEYSTORE_BASE64` (output of `base64 -w0 ~/.config/budget_tracker/release.jks`) and `KEYSTORE_PASSWORD`;
   - in "Variables", create `RELEASE_CERT_SHA256` with the fingerprint and check that `REQUIRE_RELEASE_SIGNING` is `true`.
5. Merge the branch, then delete the secrets `KEY_ALIAS` and `KEY_PASSWORD`.
6. Release with `./scripts/release.sh 3.0.0 notes.md`. The notes must open with the instructions for updating from v2.8.0 or earlier.
7. On the phone: uninstall the old version, install v3.0.0, import the backup and check the data.
8. Only after steps 3 and 7 succeed, delete the local copies of the key.
