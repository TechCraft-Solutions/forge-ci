#!/usr/bin/env bash
#
# package-linux.sh - build the Linux release packages for a Forge app.
#
# Produces, under --out (default dist/):
#   <slug>_<version>_<arch>.deb          Debian/Ubuntu package
#   <slug>-<version>-1.<arch>.rpm        Fedora/RHEL/openSUSE package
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
# be overridden with LAUNCHER / DESKTOP_FILE / ICON. The AppImage also needs a
# <slug>.png at the AppDir top level: packaging/<slug>.png is used when it
# exists, otherwise the svg is rendered with rsvg-convert or ImageMagick.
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
deb_depends=${DEB_DEPENDS:-libwebkit2gtk-4.1-0, libgtk-3-0 | libgtk-3-0t64, libxdo3}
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

# --- rpm --------------------------------------------------------------------

rpm_arch=${RPM_ARCH:-x86_64}
# RPM reserves '-' for the release separator. Sort a preview before the
# corresponding stable build and preserve the original Debian/AppImage IDs.
rpm_version=$version
if [[ $version == *-* ]]; then
  suffix=${version#*-}
  rpm_version="${version%%-*}~${suffix//-/.}"
fi
rpm_file=$out/${APP_SLUG}-${rpm_version}-1.${rpm_arch}.rpm
rpm_top=$out/rpmbuild
rpm_spec=$rpm_top/SPECS/$APP_SLUG.spec
rpm_requires=${RPM_REQUIRES:-webkit2gtk4.1, gtk3, libxdo}
rpm_license=${RPM_LICENSE:-MIT}
run rm -rf "$rpm_top"
if ((dry_run)); then
  printf '  + write %s (Package: %s, Version: %s, Requires: %s)\n' \
    "$rpm_spec" "$APP_SLUG" "$rpm_version" "$rpm_requires"
  printf '  + rpmbuild -bb --define _topdir\=%s --define _rpmdir\=%s --define _staged\=%s %s\n' \
    "$rpm_top" "$out" "$usr" "$rpm_spec"
  printf '  + move %s/%s/*.rpm -> %s\n' "$out" "$rpm_arch" "$rpm_file"
else
  command -v rpmbuild >/dev/null 2>&1 ||
    {
      echo 'package-linux: rpmbuild is required for the .rpm (apt install rpm)' >&2
      exit 2
    }
  run mkdir -p "$rpm_top/BUILD" "$rpm_top/BUILDROOT" "$rpm_top/RPMS" \
    "$rpm_top/SOURCES" "$rpm_top/SPECS" "$rpm_top/SRPMS"
  {
    printf 'Name: %s\n' "$APP_SLUG"
    printf 'Version: %s\n' "$rpm_version"
    printf 'Release: 1\n'
    printf 'Summary: %s\n' "$description"
    printf 'License: %s\n' "$rpm_license"
    printf 'BuildArch: %s\n' "$rpm_arch"
    # One Requires line per package: rpm reads comma lists too, but separate
    # lines keep a missing package name visible in the spec.
    printf '%s\n' "$rpm_requires" | tr ',' '\n' | while read -r req; do
      req=${req//[[:space:]]/}
      [[ -n $req ]] && printf 'Requires: %s\n' "$req"
    done
    printf '\n%%description\n%s\n\n' "$description"
    # %{buildroot} is the package root (/), and the staged tree is <prefix>/usr.
    printf '%%install\nmkdir -p %%{buildroot}/usr\ncp -a %%{_staged}/. %%{buildroot}/usr/\n\n'
    printf '%%files\n'
    printf '/usr/bin/%s\n' "$APP_SLUG"
    printf '/usr/lib/%s\n' "$APP_SLUG"
    printf '/usr/share/%s\n' "$APP_SLUG"
    printf '/usr/share/applications/%s.desktop\n' "$APP_SLUG"
    printf '/usr/share/icons/hicolor/scalable/apps/%s.svg\n' "$APP_SLUG"
  } >"$rpm_spec"
  rpmbuild -bb \
    --define "_topdir $rpm_top" \
    --define "_rpmdir $out" \
    --define "_staged $usr" \
    "$rpm_spec"
  built_rpm=$(find "$out/$rpm_arch" -maxdepth 1 -name '*.rpm' -print -quit)
  [[ -n $built_rpm ]] || {
    echo "package-linux: rpmbuild produced no .rpm under $out/$rpm_arch" >&2
    exit 2
  }
  mv "$built_rpm" "$rpm_file"
  rmdir "$out/$rpm_arch" 2>/dev/null || true
fi

# --- AppImage ---------------------------------------------------------------

appimage=$out/$app_name-${version}-${appimage_arch}.AppImage
run mkdir -p "$appdir"
run cp -R "$usr" "$appdir/usr"
run cp "$desktop_file" "$appdir/$APP_SLUG.desktop"
run cp "$icon" "$appdir/$APP_SLUG.svg"
# appimagetool builds the AppImage root .DirIcon from a PNG (or XPM) at the
# AppDir top level; an SVG is never considered. Stage the checked-in
# packaging/<slug>.png, or render the svg when it is missing.
png_icon=$repo_root/packaging/$APP_SLUG.png
if [[ -f $png_icon ]]; then
  run cp "$png_icon" "$appdir/$APP_SLUG.png"
elif command -v rsvg-convert >/dev/null 2>&1; then
  run rsvg-convert -w 256 -h 256 -o "$appdir/$APP_SLUG.png" "$icon"
elif command -v convert >/dev/null 2>&1; then
  run convert -background none -density 384 "$icon" \
    -resize 256x256 -gravity center -extent 256x256 "$appdir/$APP_SLUG.png"
else
  echo "package-linux: no PNG icon for the AppImage: add packaging/$APP_SLUG.png (256x256) or install rsvg-convert / ImageMagick to render $icon" >&2
  exit 2
fi
# The AppImage is portable: every directly linked library the packages do not
# declare as a system dependency travels inside it. libxdo (linked by the GTK
# menu crate) is the one such library today; resolve it by soname from the
# build host so the bundled file carries the exact name the binary asks for.
libxdo=$(ldd "$binary" 2>/dev/null | awk '/libxdo\.so/ {print $3; exit}')
if [[ -n $libxdo ]]; then
  run mkdir -p "$appdir/usr/lib"
  run cp -L "$libxdo" "$appdir/usr/lib/"
fi
if ((dry_run)); then
  # The AppRun body is shown literally: $APPDIR and $@ must not expand here.
  # shellcheck disable=SC2016
  printf '  + write %s/AppRun (LD_LIBRARY_PATH=$APPDIR/usr/lib, exec $APPDIR/usr/bin/%s "$@")\n' "$appdir" "$APP_SLUG"
  printf '  + ARCH=%s appimagetool %s %s\n' "$appimage_arch" "$appdir" "$appimage"
else
  cat >"$appdir/AppRun" <<EOF
#!/bin/sh
# The libraries the AppImage bundles (see above) live beside the app.
export LD_LIBRARY_PATH="\$APPDIR/usr/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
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
