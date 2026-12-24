# Repo, Build & Release Model

> **The #1 rule:** `Suwayomi/Suwayomi-Tsumiru` `main` is the canonical source of truth. **Before building, branching, or releasing, run `git fetch origin` and verify your local base against `origin/main` and the latest GitHub release.** Building on a stale base produces an app missing the in-app branding, version, and fixes that shipped in the latest release.

## Remotes & branch model

Tsumiru is its **own application** published at `Suwayomi/Suwayomi-Tsumiru` inside the Suwayomi org. It descends from Tachidesk-Sorayomi (kept for attribution and the occasional upstream sync), but the project lives and ships on its own now.

| Remote | URL | Role |
|---|---|---|
| `origin` | `github.com/Suwayomi/Suwayomi-Tsumiru` | **The app — canonical.** A fresh `git clone` / `gh repo clone` lands here; `main` and releases are ground truth |
| `upstream` | `github.com/Suwayomi/Tachidesk-Sorayomi` | Optional remote for the project Tsumiru descends from (attribution / occasional sync) |
| `ariqpradipa` | `github.com/ariqpradipa/Tachidesk-Sorayomi` | Optional remote for the author of adopted reader PR #362 |

**Workflow:** Tsumiru uses **pull requests** (public project). Branch off `main`, open a PR, let CI gate it, then merge. Branch and commit names are plain/human — no `feat/`-style prefixes. Push/PR-create/merge happen on `origin`.

## Version scheme

`pubspec.yaml`: `version: 0.8.5+41`

- **Public version** (`0.8.5`) matches the release tag line (`v0.8.5`). Release tags carry a `v` prefix; the pubspec version does not.
- **Build number** (`+41`) is a monotonically increasing integer (inherited from the upstream `0.6.4+N` series). It MUST increase on every build pushed to a device — Android rejects a same-or-lower build number as a downgrade. CI does not enforce this; bump it manually before tagging.

## Release flow

A release is **maintainer-initiated as a draft, then auto-published once every platform builds:**

1. `gh release create vX.Y.Z --target <sha> --notes-file notes.md --draft` — create the draft with its notes.
2. `git tag vX.Y.Z <sha> && git push origin vX.Y.Z` — the tag push fires two workflows in parallel.

**`release-fork.yml`** (primary release builder) — Flutter read from `.fvmrc` (currently 3.44.6). A **6-job** build matrix (`fail-fast: false`):

| Job | Runner | Output |
|---|---|---|
| android | ubuntu-latest | 4 APKs (universal + arm64-v8a + armeabi-v7a + x86_64), debug-keystore signed via repo secrets so upgrades stay clean |
| linux | ubuntu-latest | AppImage + `.zsync` (fastforge, then repacked by appimagetool with `gh-releases-zsync` update info) |
| web | ubuntu-latest | `*-web.zip` |
| macos | macos-latest | `.app` zip (+ `appcast.xml` on stable tags once Sparkle is configured) |
| ios | macos-latest | **unsigned** `.ipa` (no Apple Developer account; users re-sign via AltStore / SideStore / TrollStore) |
| windows | **windows-2022** (pinned, not `latest`) | `*-windows-x64.zip` |

- Each platform attaches its artifact to the **draft** release (guarded by `startsWith(github.ref, 'refs/tags/')`). A separate **`publish`** job flips the draft to published (`--latest`) only after all six builds succeed — and refuses to publish if the release notes are empty, so an incomplete or blank release never goes public. A failed platform leaves the release a draft. On publish it best-effort triggers a `tsumiru.app` rebuild so the new release shows immediately.
- **Weekly dry run:** a Monday 06:00 UTC cron builds all platforms with no tag ref — it catches iOS/macOS breakage before release day (the PR check builds only a single platform) and, without a tag, skips the attach + publish steps entirely.
- Android signing secrets: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`.
- Linux build deps: `clang cmake ninja-build pkg-config libgtk-3-dev libx11-dev libblkid-dev liblzma-dev libsecret-1-dev libjsoncpp-dev libavif-dev` (libsecret + jsoncpp needed for `flutter_secure_storage_linux`; libavif-dev provides the `tsumiru_avif` shim's build and link dependencies).

**Linux AVIF decoder shim** (`linux/tsumiru_avif.{cc,h}` → `bundle/lib/libtsumiru_avif.so`): app-owned shared library built against the system libavif (`pkg-config libavif`) and loaded by the Dart worker. Decodes the first frame only, applies clap/irot/imir, encodes PNG with GdkPixbuf. Bounds: 64 MP, 131072 px per side, `maxThreads<=2`. Linux archives and AppImages bundle libavif; Flatpak uses the runtime copy. Bundled deps sit next to the shim (RPATH `$ORIGIN`, glibc/GTK stack excluded); Flatpak sets `TSUMIRU_BUNDLE_AVIF_DEPS=0`.

**`flatpak.yml`** (self-hosted Flatpak repo → GitHub Pages) — three sequential jobs: build a Linux bundle for each app ID, package + GPG-sign in the `freedesktop:25.08` flatter container, deploy to Pages at `flatpak.tsumiru.app` (the app repo's own Pages behind Cloudflare, so update checks are countable; the old `suwayomi.github.io/Suwayomi-Tsumiru` URLs 301 there, so existing remotes keep working uncounted-then-counted through the redirect; the docs site lives at `tsumiru.app`, served from `tsumiru-app/tsumiru-app.github.io` behind Cloudflare). Needs secrets `FLATPAK_GPG_PRIVATE_KEY` + `FLATPAK_GPG_KEY_ID`. Both `app.tsumiru.Tsumiru` (new Flatpak installs) and `io.github.aaronbamblett.tsumiru` (existing Flatpak installs) are published forever to the same repo and branch with the same GPG key, with release entries and flatpakrefs for both. Linux builds default to the legacy ID, preserving AppImage/deb data paths; only the new-ID Flatpak bundle sets `TSUMIRU_APPLICATION_ID=app.tsumiru.Tsumiru`, and no data, settings or logins are migrated.

## macOS renderer workaround

The macOS Runner sets `FLTEnableImpeller=false` in `Info.plist` to use Flutter's
fallback renderer. Flutter 3.47.7 can return a cached back buffer with the wrong
size during window resizing, causing a null texture dereference in
`impeller::Canvas::SetupRenderPass`. The upstream fix is tracked in
[Flutter PR #192522](https://github.com/flutter/flutter/pull/192522) and
[issue #185394](https://github.com/flutter/flutter/issues/185394). Remove the
override after the pinned Flutter version includes the fix and repeated window
resizing passes on macOS. Other platforms retain their renderer defaults.

## CI quality gates

**`fdroid-check.yml`** builds the reproducible F-Droid APKs on `ubuntu-latest` (`tool/build_fdroid_apks.sh`), signs them with a throwaway key via `.github/scripts/sign-fdroid-apks.sh`, and rebuilds and verifies them inside `debian:trixie-slim` with `fdroidserver` (`fdroid lint -f`, `fdroid build`, `fdroid scanner`, and `common.verify_apks`). On tagged releases, `release-fork.yml`'s `build-fdroid` job signs the three F-Droid APKs with `NEW_KEYSTORE_*` and uploads them to a draft release on `tsumiru-app/fdroid-releases` (`FDROID_RELEASE_TOKEN`), which `publish` flips live alongside the main release so Obtainium users on `Suwayomi/Suwayomi-Tsumiru` never see duplicate APKs. `android/app/build.gradle` omits the Play dependency metadata block from APKs (`dependenciesInfo { includeInApk = false }`) and applies `signingConfigs.release` only when `android/key.properties` is present so F-Droid can produce unsigned APKs for byte-for-byte comparison.

**`flathub-check.yml`** regenerates the Flathub manifest for the tested commit, builds offline in the Freedesktop 26.08 sandbox, lints the manifest and repository, and uploads `flathub-manifest` on relevant PRs, release tags and manual runs.

**`pr-checks.yml`** runs on every PR to `main`: `flutter pub get → flutter gen-l10n → build_runner build → flutter analyze → flutter test`. Analyze runs with `--no-fatal-warnings --no-fatal-infos`, so only real errors (or a failing test) block the merge — the repo's inherited warnings/infos are reported but don't gate. This is the safety net that keeps a broken build from merging.

## Automated dependency updates (Renovate)

**`renovate.yml`** runs self-hosted Renovate weekly (Mondays 06:00 UTC) and on demand, opening small, CI-gated PRs to keep dependencies current. It authenticates with a fine-grained PAT in the `RENOVATE_TOKEN` secret — not the default `GITHUB_TOKEN`, whose PRs wouldn't trigger `pr-checks.yml`. Config lives in `renovate.json` + `.github/renovate-global.js`. This is the mechanism that cleared the dependency backlog and drove the Riverpod 3 / freezed 3 / graphql_codegen 3 / go_router 17 migration.

## Codegen — what regenerates and when

Every CI build step runs, before building:

```bash
flutter pub get
flutter gen-l10n
dart run build_runner build --delete-conflicting-outputs
```

`build_runner` regenerates: `*.g.dart` (riverpod_generator, json_serializable, go_router_builder), `*.freezed.dart` (freezed), and `*.graphql.dart` (graphql_codegen). `flutter gen-l10n` regenerates `lib/src/l10n/generated/` from the ARB files (`l10n.yaml`: `synthetic-package: false`). `flutter_native_splash` / `flutter_launcher_icons` / `flutter_gen` (`lib/src/constants/gen/`) are NOT run in the build — flutter_gen was dropped from the pipeline (incompatible with build_runner_core 9.x on Dart 3.9), so `gen/assets.gen.dart` is committed and treated as source, alongside the committed splash/icon outputs.

`analysis_options.yaml` excludes generated files; adds `prefer_relative_imports` and `directives_ordering`; suppresses `invalid_annotation_target` (common with freezed/riverpod).

## Pinned git dependencies (instability vectors)

- `scrollable_positioned_list` → `github.com/yakagami/scrollable_positioned_list@4641e83` (fork exposing `ScrollOffsetController.position`, needed for pinch-zoom coordination). The reader will not compile against the pub.dev package.
- `flutter_android_volume_keydown` → `github.com/DattatreyaReddy/flutter_android_volume_keydown` (floating HEAD, no ref pinned).

## Local build / run

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter run -d chrome      # web (no native toolchain needed)
flutter run -d linux       # native Linux desktop (requires cmake/ninja/GTK dev libs)
flutter build apk --debug  # local Android APK
```

## macOS Sparkle updates (app side)

macOS in-app updates use Sparkle 2.10.1's standard UI. The framework comes from a local podspec (`macos/Sparkle.podspec`) pinning the official distribution archive by URL and SHA256; App Sandbox is disabled so Tsumiru can run a downloaded local JRE/Suwayomi-Server (direct distribution, not Mac App Store), so Sparkle launches updates without the sandboxed installer XPC service. CocoaPods trunk tops out at 2.9.6, so the podspec is what provides 2.10.1. The native controller (`MainFlutterWindow.swift`) starts only when the built `Info.plist` carries an HTTPS `SUFeedURL` and a base64 32-byte `SUPublicEDKey`; otherwise the GitHub update flow runs unchanged. `SUEnableAutomaticChecks` stays `NO` so Sparkle never schedules checks on its own; Dart pushes the **Check for updates on launch** setting over the `tsumiru/sparkle_updater` channel and the About screen tries the native check first with GitHub fallback. Local builds stay unconfigured with the empty defaults in `AppInfo.xcconfig`. The release workflow activates the feed when the `MACOS_SPARKLE_PRIVATE_KEY` secret alone is non-empty: it writes the feed URL (`https://github.com/Suwayomi/Suwayomi-Tsumiru/releases/latest/download/appcast.xml`, `//` escaped as `/$()/`) and the `SPARKLE_PUBLIC_KEY` workflow env to the gitignored `macos/Flutter/ephemeral/Sparkle.xcconfig`, marks the run configured, and verifies `SUFeedURL` in the built `Info.plist` byte-for-byte. With no secret the macOS build ships without in-app updates and the appcast step is skipped. Signing preserves entitlements on nested `*.xpc`/`*.app` bundles and the main app (the entitlements file holds an unexpanded `$(PRODUCT_BUNDLE_IDENTIFIER)` only Xcode resolves). On stable release tags the workflow runs Sparkle's `generate_appcast` into `dist/appcast.xml` (uploaded with the other assets); elsewhere it only signs the zip and re-verifies the signature as a dry run.

## Google Play distribution mode

`lib/src/constants/app_distribution.dart` reads the compile-time boolean
`TSUMIRU_GOOGLE_PLAY`, which defaults to `false`. Pass the define explicitly to
build a Play variant. The same constant applies to the UI and headless worker;
no installer lookup is needed. Dart documents the [compile-time declaration and
Flutter flag](https://dart.dev/libraries/core/environment-declarations).

After the normal dependency and code-generation steps above:

```bash
flutter test
flutter test --dart-define=TSUMIRU_GOOGLE_PLAY=true test/src/features/about/play_distribution_test.dart test/offline/background/background_schedule_test.dart
flutter build appbundle --release --dart-define=TSUMIRU_GOOGLE_PLAY=true
```

The AAB command uses the existing Android release signing configuration. Configure
the intended upload key and complete Play App Signing enrollment separately
before uploading a bundle. A debug-signed bundle is not a Play release artifact.
The define does not change the package ID, version or existing GitHub APK workflow.

## Sideload self-update switch

GitHub release APKs carry `REQUEST_INSTALL_PACKAGES` and the real
`AppUpdateChannel` so the update dialog can download the APK and open Android's
installer. The switch is the `tsumiru.selfUpdate` Gradle project property, and
only `release-fork.yml` passes it
(`--android-project-arg=tsumiru.selfUpdate=true` on both `flutter build apk`
commands, followed by an `aapt2 dump permissions` guard step that fails the job
unless the universal APK lists the permission). `android/app/build.gradle`
fails closed: with the property it merges `src/sideload/AndroidManifest.xml`
(permission only) and compiles `src/sideload/kotlin`; without it, every other
build (Play AAB, debug, IDE) compiles the no-op stub in `src/store/kotlin`,
which registers nothing, so the Dart gate stays shut.

Never pass the property to an AAB build. Before each Play upload, confirm the
permission is absent from the bundle:

```bash
bundletool dump manifest --bundle build/app/outputs/bundle/release/app-release.aab | grep -c REQUEST_INSTALL_PACKAGES
# want: 0
```

For side-by-side device testing, the existing Gradle `devBuild` property selects
Tsumiru Dev (`io.github.aaronbamblett.tsumiru.dev`):

```bash
ORG_GRADLE_PROJECT_devBuild=1 flutter build apk --debug --dart-define=TSUMIRU_GOOGLE_PLAY=true
```

Omit the define for ordinary distribution behavior. Rebuild when switching modes;
the value is fixed at compilation, including in background isolates.

Windows portable releases use a second fail-closed define, `TSUMIRU_SELF_UPDATE` (`isSelfUpdateBuild`), which only `release-fork.yml` sets on the Windows build. The update flow is described in [other-features.md](other-features.md).
