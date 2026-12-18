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
# hub.env. Unset, the package is content-free and asks at first run.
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

if [[ -n ${ANDROID_KEY_BASE64:-} ]]; then
  printf '%s' "$ANDROID_KEY_BASE64" | tr -d '\r\n' | base64 -d >"$keystore"
  chmod 600 "$keystore"
  # The keys file has one password entry: it signs the keystore and the key
  # inside it.
  export FORGE_ANDROID_KEYSTORE="$keystore"
  export FORGE_ANDROID_KEYSTORE_PASSWORD="${ANDROID_KEY_PASSWORD:-}"
  export FORGE_ANDROID_KEY_ALIAS="${ANDROID_KEY_ALIAS:-}"
  export FORGE_ANDROID_KEY_PASSWORD="${ANDROID_KEY_PASSWORD:-}"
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
bash "$workspace/forge/platforms/mobile/scripts/build-app.sh" "$BUNDLE_ID" "$APP_NAME" \
  "${build_args[@]}"

mkdir -p "$out"
cp "$workspace/forge/platforms/mobile/dist/$APP_SLUG-release.apk" \
  "$out/$APP_NAME-android-${target%%-*}.apk"
printf 'package-android: %s\n' "$out/$APP_NAME-android-${target%%-*}.apk"
