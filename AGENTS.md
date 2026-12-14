# Fluent Reader Lite

## Repository Overview

Fluent Reader Lite is an open-source **RSS feed reader** built with **Flutter** (Dart). The shipped build is **Android arm64 only** (API 24+); iOS sources are kept but no iOS artifact is published. Sync services: local RSS (default, no account) plus Fever, Google Reader, Inoreader, Feedbin. The codebase has ~50 Dart files plus one custom `MainActivity.kt` and a vendored shader package (`vendor/kyant_glass`, not a git dependency — see below).

**Flutter toolchain actually used:** 3.50.2 stable at `C:/Users/choksta/flutter-sdk/flutter/bin/flutter`. **Dart SDK constraint:** >=3.13.0 <4.0.0, **Flutter constraint:** >=3.47.0 (`pubspec.yaml`). There is **no FVM** — do not assume `~/fvm/versions/stable`.

**China mirror (required for pub/get and downloads):** `PUB_HOSTED_URL=https://pub.flutter-io.cn`, `FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn`. GitHub git protocol is unreliable on this host, so GitHub-hosted Flutter dependencies are vendored instead.

## Build & Development Commands

Always run commands from the repository root.

### 1. Install dependencies (always do this first)

```sh
flutter pub get
```

### 2. Generate localization code (required after changing any `lib/l10n/*.arb` file)

The project uses `intl_utils` (not Flutter's built-in `flutter gen-l10n`). The generated code lives in `lib/generated/` and is gitignored. Always regenerate after cloning or modifying ARB files:

```sh
dart run intl_utils:generate
```

**Do NOT use** `flutter gen-l10n` — it will fail because `flutter: generate: true` is not set in pubspec.yaml.

### 3. Static analysis

```sh
flutter analyze
```

### 4. Release APK (arm64, obfuscated — the only shipped artifact)

```sh
PUB_HOSTED_URL=https://pub.flutter-io.cn FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn \
  flutter build apk --release --target-platform android-arm64 \
  --obfuscate --split-debug-info=/tmp/symbols --split-per-abi \
  --android-skip-build-dependency-validation
```

`--android-skip-build-dependency-validation` is required: the installed AGP is older than the version Flutter 3.50.2 expects. Signing uses `android/key.properties` + `android/app/frlite-release.jks` (self-signed, gitignored). Push uses the GitHub **Git Data API** via `gh api` (git push is unreliable here); do not run `git push` expecting the remote to update.

`flutter analyze` currently reports **0 errors, 0 warnings, 24 infos**. The infos are all `deprecated_member_use` for `package:flutter/material.dart` imports (Flutter 3.47+ renamed them to `material_ui`); they are pre-existing and harmless. Use `flutter analyze --no-fatal-infos` to allow them while still failing on warnings and errors. Do **not** introduce new warnings or errors.

## Project Structure

```
lib/
├── main.dart              # App entry point, route definitions, MaterialApp setup
├── components/            # Reusable UI widgets (article_item, favicon, sync_control, etc.)
├── models/                # State models using Provider (ChangeNotifier pattern)
│   ├── feeds_model.dart   # Feed list state
│   ├── items_model.dart   # Article items state
│   ├── sources_model.dart # RSS source state
│   ├── groups_model.dart  # Feed group state
│   ├── sync_model.dart    # Sync orchestration
│   ├── global_model.dart  # App-wide settings/preferences
│   ├── service.dart       # ServiceHandler abstract class, SyncService enum
│   └── services/          # Concrete service implementations (fever, feedbin, greader)
├── pages/                 # Screen-level widgets
│   ├── home_page.dart     # Main navigation (tabs: feed, subscriptions, settings)
│   ├── article_page.dart  # Article reader (WebView-based)
│   ├── settings/          # Settings screens and service configuration pages
│   ├── tablet_base_page.dart  # Two-pane tablet layout
│   └── ...
├── utils/
│   ├── global.dart        # Global singleton initialization, local Jaguar HTTP server
│   ├── store.dart         # SharedPreferences key constants (StoreKeys)
│   ├── db.dart            # SQLite database schema and helper (tables: sources, items)
│   ├── colors.dart        # Theme colors
│   └── utils.dart         # Misc utilities
├── l10n/                  # ARB translation files (10 languages: en, de, es, fr, hr, pt, ru, tr, uk, zh)
└── generated/             # Auto-generated localization code (gitignored — regenerate with intl_utils)
```

### Other key paths

| Path | Purpose |
|------|---------|
| `pubspec.yaml` | Dependencies, version (1.7.6+54), assets |
| `android/app/build.gradle` | Android build config: compileSdk 36, targetSdk 36, minSdk 24, Java 21 |
| `vendor/kyant_glass/` | Vendored Flutter port of Kyant Liquid Glass (Apache-2.0), referenced via `path:` in pubspec; do not replace with a git dependency |
| `android/key.properties` | Release signing config (not committed in upstream) |
| `ios/Runner.xcodeproj` | iOS 15.0 minimum; native plugins use Swift Package Manager without CocoaPods |
| `assets/article/` | WebView article renderer: HTML template, CSS, JS, Mercury parser |
| `test/widget_test.dart` | App startup, service navigation, localization and legacy widget regression tests |
| `.github/` | Issue templates and funding config only; **no CI/CD workflows** |

## Architecture Notes

- **State management:** Provider with ChangeNotifier models. Models are initialized in `Global.init()` (`lib/utils/global.dart`) and provided via `MultiProvider` in `main.dart`.
- **Local storage:** `SharedPreferences` for settings, `sqflite` for articles/sources (SQLite DB `frlite.db`, currently schema v5).
- **Liquid glass:** vendored `kyant_glass` via `composed` pipeline (no explicit backdrop controller); `LiquidBottomTabs` used for the floating capsule. Manual system-bar colors are deliberately NOT set on Android 15+ — the system enforces a transparent gesture bar and manual colors repaint it opaque on OEM ROMs.
- **Article rendering:** A local Jaguar HTTP server (port 9000) serves Flutter assets to a WebView for article display.
- **Local RSS sync timing (three gates):** `syncOnStart` (default true) syncs on start/resume with `force=false`; resume also requires ≥10 min since `lastSynced` (`main.dart`). Each source then applies its own `refreshMinutes` throttle (default 15 min; 0 = every sync) — a throttled source is skipped entirely. Only pull-to-refresh (`sync_control.dart`) sets `force=true`, which bypasses BOTH the throttle and the ETag/`If-Modified-Since` conditional headers (so a stale CDN validator cannot fake a 304). `lastSynced` advances only when a real network request was issued (`LocalServiceHandler.lastFetchIssuedRequest`), so a fully-throttled no-op sync does not push back the next real refresh. There is no periodic timer — an app left open does not refresh on its own.
- **Navigation:** Named routes defined in `MyApp.baseRoutes` in `main.dart`.
- **Localization:** The `S` class in `lib/generated/l10n.dart` — access strings via `S.of(context).keyName`. Source strings are in `lib/l10n/intl_en.arb`.
- **UI packages:** Use `material_ui` and `cupertino_ui` for design widgets. Their localization delegates are separate from the SDK delegates; `MyApp` bridges legacy widgets still used by `modal_bottom_sheet` and `overlay_dialog`.
- **No analysis_options.yaml** — the project uses Flutter's default lint rules.

## Key Conventions

- All Dart source is in `lib/`. The only custom native code is `android/app/src/main/kotlin/.../MainActivity.kt`, which applies edge-to-edge on `onCreate` and `onResume`; do not add manual system-bar color calls there (see Architecture Notes). iOS has no custom native code.
- Generated localization files (`lib/generated/`) are gitignored. Always run `dart run intl_utils:generate` after changing ARB files.
- The `.gitignore` also excludes `/build/`, `.dart_tool/`, `.flutter-plugins`, and `.flutter-plugins-dependencies`.
- Use `SyncService` enum and `ServiceHandler` abstract class when adding new RSS service integrations.
- `StoreKeys` in `lib/utils/store.dart` defines all SharedPreferences key constants.
- Database schema is in `lib/utils/db.dart` — two tables: `sources` and `items`.

## Validation Checklist

Before submitting changes, always verify:

1. `flutter pub get` succeeds
2. `dart run intl_utils:generate` succeeds (if ARB files were changed)
3. `flutter analyze` introduces **no new** warnings or errors
