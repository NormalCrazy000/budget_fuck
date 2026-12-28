# Budget Tracker

[![CI](https://github.com/NormalCrazy000/budget_fuck/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/NormalCrazy000/budget_fuck/actions/workflows/ci.yml)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](LICENSE)

A simple, offline-first Flutter app to track monthly income and expenses.

All data is stored locally on the device — no account, no cloud, no tracking.

> The app is available in **English** and **Italian**. It follows the device language (English if the device language is not supported) and the language can be changed in Settings.

## Features

- **Transactions** — add income and expenses with amount, category and date
- **Monthly overview** — browse transactions month by month with income, expense and balance totals
- **Statistics** — per-category breakdown with amounts, percentages and progress bars
- **Categories** — create and manage your own income/expense categories
- **Templates** — define recurring transactions (salary, rent, bills, …) and apply them to any month, all at once or selectively
- **Backup & restore** — export all data to a JSON file (save it anywhere on the device, or share it via other apps) and import it back, either replacing or merging with existing data
- **Safe deletes** — swipe to delete with a confirmation dialog
- **Languages** — English and Italian, with amounts and dates in the local format
- **Material 3** design

<!--
## Screenshots

| Home | Statistics | Templates |
|------|------------|-----------|
| ![Home](docs/screenshots/home.png) | ![Statistics](docs/screenshots/stats.png) | ![Templates](docs/screenshots/templates.png) |
-->

## Download

The latest Android APK is available on the [Releases page](https://github.com/NormalCrazy000/budget_fuck/releases/latest).

### Updating from v2.8.0 or earlier

Since v3.0.0 the app is signed with a new key, so Android cannot install it over an older version. Move your data once with a backup:

1. In the old version, open **Settings → Backup & restore** (up to v2.7.0: the backup icon on the home screen, **Backup & Ripristino**) and export a backup.
2. Check that the file exists outside the app (e.g. in Download or Drive): uninstalling the app deletes its data.
3. Uninstall the old version and install v3.0.0 or later.
4. Open **Settings → Backup & restore**, import the file and choose **Replace all**.

## Supported platforms

Budget Tracker is designed primarily for **Android**. The other platforms come from the Flutter project template and are kept for convenience, but are not actively maintained.

| Platform | Status |
|----------|--------|
| Android  | ✅ Built and released via CI |
| Linux    | ✅ Tested (integration tests run on Linux desktop) |
| macOS, iOS, Windows, Web | ⚠️ Scaffolding present, not tested |

## Building from source

### Requirements

- [Flutter](https://docs.flutter.dev/get-started/install) **3.47.x** (the version used by CI)
- **Android:** Android SDK and Java JDK 17
- **Linux:** `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev`

### Setup

```bash
git clone https://github.com/NormalCrazy000/budget_fuck.git
cd budget_fuck
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # generates Hive adapters (*.g.dart)
```

### Run

```bash
flutter run -d linux
flutter run -d android
```

### Build

```bash
flutter build apk --release      # build/app/outputs/flutter-apk/app-release.apk
flutter build linux --release    # build/linux/x64/release/bundle/
```

Release builds without `android/key.properties` are signed with the debug key — fine for local testing, but not for distribution.

### Signing your own release builds

If you fork the project and want to distribute your own APK, create **your own** signing key. Android only accepts an update if it is signed with the same key as the installed version, so keep the key safe: if you lose it, you can no longer ship updates.

> Also change the `applicationId` in `android/app/build.gradle.kts`, so your build does not conflict with the official app on the same device.

1. Generate a keystore (outside the repository):

   ```bash
   keytool -genkeypair -storetype PKCS12 -keystore ~/keys/release.jks \
     -alias release -keyalg RSA -keysize 4096 -validity 10000
   ```

   A PKCS12 keystore has a single password, used for both the file and the key.

2. Create `android/key.properties` (already git-ignored — never commit it):

   ```properties
   storeFile=/home/you/keys/release.jks
   storePassword=your-password
   keyAlias=release
   keyPassword=your-password
   ```

   `storeFile` can be absolute or relative to `android/app/`. In this file `\` is an escape character: if the password contains a backslash, write it twice (`\\`). The CI workflow does this automatically.

3. Build with `flutter build apk --release` — the release signing config is picked up automatically.

#### CI (GitHub Actions)

The release workflow rebuilds the keystore from these repository secrets (*Settings → Secrets and variables → Actions*):

| Secret | Value |
|--------|-------|
| `KEYSTORE_BASE64` | the keystore file, base64-encoded: `base64 -w0 ~/keys/release.jks` |
| `KEYSTORE_PASSWORD` | keystore password |

The key alias must be `release`.

Before publishing, the workflow also checks who signed the APK. Add the repository variable `RELEASE_CERT_SHA256` (same page, *Variables* tab) with the SHA-256 fingerprint of your certificate, printed by:

```bash
keytool -list -v -keystore ~/keys/release.jks
```

If the fingerprint of the APK is different, the workflow fails and publishes nothing. Without the variable it only emits a warning.

Without the two secrets the workflow still runs, signing the APK with the debug key and emitting a warning. To make missing secrets, or a missing `RELEASE_CERT_SHA256`, a hard failure instead, add the repository variable `REQUIRE_RELEASE_SIGNING` = `true`.

## Testing

```bash
# Unit and widget tests
flutter test

# Integration tests (require a device or desktop target)
flutter test integration_test/ -d linux
```

### Security scan

```bash
./scripts/security_scan.sh
```

Uses [Trivy](https://trivy.dev) to look for known vulnerabilities in the Dart dependencies (`pubspec.lock`) and for secrets in the repository. It fails on any secret found or signing file (`key.properties`, `*.jks`, `*.keystore`, `*.p12`, `*.pfx`) and on HIGH or CRITICAL vulnerabilities. CI runs the same script on every push and pull request to `main`, and once a week.

The first run downloads Trivy into `.tools/` and checks its checksum; nothing is installed in the system. Only Linux x86_64 is supported. Android/Gradle dependencies, commit and tag messages, and some file types (binary files, `.svg`) are **not** scanned.

To also check for secrets before every `git push`, enable the hook once per clone:

```bash
git config core.hooksPath .githooks
```

The hook checks the files changed by every commit being pushed. `git push --no-verify` skips it. Git ignores it, without a warning, on branches that do not contain `.githooks/`.

## Tech stack

| | |
|---|---|
| Framework | [Flutter](https://flutter.dev) (Material 3) |
| State management | [provider](https://pub.dev/packages/provider) |
| Local storage | [Hive](https://pub.dev/packages/hive) |
| Formatting / i18n | [intl](https://pub.dev/packages/intl), `flutter_localizations` (ARB files in `lib/l10n`) |
| Backup | [path_provider](https://pub.dev/packages/path_provider), [share_plus](https://pub.dev/packages/share_plus), [file_picker](https://pub.dev/packages/file_picker) |

### Project structure

```
lib/
├── main.dart       # Entry point: Hive setup + providers
├── models/         # Hive data models (Transaction, TransactionTemplate, Category)
├── providers/      # ChangeNotifier state management
├── screens/        # App screens
├── services/       # JSON backup serialization
└── widgets/        # Reusable UI components
```

## Privacy

Budget Tracker does not collect, transmit or share any data. Everything is stored locally on your device; backups are plain JSON files that you export and keep yourself.

## Vulnerability checks

[OSV-Scanner](https://google.github.io/osv-scanner/) and [Trivy](https://trivy.dev) look for known vulnerabilities in the dependencies. They only report: whether to update is your decision.

- **On every commit**, on your computer: a warning, the commit goes on. Enable it once per clone with `git config core.hooksPath .githooks`.
- **On every push and every day**, on GitHub: the check turns red for any vulnerability.
- **By hand**: `scripts/vuln_scan.sh`, or `scripts/vuln_scan.sh --gradle` for the libraries that Gradle resolves (slower).

New versions wait: Dependabot proposes them only when they are at least 7 days old. Its security updates do not wait, if they are enabled in the repository settings.

To accept a vulnerability, list it in `osv-scanner.toml` and in `.trivyignore.yaml`, with the reason and an expiry date.

## License

Copyright (C) 2026 Gabriele Giannotto

Released under the [GNU Affero General Public License v3.0](LICENSE) (AGPL-3.0-only). Versions up to and including v2.8.0 were released under the MIT License.
