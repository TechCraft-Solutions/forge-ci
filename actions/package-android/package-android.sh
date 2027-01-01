#!/usr/bin/env bash
#
# package-android.sh - build the release APK for a Forge app with Forge's
# mobile packaging workspace (forge/platforms/mobile).
#
# The workspace must already hold:
#   <app dir>/            the app checkout (content under schemas_db/)
#   forge/                the Forge engine, with platforms/mobile
# and the runner must provide JDK 21, the Android SDK + NDK, Rust with the
# Android targets and dioxus-cli (the action installs dx when it is missing).
#
# Signing: when ANDROID_KEY_BASE64 is set the keystore is decoded into
# $RUNNER_TEMP, the forge signing variables are exported and the APK is
# signed; otherwise an unsigned APK is built with a warning.
#
# Deployment hub: FORGE_HUB_URI/FORGE_HUB_DATABASE (or HUB_CONFIG, a KEY=VALUE
# file) are forwarded to the mobile build, which embeds them as the package's
# hub.env. Unset, a dev build (the default) points at the local authoring
# server on 27018 and a prod build (FORGE_BUILD_MODE=prod) fails: a release
# must never ship asking for the address at first run.
#
# Output: <app dir>/<out>/<AppName>-android-<arch>.apk

set -euo pipefail

: "${APP_SLUG:?APP_SLUG is required}"
: "${APP_NAME:?APP_NAME is required}"
: "${BUNDLE_ID:?BUNDLE_ID is required}"

workspace=$(cd -- "${GITHUB_WORKSPACE:-$(pwd -P)}" && pwd -P)
app_dir=$(cd -- "$workspace/${APP_DIR:-app}" && pwd -P)
content=${CONTENT_DIR:-schemas_db}
[[ $content == /* ]] || content=$app_dir/$content
# `bundle` (default) embeds schemas_db in the package; `hub` builds the
# production package with NO content - the program pulls its tree from the
# Forge hub on first run.
content_mode=${CONTENT_MODE:-bundle}
mode=${FORGE_BUILD_MODE:-dev}
if [[ $mode == prod && $content_mode == hub && -z ${FORGE_HUB_URI:-} && -z ${HUB_CONFIG:-} ]]; then
  echo "package-android: FORGE_BUILD_MODE=prod needs FORGE_HUB_URI (or HUB_CONFIG): a content-free APK must carry the hub it was built for" >&2
  exit 2
fi
out=${OUT:-dist}
[[ $out == /* ]] || out=$app_dir/$out
target=${ANDROID_TARGET:-aarch64-linux-android}
ndk_version=${ANDROID_NDK_VERSION:?ANDROID_NDK_VERSION is required}
keystore=${RUNNER_TEMP:-/tmp}/$APP_SLUG-release.jks

sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
[[ -n $sdk ]] || {
  echo "package-android: ANDROID_HOME/ANDROID_SDK_ROOT is not set" >&2
  exit 2
}
export ANDROID_NDK_HOME="$sdk/ndk/${ndk_version}"

signed=0
if [[ -n ${ANDROID_KEY_BASE64:-} ]]; then
  printf '%s' "$ANDROID_KEY_BASE64" | tr -d '\r\n' | base64 -d >"$keystore"
  chmod 600 "$keystore"
  # Signing is done on the finished APK with apksigner (below), not by dx:
  # dx resolves the jks_file from Dioxus.toml relative to its Android target
  # dir, so an absolute keystore path becomes a doubled path that Gradle
  # cannot find (validateSigningRelease fails).
  signed=1
else
  echo "::warning::ANDROID_KEY_BASE64 is not set; building an unsigned APK"
fi

build_args=(--release --target "$target")
if [[ $content_mode == hub ]]; then
  build_args+=(--no-content)
else
  build_args+=(--content-dir "$content")
fi
if [[ -n ${HUB_CONFIG:-} ]]; then
  build_args+=(--hub-config "$HUB_CONFIG")
fi
# The app owns its launcher icon (packaging/android/res in its checkout).
# An older pinned forge revision does not know --icon-dir, so the checked-out
# build-app's own help is probed: a stale pin degrades to the default dx icon
# with a warning instead of failing the whole APK build.
if [[ -d $app_dir/packaging/android/res ]]; then
  if bash "$workspace/forge/platforms/mobile/scripts/build-app.sh" --help 2>&1 | grep -- '--icon-dir' >/dev/null; then
    build_args+=(--icon-dir "$app_dir/packaging/android/res")
  else
    echo "::warning::the pinned forge build-app.sh does not support --icon-dir; the APK keeps the default dx icon (bump FORGE_REF to package the app icon)"
  fi
fi
bash "$workspace/forge/platforms/mobile/scripts/build-app.sh" "$BUNDLE_ID" "$APP_NAME" \
  "${build_args[@]}"

mkdir -p "$out"
apk="$out/$APP_NAME-android-${target%%-*}.apk"
cp "$workspace/forge/platforms/mobile/dist/$APP_SLUG-release.apk" "$apk"

if ((signed)); then
  apksigner=$(find "$sdk/build-tools" -maxdepth 2 -type f -name apksigner | sort -V | tail -n 1)
  [[ -n $apksigner ]] || {
    echo "package-android: apksigner not found under $sdk" >&2
    exit 2
  }
  zipalign=$(dirname -- "$apksigner")/zipalign
  [[ -x $zipalign ]] || {
    echo "package-android: zipalign not found beside $apksigner" >&2
    exit 2
  }
  aligned=$apk.aligned
  "$zipalign" -p -f 4 "$apk" "$aligned"
  # One password entry in the keys file: it signs the keystore and the key.
  "$apksigner" sign --ks "$keystore" --ks-key-alias "${ANDROID_KEY_ALIAS:-}" \
    --ks-pass "pass:${ANDROID_KEY_PASSWORD:-}" \
    --key-pass "pass:${ANDROID_KEY_PASSWORD:-}" \
    --out "$apk" "$aligned"
  rm -f "$aligned"
fi
printf 'package-android: %s\n' "$apk"
