#!/usr/bin/env bash
#
# package-linux.sh - build the Linux release packages for a Forge app.
#
# Produces, under --out (default dist/):
#   <slug>_<version>_<arch>.deb          Debian/Ubuntu package
#   <AppName>-<version>-<arch>.AppImage  portable single-file app
#
# The packages install one layout:
#   usr/bin/<slug>                      launcher (seeds content, runs the app)
#   usr/lib/<slug>/<slug>-bin            the compiled thin shell
#   usr/share/<slug>/schemas_db/        app content (the app + its modules)
#   usr/share/<slug>/content-version    reseeds only when this changes
#   usr/share/applications/<slug>.desktop
#   usr/share/icons/hicolor/scalable/apps/<slug>.svg
#
# App files default to the conventional paths (packaging/launcher/
# <slug>-launcher.sh, packaging/<slug>.desktop, packaging/<slug>.svg) and can
# be overridden with LAUNCHER / DESKTOP_FILE / ICON.
#
# Usage: package-linux.sh [--binary PATH] [--content DIR] [--out DIR]
#                         [--version VERSION] [--dry-run]

set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=../shared/package-common.sh
source "$script_dir/../shared/package-common.sh"
parse_package_args "$@"
require_inputs

deb_arch=${DEB_ARCH:-amd64}
appimage_arch=${APPIMAGE_ARCH:-x86_64}
appimagetool_url=${APPIMAGETOOL_URL:-https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage}
maintainer=${MAINTAINER:-$app_name contributors <$APP_SLUG@users.noreply.github.com>}
description=${DESCRIPTION:-$app_name, a Forge app}
deb_depends=${DEB_DEPENDS:-libwebkit2gtk-4.1-0, libgtk-3-0 | libgtk-3-0t64}
launcher=$(app_file "${LAUNCHER:-}" "packaging/launcher/$APP_SLUG-launcher.sh")
desktop_file=$(app_file "${DESKTOP_FILE:-}" "packaging/$APP_SLUG.desktop")
icon=$(app_file "${ICON:-}" "packaging/$APP_SLUG.svg")

stage=$out/linux-stage
usr=$stage/usr
deb_dir=$out/linux-deb
appdir=$out/$app_name.AppDir
appimagetool=${APPIMAGETOOL:-}
if [[ -z $appimagetool ]] && command -v appimagetool >/dev/null 2>&1; then
  appimagetool=$(command -v appimagetool)
fi
appimagetool=${appimagetool:-$out/.tools/appimagetool-x86_64.AppImage}

run rm -rf "$stage" "$deb_dir" "$appdir"
run mkdir -p "$usr/bin" "$usr/lib/$APP_SLUG" "$usr/share/applications" \
  "$usr/share/icons/hicolor/scalable/apps"
run install -m 755 "$binary" "$usr/lib/$APP_SLUG/$APP_SLUG-bin"
run install -m 755 "$launcher" "$usr/bin/$APP_SLUG"
stage_content "$usr/share/$APP_SLUG"
run install -m 644 "$desktop_file" "$usr/share/applications/$APP_SLUG.desktop"
run install -m 644 "$icon" "$usr/share/icons/hicolor/scalable/apps/$APP_SLUG.svg"

# --- deb --------------------------------------------------------------------

deb_version=$version
deb_file=$out/${APP_SLUG}_${deb_version}_${deb_arch}.deb
run mkdir -p "$deb_dir/DEBIAN"
run cp -R "$usr" "$deb_dir/usr"
if ((dry_run)); then
  printf '  + write %s/DEBIAN/control (Package: %s, Version: %s, Architecture: %s)\n' \
    "$deb_dir" "$APP_SLUG" "$deb_version" "$deb_arch"
  printf '  + dpkg-deb --root-owner-group --build %s %s\n' "$deb_dir" "$deb_file"
else
  command -v dpkg-deb >/dev/null 2>&1 ||
    {
      echo "package-linux: dpkg-deb is required for the .deb (apt install dpkg)" >&2
      exit 2
    }
  cat >"$deb_dir/DEBIAN/control" <<EOF
Package: $APP_SLUG
Version: $deb_version
Section: utils
Priority: optional
Architecture: $deb_arch
Maintainer: $maintainer
Depends: $deb_depends
Description: $description
 $app_name is a Forge app: a small Rust thin shell plus JSON content
 rendered by the Forge engine over the system webview.
EOF
  dpkg-deb --root-owner-group --build "$deb_dir" "$deb_file"
fi

# --- AppImage ---------------------------------------------------------------

appimage=$out/$app_name-${version}-${appimage_arch}.AppImage
run mkdir -p "$appdir"
run cp -R "$usr" "$appdir/usr"
run cp "$desktop_file" "$appdir/$APP_SLUG.desktop"
run cp "$icon" "$appdir/$APP_SLUG.svg"
if ((dry_run)); then
  # The AppRun body is shown literally: $APPDIR and $@ must not expand here.
  # shellcheck disable=SC2016
  printf '  + write %s/AppRun (exec $APPDIR/usr/bin/%s "$@")\n' "$appdir" "$APP_SLUG"
  printf '  + ARCH=%s appimagetool %s %s\n' "$appimage_arch" "$appdir" "$appimage"
else
  cat >"$appdir/AppRun" <<EOF
#!/bin/sh
exec "\$APPDIR/usr/bin/$APP_SLUG" "\$@"
EOF
  chmod +x "$appdir/AppRun"
  if [[ ! -x $appimagetool ]]; then
    command -v curl >/dev/null 2>&1 ||
      {
        echo "package-linux: curl is required to download appimagetool" >&2
        exit 2
      }
    mkdir -p "$(dirname -- "$appimagetool")"
    curl -fsSL -o "$appimagetool" "$appimagetool_url"
    chmod +x "$appimagetool"
  fi
  # FUSE is not available on every build host; extracting first is portable.
  ARCH=$appimage_arch APPIMAGE_EXTRACT_AND_RUN=1 "$appimagetool" "$appdir" "$appimage"
fi

printf 'package-linux: %s\n' "$version"
