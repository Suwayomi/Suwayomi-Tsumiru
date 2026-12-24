#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=.github/scripts/apksigner-common.sh
source "$SCRIPT_DIR/apksigner-common.sh"

[[ $# -gt 0 ]] || fail 'Usage: sign-fdroid-apks.sh <apk>...'
for variable in NEW_KEYSTORE NEW_KEYSTORE_PASSWORD NEW_KEY_ALIAS NEW_KEY_PASSWORD NEW_CERT_SHA256; do
  [[ -n ${!variable:-} ]] || fail "Missing environment variable: $variable"
done
[[ $NEW_CERT_SHA256 =~ ^[0-9a-f]{64}$ ]] || fail "NEW_CERT_SHA256 must be 64 lowercase hex characters"

resolve_apksigner

for apk in "$@"; do
  [[ -f $apk ]] || fail "APK not found: $apk"
  # --alignment-preserved keeps AGP's zip layout intact for F-Droid's apksigcopier.
  "$APKSIGNER" sign \
    --alignment-preserved \
    --ks "$NEW_KEYSTORE" --ks-key-alias "$NEW_KEY_ALIAS" \
    --ks-pass env:NEW_KEYSTORE_PASSWORD --key-pass env:NEW_KEY_PASSWORD \
    --v1-signing-enabled false --v2-signing-enabled true \
    --v3-signing-enabled true --v4-signing-enabled false "$apk"

  output=$("$APKSIGNER" verify --print-certs -v "$apk" 2>&1) || {
    printf '%s\n' "$output" >&2
    fail "$apk: apksigner verify failed"
  }
  printf '%s\n' "$output"
  require_line "$apk" "$output" 'Number of signers: 1'
  require_all_signer_certificates "$apk" "$output" "$NEW_CERT_SHA256"
  require_line "$apk" "$output" 'Verified using v1 scheme (JAR signing): false'
  require_line "$apk" "$output" 'Verified using v2 scheme (APK Signature Scheme v2): true'
  require_line "$apk" "$output" 'Verified using v3 scheme (APK Signature Scheme v3): true'
  require_line "$apk" "$output" 'Verified using v4 scheme (APK Signature Scheme v4): false'
  printf 'PASS: %s signed cleanly with v2+v3 single key %s\n' "$apk" "$NEW_CERT_SHA256"
done
