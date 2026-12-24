#!/usr/bin/env bash

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

resolve_apksigner() {
  if [[ -z ${APKSIGNER:-} ]]; then
    APKSIGNER=apksigner
    if [[ -n ${ANDROID_HOME:-} && -d $ANDROID_HOME/build-tools ]]; then
      local candidates=() candidate
      for candidate in "$ANDROID_HOME"/build-tools/*/apksigner; do
        [[ ! -x $candidate ]] || candidates+=("$candidate")
      done
      if [[ ${#candidates[@]} -gt 0 ]]; then
        APKSIGNER=$(printf '%s\n' "${candidates[@]}" | sort -V | tail -n 1)
      fi
    fi
  fi
  command -v "$APKSIGNER" >/dev/null || fail "apksigner not found: $APKSIGNER"
}

require_line() {
  local apk=$1 output=$2 expected=$3
  grep -Fxq -- "$expected" <<< "$output" || fail "$apk: expected $expected"
}

SIGNER_SHA256_PREFIX='(Signer #1|V[0-9.]+ Signer:) certificate SHA-256 digest: '

require_signer_certificate() {
  local apk=$1 output=$2 expected=$3
  [[ $(grep -Ec "^$SIGNER_SHA256_PREFIX" <<< "$output") == 1 ]] ||
    fail "$apk: expected exactly one signer certificate"
  grep -Eq "^$SIGNER_SHA256_PREFIX$expected$" <<< "$output" ||
    fail "$apk: expected signer certificate SHA-256 digest: $expected"
}

require_all_signer_certificates() {
  local apk=$1 output=$2 expected=$3 matches mismatches
  matches=$(grep -Ec "^$SIGNER_SHA256_PREFIX" <<< "$output" || true)
  [[ $matches -ge 1 ]] || fail "$apk: no signer certificate SHA-256 digest found"
  mismatches=$(grep -E "^$SIGNER_SHA256_PREFIX" <<< "$output" | grep -Ev "^$SIGNER_SHA256_PREFIX$expected$" || true)
  [[ -z $mismatches ]] || fail "$apk: unexpected signer certificate digest:"$'\n'"$mismatches"
}
