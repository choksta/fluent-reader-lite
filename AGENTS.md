# Fluent Reader Lite

## Repository Overview

Fluent Reader Lite is an open-source **RSS feed reader** built with **Flutter** (Dart). The shipped build is **Android arm64 only** (API 24+); iOS sources are kept but no iOS artifact is published. Sync services: local RSS (default, no account) plus Fever, Google Reader, Inoreader, Feedbin. The codebase has ~50 Dart files plus two custom Kotlin files (`MainActivity.kt`, `BgCheck.kt`) and a vendored shader package (`vendor/kyant_glass`, not a git dependency — see below).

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
├── main.dart              # App entry point, route definitions, CupertinoApp setup
├── components/            # Reusable UI widgets (article_item, favicon, sync_control, etc.)
├── models/                # State models using Provider (ChangeNotifier pattern)
│   ├── feeds_model.dart   # Feed list state
│   ├── items_model.dart   # Article items state
│   ├── sources_model.dart # RSS source state
│   ├── groups_model.dart  # Feed group state
│   ├── sync_model.dart    # Sync orchestration
│   ├── global_model.dart  # App-wide settings/preferences
│   ├── service.dart       # ServiceHandler abstract class, SyncService enum
│   └── services/          # Concrete service implementations (local, fever, feedbin, greader; Inoreader uses the greader handler)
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
| `pubspec.yaml` | Dependencies, assets; `version:` is the single source of truth for the app version (bump it on release — this table no longer duplicates it) |
| `android/app/build.gradle` | Android build config: compileSdk 36, targetSdk 36, minSdk 24, Java 21 |
| `vendor/kyant_glass/` | Vendored Flutter port of Kyant Liquid Glass (Apache-2.0), referenced via `path:` in pubspec; do not replace with a git dependency |
| `android/key.properties` | Release signing config (not committed in upstream) |
| `ios/Runner.xcodeproj` | iOS 15.0 minimum; native plugins use Swift Package Manager without CocoaPods |
| `assets/article/` | WebView article renderer: HTML template, CSS, JS, Mozilla Readability parser (Mercury was removed) |
| `test/widget_test.dart` | App startup, service navigation, localization and legacy widget regression tests |
| `.github/` | Issue templates and funding config only; **no CI/CD workflows** |

## Architecture Notes

- **State management:** Provider with ChangeNotifier models. Models are initialized in `Global.init()` (`lib/utils/global.dart`) and provided via `MultiProvider` in `main.dart`.
- **Local storage:** `SharedPreferences` for settings, `sqflite` for articles/sources (SQLite DB `frlite.db`, currently schema v7). `items` has a `contentText` column (HTML stripped at write time, backfilled in the v6 migration) used for full-text search — search `contentText`, never raw `content` (markup like `p`/`class` would match everything). `Utils.plainText()` is the single stripper; decode `&amp;` last. `RSSItem.clone()` carries `_contentText` forward (mark-read toggles clone every time; re-stripping the full body on the next `contentText` access was wasted work). `RSSFeed` caches the uppercased search keyword in `_upperSearch` — `testItem()` runs for every loaded iid during `loadMore()` offset scans, so recomputing uppercase per item was also wasted.
- **Lifecycle:** never replace the `SystemChannels.lifecycle` message handler — doing so stops ServicesBinding from dispatching lifecycle changes, so no `WidgetsBindingObserver.didChangeAppLifecycleState` ever fires (kyant glass animations never cancel on pause) and `SchedulerBinding.framesEnabled` never pauses. Use a `WidgetsBindingObserver` (`_AppLifecycle` in `main.dart`). The home tab bar hide/show must keep tracking scroll even while a sync runs — resume syncs start right when the app returns; do not suppress scroll notifications on `syncing` (only the pull-to-refresh overscroll at `pixels <= 1` is pinned).
- **Liquid glass:** vendored `kyant_glass` via `composed` pipeline (no explicit backdrop controller); `LiquidBottomTabs` used for the floating capsule. Manual system-bar colors are deliberately NOT set on Android 15+ — the system enforces a transparent gesture bar and manual colors repaint it opaque on OEM ROMs.
- **Background updates:** native Kotlin (no new plugins) — `BgCheck.kt` schedules an inexact `AlarmManager` `ELAPSED_REALTIME_WAKEUP` alarm every 60 min (`BgCheckReceiver`, manifest `exported=true` for `BOOT_COMPLETED`), reads `sources` from SQLite read-only, fetches each feed (8 s timeouts), compares the newest `pubDate`/`published`/`updated` with `latest`, and posts a notification only when newer items exist — it never writes the DB; the app's normal sync stores items. Toggle: `Store.getBgCheck()` (`flutter.bgCheck`, default true) on General settings; `MainActivity` exposes MethodChannel `frlite/bgcheck` (`setEnabled`) because Flutter's `SharedPreferences.setBool` is async — the native side must trust the method argument (`schedule(c, force=true)`), not re-read prefs; `POST_NOTIFICATIONS` is requested once on first launch (Android 13+).
- **Article rendering:** A local Jaguar HTTP server (port 9000) serves Flutter assets to a WebView for article display. Template `article.css` uses generic `sans-serif` (not `system-ui`/`Roboto`/`Noto Sans CJK SC`) so the OEM system font and its `wght` axis apply; `html.serif` is the explicit serif toggle. In `assets/article/article.js`, **top-level declarations must use `var` or `function`, never `const`/`let`** — WebView/IndexedStack can re-execute the script, and a duplicate top-level `const` throws `Identifier already declared`, aborting the whole script so `renderArticle()` never runs (the article spins forever, with neither success nor failure posted). `renderArticle()` strips all `<script>` elements (external JS blocked), strips tracking query params (`utm_*`/`fbclid`/`gclid`/`ref`) and removes 1×1 tracking-pixel images, then absolutises remaining `src`/`href` URLs. Decoding is sized to display (`CachedImage` passes `memCacheWidth/Height` = size × devicePixelRatio) — do not revert to full-resolution decode. `renderArticle()` applies reading typography from `Store` (`lineHeight` → `--article-line-height`, `margin` → `--article-margin`, classes `justify` / `serif`) and opens an in-page lightbox (`#frlite-lightbox`, `setupImageViewer`): images have `pointer-events: none` so touches land on the overlay; `touchend` calls `preventDefault()` or the synthesized click lands on the article image underneath and reopens the viewer; the overlay is padded by `contentTopInset` / `contentBottomInset` so the close button is not hidden behind the native bars; `window.__frliteLightboxOpen` disables swipe navigation. First load shows `ArticleSkeleton` (title + grey bars) instead of a spinner. In raw webpage mode, `_rawRequestUri` maps IT之家 desktop article URLs (`www.ithome.com/<d>/<d>/<d>.htm`) to `m.ithome.com/html/<digits>.htm`, skipping the site's client-side desktop→mobile redirect (one extra full page load). Raw padding/bar-shift injection runs once per document in `onPageStarted`: padding and the system-weight rule are attached as `<style>` elements on `documentElement` before `<body>` exists (so painted content never jumps down), while the full-DOM `shift()` scan stops after 3 empty passes (max 8) so it does not fight image lazy-loading on first paint. `renderArticle()` also adds `loading="lazy"` and `decoding="async"` to `<img>` (unless already set) so image-heavy articles don't decode everything up front.
- **Reading memory:** Article positions are a 0..1 scroll fraction per iid in `Store.READ_POSITIONS` (`getReadPosition`/`setReadPosition`; fractions `<=0.01`/`>=0.995` delete the entry, LRU cap 500; raw-webpage pages use a `raw:<iid>` key). `article.js` restore (`restoreScrollPosition`) and tracking (`setupScrollTracking(trackRead)`) ALWAYS run — `data.trackReading` (= `Store.getScrollRead()`) only gates the read mark. `scrollRead=false` must still save/restore positions and drive the bar-hiding `scrollDelta` (verified: position 0.9362 saved and restored with scrollRead=false, bar hides). Restore re-applies via `ResizeObserver` on html+body (up to 10 s) until the reader touches (touchstart/wheel/keydown) or scrolls more than 2 px from the applied offset; programmatic scrolls set `window.__frliteRestoring` for 200 ms so `scrollDelta` ignores them. Raw pages: `_injectRawScrollHook` reports `posraw:<fraction>` every 400 ms (skips `max<=0`) but ONLY after `window.__frliteRawPos` is true — set by `_injectRawRestore` once the restore applied (or immediately when there is nothing to restore); reporting before restore wiped the saved position with 0/1. `_injectRawRestore` is injected on EVERY raw `onPageFinished` (publisher pages fire it twice on redirect); JS `__frliteRawRestored` dedupes per document. The list tap in `article_item.dart` also defers the read mark when `Store.getScrollRead()` is on (external-browser links still mark on open). Reader messages `read`/`pos:` are accepted only while `loaded == Success` (drops stale messages from the outgoing article). Switching the layout inside the reader persists to the source (`sourcesModel.put(source.clone()..openTarget = target)`). Feed list scroll memory (`Store.getFeedScroll`/`setFeedScroll`, `FeedScrollPos{pixel, anchor, anchorOffset}`; legacy bare-number entries still read) anchors on the top visible row iid: `item_list_page` `_sliverKey` + `RenderAbstractViewport.maybeOf(child).getOffsetToReveal(child, 0)` reads laid-out row tops to save anchor/offset and to correct the pixel jump on restore (loadMore until the anchor is reachable; falls back to pixel when anchor is gone). Subscription list uses `Store.getPageScroll`/`setPageScroll` (`pageScroll`). `Store.clearReadingMemory()` powers Settings → Reading → Clear reading history; `Store.removeReadPositions` runs on retention expiry (`global.dart`) and source removal (`sources_model.removeSources`).
- **System font weight:** `lib/utils/system_font_weight.dart` follows the OEM font-weight slider via `android_system_font_weight` (`getWght()` = resolved body wght; null on unsupported devices → default weights). The axis mapping is NOT linear on every OEM (Xiaomi MiSans: w400→330, w600→450, w700→450, w800→520, w900→630): `getRawData()` exposes `font:<file>#0/w400` → `wght=330`, and `wghtForLogical(logical)` = `base + (axis(logical) − axis(400))` (fallback linear when no axis table), with the bold delta capped at 120 for w600/w700 and 190 for w800 — the Xiaomi MiSans steps that looked right. Steeper mappings (ColorOS OPPO Sans is 1:1: w600 = +200) are clamped to the same conservative steps so headings do not look bolder than system UI. Using a fixed `+200` for w600 previously landed near the system's w700–900 range and made titles look far too bold. Flutter text uses `wghtVariations(logical)` (= `wghtForLogical` wrapped in `FontVariation('wght', w)`); titles use logical 600 (450), body 400. **WebView body also follows the same table**: `article_page` passes `wghtBody` (400) / `wghtBold` (800) in the article JSON, `article.js` sets `--wght-body`/`--wght-bold` and adds `html.sys-wght`, `article.css` applies `font-variation-settings` to `html.sys-wght` and to `h1..h6,b,strong,#main>p#title` (it overrides `font-weight`, so bold elements need their own rule or they flatten to body weight). Raw webpage mode gets an injected `<style id="frlite-wght">` (`_injectRawFontWeight`: body = 400 axis 330, `b,strong,h1..h6` = 700 axis 450); non-tag bold (class/span `font-weight:600`) flattens there — known tradeoff. On resume, `main.dart` runs `refreshSystemWght()` post-frame; the JNI scan (`getRawData(refresh: true)` + `getWght` + font-axis extraction, ~57–73 ms) runs inside `Isolate.run` (JNI works in the spawned isolate) so the UI thread is not blocked (measured resume build max 7.3 ms), and if changed notifies models + calls `ArticlePage.state.currentState?.onSystemWghtChanged()` — template pages update CSS variables in place via JS (no reload, scroll kept), raw pages re-inject. First read is still a sync lazy fallback (`systemWght` getter → `_ensureLoaded`); an isolate prefetch awaited before `runApp` was tried and removed — prefs+glass finish in ~16 ms, so it only made cold start ~15–20 ms slower (221–228 ms → 235–250 ms). `SourcesModel`/`GlobalModel` each expose `touch()` (public wrapper for `notifyListeners`). Verified on ColorOS 17 (PKJ110): probe base = 420, axis table is 1:1 (SysSans-En / SysSans-Hans w400/w600/w800 = 400/600/800) → wghtForLogical gives 420/540/610. Font family and size follow the system by default and need no code: Flutter UI text renders pixel-identical to the system sans (`sans-serif`; ColorOS `SysFont`/OplusOSUI == `sys-sans-en`, Xiaomi `MiSansVF`) — an explicit `fontFamily` theme override (`SystemFontFamily`) was tested and reverted as a visual no-op on ColorOS; don't redo it. Exceptions: cupertino built-ins (nav title, alerts) use fixed `fontWeight` w600/w700 rather than the base+delta path (ColorOS: 600 vs 540), and the page large title clamps text scale to 1.0–1.235. Text size follows the system `textScaler` when `GlobalModel.textScale == null` (default; Settings → font size "follow system" switch, off → 0.5–1.5 slider); the WebView article body also scales with system `font_scale` (verified on Xiaomi 1.25×) on top of its own `articleFontSize` (default 16 px). System theme-store custom fonts are invisible to Flutter (static fonts.xml) — known platform limit.
- **Check for updates:** The About page (`lib/pages/settings/about_page.dart`) has a “Check for updates” row that calls `fetchLatestRelease()` (`lib/utils/check_update.dart`) → GET `https://api.github.com/repos/choksta/fluent-reader-lite/releases/latest` (User-Agent header is required; 8 s timeout), compares `tag_name` with `PackageInfo.fromPlatform().version` via `compareVersions` (numeric segments, strips leading v/build). Newer → CupertinoAlertDialog with a “View release” action calling `Utils.openExternal(html_url)`; equal → “already latest”; failure → network-failure dialog. Strings: `checkUpdate/checkingUpdate/alreadyLatestVersion/newVersionFound/viewRelease/updateCheckFailed` (en/zh ARB only; other locales fall back to English). `fetchLatestRelease` targets the fork repo `choksta/fluent-reader-lite`, not upstream.
- **Local RSS sync timing:** `syncOnStart` (default true) syncs on start/resume. `SyncModel.syncWithService({force, bypassThrottle})`: a manual pull-to-refresh (`sync_control.dart`) passes `force: true` — bypasses the per-source `refreshMinutes` throttle AND the ETag/`If-Modified-Since` conditional headers (a stale CDN validator could fake a 304, so a manual refresh must fetch a fresh 200). Resume and cold start pass `bypassThrottle: true` — bypasses the throttle so the refresh is never a no-op, but KEEPS conditional headers (unchanged feeds answer 304; `local.dart` `bypassThrottle` flag, `_get` only drops headers when `forceFetch`). Resume triggers when ≥10 min since `lastSynced` OR `!lastSyncSuccess` (`main.dart`); a failed resume/cold-start sync is retried once after 5 s (`main.dart` / `global.dart`). `refreshMinutes` default is 10 min (was 15; schema v7 migration updates rows still on 15 to 10), 0 = every sync; a throttled source is skipped entirely. Local fetching is progressive: `LocalServiceHandler.fetchItemsIncremental` runs a continuous pool of 6 workers (no fixed batch barrier) and hands every finished source's items to `ItemsModel._insertFetchedItems` right away (DB insert + source/feed model update + UI notify), so a fast source's articles show up without waiting for the slowest/timed-out one; each `_get` has a 10 s timeout (was 20 s). `syncWithService` calls arriving while `syncing` are queued (`_pendingSync`/`_pendingForce`/`_pendingBypassThrottle`) and rerun after the current sync, never dropped; the returned future completes only after the queued run finishes (pull-to-refresh spinner stays for the real refresh), and `_runSync` loops queued runs with `syncing` kept true. A queued `force` pull while a non-force sync is running calls `LocalServiceHandler.abortFetch()` (closes the pooled client so hanging requests fail immediately + bumps `_fetchGeneration` to stop remaining sources and drop late results), so a pull never waits out a dead background/resume sync's timeout (verified: queued force run started 1 ms after abort). Progress: `LocalServiceHandler.fetchTotal/fetchDone/failedSourceIds` (populated in `fetchItemsIncremental`; HTTP non-2xx and exceptions add the sid) flow through `SyncModel.syncDone/syncTotal/failedSources`; `SyncControl` shows 「更新中 x/y」 while refreshing and `SubscriptionItem` shows a red error icon for `failedSources`. `SyncControl` shows a tappable "Sync failed · View error log" row when `!syncing && !lastSyncSuccess`. `StoreKeys.KEEP_ITEMS_DAYS == 0` means never delete on startup. `MainActivity` exposes `permissionGranted` / `openNotificationSettings` on `frlite/bgcheck`; `GeneralPage` surfaces a permission warning when notifications are blocked. `lastSynced` advances only when a request was issued AND at least one source succeeded (`LocalServiceHandler.lastFetchIssuedRequest && lastFetchSucceeded`); an all-failed sync sets `lastSyncSuccess = false` and leaves `lastSynced` untouched so the resume gate retries. There is no periodic timer — an app left open does not refresh on its own.
- **Performance hot paths:** local RSS parsing runs in a background isolate — `lib/utils/feed_parser.dart` (`parseFeed(xmlText, sourceId, limit)`, pure, no app state) is called from `LocalServiceHandler._fetchSource` via `Isolate.run`; keep it off the UI thread. Other measured wins kept: `TimeText` caches `DateFormat` per `locale|pattern`; `ArticleItem` press highlight uses a `ValueNotifier` (only the background `ColoredBox` rebuilds); the feed `SliverChildBuilderDelegate` sets `addAutomaticKeepAlives: false`; `main()` starts `SharedPreferences.getInstance()` and `KyantGlass.precache()` in parallel. `Global._initContents` startup phases measured on M332BF (db 9 ms, expiry cleanup 0 ms, asset server 0 ms, sources 2 ms, feeds 3 ms) — no gain in parallelizing them. The OEM font-weight JNI scan runs in `Isolate.run` on resume (see System font weight). Frame-budget check: a release build can log `SchedulerBinding.addTimingsCallback` to logcat (profile APKs are debug-signed and cannot install over the release APK without uninstalling and losing data); scrolling the feed on M332BF (60 Hz) measured 969 frames with span p99 7.24 ms and 1 frame > 16.7 ms.
- **Search:** IT之家-style standalone `SearchPage` (top bar magnifier in `item_list_page.dart` → `pushNamed('/search')`): autofocus input, keyboard search key, persistent search history (`StoreKeys.SEARCH_HISTORY`, max 10, recent-first, trash icon clears), no trending tags by user decision. Search covers whole visible set on home feed / current source on source page; the legacy filter-sheet search path also still exists and carries the time-range filter (`RSSFeed.searchDays`: 0 = any, 7, 30; reset to 0 when the keyword changes). An empty result shows the no-results state with a "Clear search" action. Result title reads "搜索: keyword", tappable to clear; matched words are highlighted in item title/snippet (`ArticleItem.searchKeyword`). `/search` must be registered BOTH in `MyApp.baseRoutes` and in `HomePage`'s per-tab navigator routes — the home tabs use their own `Navigator`, so registering only globally makes `pushNamed` crash with a null-check.
- **Top bar:** kept as the plain, full-width `ReaderBarBackground` (KyantGlass blur 8 + clip + separator). A progressive-blur / floating-capsule top bar was tried and fully reverted — the user wants the plain IT之家-style bar, not glass. On Android `IosBarLayoutScope.row()` is null so `ReaderSliverNavigationBar` returns the raw bar; verify platform routing before changing top-bar appearance.
- **Navigation:** Named routes defined in `MyApp.baseRoutes` in `main.dart`; **home tabs also have their own navigator** (`HomePage._buildNavigator`) with a separate `routes` map (`/`, `/feed`, `/search`) — any route reachable from a tab page must be registered there too, not only in `baseRoutes`.
- **Localization:** The `S` class in `lib/generated/l10n.dart` — access strings via `S.of(context).keyName`. Source strings are in `lib/l10n/intl_en.arb`.
- **UI packages:** Use `material_ui` and `cupertino_ui` for design widgets. Their localization delegates are separate from the SDK delegates; `MyApp` bridges legacy widgets still used by `modal_bottom_sheet` and `overlay_dialog`.
- **No analysis_options.yaml** — the project uses Flutter's default lint rules.

## Key Conventions

- All Dart source is in `lib/`. The only custom native code is `android/app/src/main/kotlin/.../MainActivity.kt` (applies edge-to-edge on `onCreate`/`onResume`, hosts the `frlite/bgcheck` MethodChannel) and `BgCheck.kt` (background update alarm/receiver, see Background updates). `MainActivity.kt` must not add manual system-bar color calls (see Architecture Notes). iOS has no custom native code.
- Generated localization files (`lib/generated/`) are gitignored. Always run `dart run intl_utils:generate` after changing ARB files.
- The `.gitignore` also excludes `/build/`, `.dart_tool/`, `.flutter-plugins`, and `.flutter-plugins-dependencies`.
- Use `SyncService` enum and `ServiceHandler` abstract class when adding new RSS service integrations.
- `StoreKeys` in `lib/utils/store.dart` defines all SharedPreferences key constants.
- Database schema is in `lib/utils/db.dart` — two tables: `sources` and `items`.

## Hard-won constraints (do not re-litigate)

- **System bars:** Android 15+ enforces a transparent gesture bar — never set status/nav bar colors from Dart or the theme. The real gesture-bar fix was `MediaQuery.removePadding(removeBottom: true)` around `CupertinoTabScaffold` so the list paints to the physical bottom; earlier attempts (transparent `windowBackground`, removing `SystemChrome` colors) were dead ends. Standard launch screen (opaque bg + logo) is intentional.
- **Visual verification:** always crop/zoom screenshots or read pixels with a script; judging from thumbnails caused repeated misdiagnoses. For top-bar changes first check platform routing (`IosBarLayoutScope.row()` is null on Android).
- **RSS dates:** parse with `DateTime.utc(...)`, then `subtract(offset).toLocal()`; recognize named zones (GMT/UTC/EST/...). `DateTime(...)` is local time and silently shifts GMT feeds by 8h. Verify in Dart, not Python.
- **Do not add `file_picker`** to this old project — repeated AGP/Kotlin/AAR conflicts; OPML file import instead uses the platform `ACTION_OPEN_DOCUMENT` picker in `MainActivity.kt` (`frlite/bgcheck` channel method `pickOpmlText`, 2 MB read limit), with a paste-XML fallback in `opml_page.dart`.
- **No structural swap of the home large-title bar** (`CupertinoSliverNavigationBar` → `SliverToBoxAdapter`): it breaks collapse/glass/hero behavior and was rejected.
- **Traffic/perf claims:** measure before optimizing. XML parse is ~24ms/feed; network dominates. The UI runs at ~109fps/P50 5ms — no "100x" headroom exists. Prefer ponytail-style minimal fixes.
- **In-app browser theme:** in-reader link navigations (e.g. IT之家's comment "展开" page `m.ithome.com/comment/spread/`) open through url_launcher's `WebViewActivity` when `inAppBrowser` is on (`_onNavigate` in `article_page.dart`). On Android 13+ WebView derives `prefers-color-scheme` from the activity theme's `android:isLightTheme`; the plugin's manifest declares the framework dark `Theme.NoTitleBar.Fullscreen`, so publisher pages rendered dark even in light mode. `AndroidManifest.xml` overrides that activity with `@style/InAppBrowserTheme` (`tools:replace="android:theme"`): light in `values/styles.xml`, dark in `values-night/styles.xml`. Do not remove that override.
- **Push:** use the Git Data API (`gh api`); git push is unreliable here. Windows `core.autocrlf` makes `git status`/`git diff` noisy — compare with `git hash-object --no-filters` or `git diff -w`; local git HEAD may lag remote, so never read release state from local git.

## Validation Checklist

Before submitting changes, always verify:

1. `flutter pub get` succeeds
2. `dart run intl_utils:generate` succeeds (if ARB files were changed)
3. `flutter analyze` introduces **no new** warnings or errors
