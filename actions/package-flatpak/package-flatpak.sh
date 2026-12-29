#!/usr/bin/env bash
#
# package-flatpak.sh - build a .flatpak bundle for any Forge app from ONE shared
# parameterized template (zero per-app Flatpak manifest duplication).
#
# Produces, under --out (default dist/):
#   <slug>-<version>.flatpak
#   flatpak/<bundle-id>.yml
#   flatpak/<bundle-id>.desktop
#   flatpak/<bundle-id>.metainfo.xml
#
# Usage: package-flatpak.sh [--binary PATH] [--content DIR | --no-content]
#                           [--out DIR] [--version VERSION] [--dry-run]

set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=../shared/package-common.sh
source "$script_dir/../shared/package-common.sh"
parse_package_args "$@"
require_inputs

runtime_version=${RUNTIME_VERSION:-51}
description=${DESCRIPTION:-"$app_name, a Forge app"}
icon=$(app_file "${ICON:-}" "packaging/$APP_SLUG.svg")

fp_dir=$out/flatpak
stage=$fp_dir/stage
build_dir=$fp_dir/build
repo_dir=$fp_dir/repo
bundle_file=$out/${APP_SLUG}-${version}.flatpak
manifest=$fp_dir/${BUNDLE_ID}.yml
desktop=$fp_dir/${BUNDLE_ID}.desktop
metainfo=$fp_dir/${BUNDLE_ID}.metainfo.xml

run rm -rf "$fp_dir"
run mkdir -p "$stage"
run install -m 755 "$binary" "$stage/$APP_SLUG"
run install -m 644 "$icon" "$stage/${BUNDLE_ID}.svg"
stage_content "$stage"

if ((dry_run)); then
  printf '  + write %s (id: %s, runtime: org.gnome.Platform//%s)\n' "$manifest" "$BUNDLE_ID" "$runtime_version"
  printf '  + write %s (Exec=%s, Icon=%s)\n' "$desktop" "$APP_SLUG" "$BUNDLE_ID"
  printf '  + write %s (id=%s, version=%s)\n' "$metainfo" "$BUNDLE_ID" "$version"
  printf '  + flatpak-builder --force-clean --repo=%s %s %s\n' "$repo_dir" "$build_dir" "$manifest"
  printf '  + flatpak build-bundle %s %s %s\n' "$repo_dir" "$bundle_file" "$BUNDLE_ID"
  exit 0
fi

cat >"$desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$app_name
Comment=$description
Exec=$APP_SLUG
Icon=$BUNDLE_ID
Categories=Utility;
Terminal=false
EOF

cat >"$metainfo" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<component type="desktop-application">
  <id>$BUNDLE_ID</id>
  <name>$app_name</name>
  <summary>$description</summary>
  <description>
    <p>$description</p>
  </description>
  <metadata_license>CC0-1.0</metadata_license>
  <project_license>MIT</project_license>
  <launchable type="desktop-id">${BUNDLE_ID}.desktop</launchable>
  <releases>
    <release version="$version" date="$(date -u +%Y-%m-%d)" />
  </releases>
</component>
EOF

# The GNOME runtime carries the graphical stack, not every library the binary
# links (libxdo from the GTK menu crate, or a newer OpenSSL than the runtime
# ships). Compare the binary's direct NEEDED set with every library in the
# runtime and bundle whatever the runtime lacks, so the sandbox always
# resolves the same libraries the build host did.
runtime_root=$(flatpak info --show-location "org.gnome.Platform//$runtime_version" 2>/dev/null)/files
runtime_libs=$(find "$runtime_root" -name '*.so*' -printf '%f\n' 2>/dev/null | sort -u)
bundle_install=""
while read -r soname path; do
  [[ -n $soname && -n $path ]] || continue
  case $soname in
    */* | ld-linux* | linux-vdso* | libc.so* | libm.so* | libdl.so* | libpthread* | librt.so* | libgcc_s*) continue ;;
  esac
  grep -qx -- "$soname" <<<"$runtime_libs" && continue
  cp -L "$path" "$stage/$soname"
  bundle_install+="      - install -Dm755 $soname /app/lib/$soname"$'\n'
  printf 'package-flatpak: bundling %s (not in the runtime)\n' "$soname"
done < <(ldd "$binary" 2>/dev/null | awk '/=> \// {print $1, $3}')

# Capture the checked mode before flatpak-builder imports the sources.
hub_mode=600
if [[ -f $stage/hub.env ]]; then
  hub_mode=$(stat -c %a "$stage/hub.env")
fi
cat >"$manifest" <<EOF
id: $BUNDLE_ID
runtime: org.gnome.Platform
runtime-version: '$runtime_version'
sdk: org.gnome.Sdk
command: $APP_SLUG
finish-args:
  - --share=network
  - --share=ipc
  - --socket=wayland
  - --socket=fallback-x11
  - --device=dri
  - --env=LD_LIBRARY_PATH=/app/lib
modules:
  - name: $APP_SLUG
    buildsystem: simple
    build-commands:
      - install -Dm755 $APP_SLUG /app/bin/$APP_SLUG
      - install -Dm644 ${BUNDLE_ID}.svg /app/share/icons/hicolor/scalable/apps/${BUNDLE_ID}.svg
      - install -Dm644 ${BUNDLE_ID}.desktop /app/share/applications/${BUNDLE_ID}.desktop
      - install -Dm644 ${BUNDLE_ID}.metainfo.xml /app/share/metainfo/${BUNDLE_ID}.metainfo.xml
      - if [ -f hub.env ]; then install -Dm$hub_mode hub.env /app/bin/hub.env; fi
$bundle_install
    sources:
      - type: dir
        path: stage
      - type: file
        path: ${BUNDLE_ID}.desktop
      - type: file
        path: ${BUNDLE_ID}.metainfo.xml
EOF

command -v flatpak-builder >/dev/null 2>&1 || {
  echo "package-flatpak: flatpak-builder is required (install flatpak-builder)" >&2
  exit 2
}
flatpak-builder --force-clean --repo="$repo_dir" "$build_dir" "$manifest"
flatpak build-bundle "$repo_dir" "$bundle_file" "$BUNDLE_ID"
echo "Built $bundle_file"
