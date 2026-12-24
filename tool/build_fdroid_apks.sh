#!/usr/bin/env bash
set -euo pipefail

SQLITE_URL="https://sqlite.org/2026/sqlite-amalgamation-3540100.zip"
SQLITE_SHA256="0a9c8e34352dad46006aa82836d5383bff9dc6bc9ce5a60553c05aa30e6ad1f9"
MAL_CLIENT_ID="f1a45d9f5e88ec92a5cd0b663a3c64d3"
NDK_VERSION="28.2.13676358"

OUT_DIR="dist"
TAG=""
ABIS=("armeabi-v7a" "arm64-v8a" "x86_64")

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT_DIR="$2"; shift 2 ;;
    --tag) TAG="$2"; shift 2 ;;
    --abi) ABIS=("$2"); shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

[[ ! -f android/key.properties ]] || { echo "ERROR: android/key.properties present; F-Droid build must produce unsigned APKs" >&2; exit 1; }

BASE_VERCODE="$(sed -n -E 's/^version:[[:space:]]*[0-9.]+\+([0-9]+).*/\1/p' pubspec.yaml)"
VERSION_NAME="$(sed -n -E 's/^version:[[:space:]]*([0-9.]+)\+.*/\1/p' pubspec.yaml)"
[[ -n "$BASE_VERCODE" && -n "$VERSION_NAME" ]] || { echo "Failed to parse pubspec.yaml version" >&2; exit 1; }
[[ -n "$TAG" ]] || TAG="v${VERSION_NAME}"

SDK_ROOT="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
[[ -n "$SDK_ROOT" && -d "$SDK_ROOT" ]] || { echo "ANDROID_HOME / ANDROID_SDK_ROOT not set" >&2; exit 1; }
SDKMANAGER="$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager"
missing_pkgs=()
[[ -d "$SDK_ROOT/platforms/android-37.0" ]] || missing_pkgs+=("platforms;android-37.0")
[[ -d "$SDK_ROOT/cmake/3.22.1" ]] || missing_pkgs+=("cmake;3.22.1")
[[ -d "$SDK_ROOT/ndk/$NDK_VERSION" ]] || missing_pkgs+=("ndk;$NDK_VERSION")
if [[ ${#missing_pkgs[@]} -gt 0 && -x "$SDKMANAGER" ]]; then
  { yes || true; } | "$SDKMANAGER" "${missing_pkgs[@]}" >/dev/null
fi
NDK_DIR="$SDK_ROOT/ndk/$NDK_VERSION"
[[ -d "$NDK_DIR" ]] || { echo "NDK $NDK_VERSION not found at $NDK_DIR" >&2; exit 1; }
export ANDROID_NDK_HOME="$NDK_DIR"
export ANDROID_NDK_ROOT="$NDK_DIR"
export PUB_CACHE="$ROOT/.pub-cache"

PUBSPEC_BAK="$(mktemp)"
cp pubspec.yaml "$PUBSPEC_BAK"
cleanup() {
  cp "$PUBSPEC_BAK" pubspec.yaml
  rm -f "$PUBSPEC_BAK" sqlite.zip
  rm -rf third_party/sqlite
}
trap cleanup EXIT

curl -fsSL --retry 3 -o sqlite.zip "$SQLITE_URL"
echo "$SQLITE_SHA256  sqlite.zip" | sha256sum -c -
mkdir -p third_party/sqlite
unzip -q -j sqlite.zip '*/sqlite3.c' -d third_party/sqlite
rm -f sqlite.zip

printf '\nhooks:\n  user_defines:\n    sqlite3:\n      source: source\n      path: third_party/sqlite/sqlite3.c\n' >> pubspec.yaml

flutter config --no-analytics
flutter pub get --enforce-lockfile
flutter gen-l10n
dart run build_runner build --delete-conflicting-outputs

aapt2_candidates=()
for candidate in "$SDK_ROOT"/build-tools/*/aapt2; do
  [[ -x "$candidate" ]] && aapt2_candidates+=("$candidate")
done
[[ ${#aapt2_candidates[@]} -gt 0 ]] || { echo "aapt2 not found under $SDK_ROOT/build-tools" >&2; exit 1; }
AAPT2="$(printf '%s\n' "${aapt2_candidates[@]}" | sort -V | tail -n 1)"
mkdir -p "$OUT_DIR"

for abi in "${ABIS[@]}"; do
  case "$abi" in
    armeabi-v7a) target="android-arm";   vercode=$((BASE_VERCODE * 10 + 1)) ;;
    arm64-v8a)   target="android-arm64"; vercode=$((BASE_VERCODE * 10 + 2)) ;;
    x86_64)      target="android-x64";   vercode=$((BASE_VERCODE * 10 + 3)) ;;
    *) echo "Unsupported ABI: $abi" >&2; exit 2 ;;
  esac

  rm -rf build/app build/native_assets

  flutter build apk --release --split-per-abi --target-platform="$target" \
    -P force-version-code-ignoring-abi=true \
    --build-number="$vercode" \
    --dart-define=TSUMIRU_GOOGLE_PLAY=true \
    --dart-define="MAL_CLIENT_ID=$MAL_CLIENT_ID"

  apk="build/app/outputs/flutter-apk/app-${abi}-release.apk"
  [[ -f "$apk" ]] || { echo "Missing built APK: $apk" >&2; exit 1; }

  perms="$("$AAPT2" dump permissions "$apk")"
  if grep -q 'android.permission.REQUEST_INSTALL_PACKAGES' <<< "$perms"; then
    echo "ERROR: REQUEST_INSTALL_PACKAGES present in F-Droid APK $apk" >&2
    exit 1
  fi
  dex_dir="$(mktemp -d)"
  unzip -q -o "$apk" 'classes*.dex' -d "$dex_dir"
  if grep -a -F -q 'application/vnd.android.package-archive' "$dex_dir"/classes*.dex; then
    rm -rf "$dex_dir"
    echo "ERROR: sideload install channel present in F-Droid APK $apk" >&2
    exit 1
  fi
  rm -rf "$dex_dir"
  badging="$("$AAPT2" dump badging "$apk")"
  if ! grep -q "versionCode='${vercode}'" <<< "$badging"; then
    echo "ERROR: expected versionCode='${vercode}' in $apk" >&2
    exit 1
  fi

  dest="$OUT_DIR/tsumiru-${TAG}-fdroid-${abi}.apk"
  cp "$apk" "$dest"
  sha256sum "$dest"
done
