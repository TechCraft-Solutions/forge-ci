#!/usr/bin/env bash
#
# package-macos.sh - build the macOS release packages for a Forge app.
#
# Produces, under --out (default dist/):
#   <AppName>.app                              the application bundle
#   <AppName>-<version>-macos-universal.dmg     drag-to-Applications disk image
#   <AppName>-<version>-macos-universal.zip     zipped bundle
#
# The bundle layout:
#   <AppName>.app/Contents/MacOS/<AppName>          launcher (seeds content)
#   <AppName>.app/Contents/MacOS/<slug>-bin         the compiled thin shell
#   <AppName>.app/Contents/Resources/schemas_db/    app content
#   <AppName>.app/Contents/Resources/content-version
#   <AppName>.app/Contents/Resources/<slug>.icns    app icon
#   <AppName>.app/Contents/Info.plist
#
# --binary may be a universal binary (lipo of the arm64 and x86_64 builds).
# App files default to the conventional paths and can be overridden with
# LAUNCHER.
#
# Usage: package-macos.sh [--binary PATH] [--content DIR] [--out DIR]
#                         [--version VERSION] [--dry-run]

set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=../shared/package-common.sh
source "$script_dir/../shared/package-common.sh"
parse_package_args "$@"
require_inputs

launcher=$(app_file "${LAUNCHER:-}" "packaging/launcher/$APP_SLUG-launcher.sh")
icon=$(app_file "${ICON:-}" "packaging/$APP_SLUG.icns")

app=$out/$app_name.app
dmg_root=$out/macos-dmg
dmg=$out/$app_name-${version}-macos-universal.dmg
zip=$out/$app_name-${version}-macos-universal.zip
short_version=${version%%-*}

run rm -rf "$app" "$dmg_root" "$dmg" "$zip"
run mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
run install -m 755 "$binary" "$app/Contents/MacOS/$APP_SLUG-bin"
run install -m 755 "$launcher" "$app/Contents/MacOS/$app_name"
stage_content "$app/Contents/Resources"
run install -m 644 "$icon" "$app/Contents/Resources/$APP_SLUG.icns"

if ((dry_run)); then
  printf '  + write %s/Contents/Info.plist (CFBundleIdentifier %s, CFBundleIconFile %s.icns)\n' \
    "$app" "$BUNDLE_ID" "$APP_SLUG"
  printf '  + verify or ad-hoc sign %s/Contents/MacOS/%s-bin\n' "$app" "$APP_SLUG"
  printf '  + codesign --force --sign - %s\n' "$app"
  printf '  + codesign --verify --deep --strict %s\n' "$app"
  printf '  + mkdir -p %s && cp -R %s %s/ && ln -s /Applications %s/Applications\n' \
    "$dmg_root" "$app" "$dmg_root" "$dmg_root"
  printf '  + hdiutil create -volname %s -srcfolder %s -ov -format UDZO %s\n' "$app_name" "$dmg_root" "$dmg"
  printf '  + ditto -c -k --keepParent %s %s\n' "$app" "$zip"
else
  cat >"$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$app_name</string>
  <key>CFBundleDisplayName</key><string>$app_name</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleIconFile</key><string>$APP_SLUG.icns</string>
  <key>CFBundleExecutable</key><string>$app_name</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${short_version}</string>
  <key>CFBundleVersion</key><string>${version}</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
  # Ad-hoc signature: the bundle is consistent for local use; notarization
  # needs an Apple Developer certificate and is a release-time decision.
  # The launcher is the main executable. Sign the nested Mach-O first so
  # the outer signature can seal it. Keep a valid existing signature.
  nested="$app/Contents/MacOS/$APP_SLUG-bin"
  if ! codesign --verify --strict "$nested" 2>/dev/null; then
    codesign --force --sign - "$nested"
  fi
  codesign --force --sign - "$app"
  codesign --verify --deep --strict "$app"

  mkdir -p "$dmg_root"
  cp -R "$app" "$dmg_root/"
  ln -sfn /Applications "$dmg_root/Applications"
  hdiutil create -volname "$app_name" -srcfolder "$dmg_root" -ov -format UDZO "$dmg" >/dev/null
  ditto -c -k --keepParent "$app" "$zip"
fi

printf 'package-macos: %s\n' "$version"
