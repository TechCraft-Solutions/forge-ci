#!/usr/bin/env bash
#
# verify-apk.sh - verify the signature of a packaged APK.
#
# A signed APK (the keystore package-android.sh wrote exists) is checked with
# apksigner; an unsigned one is reported and skipped.

set -euo pipefail

: "${APP_SLUG:?APP_SLUG is required}"
: "${APP_NAME:?APP_NAME is required}"

workspace=$(cd -- "${GITHUB_WORKSPACE:-$(pwd -P)}" && pwd -P)
app_dir=$(cd -- "$workspace/${APP_DIR:-app}" && pwd -P)
out=${OUT:-dist}
[[ $out == /* ]] || out=$app_dir/$out
target=${ANDROID_TARGET:-aarch64-linux-android}
apk=$out/$APP_NAME-android-${target%%-*}.apk
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}

if [[ -f ${RUNNER_TEMP:-/tmp}/$APP_SLUG-release.jks ]]; then
  sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
  [[ -n $sdk ]] || {
    echo "verify-apk: ANDROID_HOME/ANDROID_SDK_ROOT is not set" >&2
    exit 1
  }
  apksigner=$(find "$sdk/build-tools" -maxdepth 2 -type f -name apksigner | sort -V | tail -n 1)
  [[ -n $apksigner ]] || {
    echo "verify-apk: apksigner not found under $sdk" >&2
    exit 1
  }
  "$apksigner" verify --print-certs "$apk" | head -n 4
  echo "APK is signed."
else
  echo "Unsigned build (no signing secrets); skipping verification."
fi
