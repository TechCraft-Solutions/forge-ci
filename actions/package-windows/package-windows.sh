#!/usr/bin/env bash
#
# package-windows.sh - build the Windows release zip for a Forge app.
#
# Produces, under --out (default dist/):
#   <slug>-windows-x86_64.zip
#
# The zip unpacks to a folder holding:
#   <slug>.exe                     the compiled thin shell
#   <slug>.cmd                     launcher (seeds content, runs the app)
#   share/<slug>/schemas_db/       app content
#   share/<slug>/content-version
#
# Runs under Git Bash (the shell GitHub's windows-latest runner provides);
# the zip itself is written by Python, which the runner ships.
# App files default to the conventional paths and can be overridden with
# LAUNCHER_CMD.
#
# Usage: package-windows.sh [--binary PATH] [--content DIR] [--out DIR]
#                           [--version VERSION] [--dry-run]

set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=../shared/package-common.sh
source "$script_dir/../shared/package-common.sh"
parse_package_args "$@"
# The crate's binary carries the .exe suffix on Windows; accept the plain name.
if [[ $binary != *.exe && -f $binary.exe ]]; then
  binary=$binary.exe
fi
require_inputs

launcher_cmd=$(app_file "${LAUNCHER_CMD:-}" "packaging/launcher/$APP_SLUG.cmd")

stage=$out/$APP_SLUG-windows-x86_64
zip=$out/$APP_SLUG-windows-x86_64.zip
python_bin=${PYTHON:-}
if [[ -z $python_bin ]]; then
  python_bin=$(command -v python3 || command -v python || true)
fi

run rm -rf "$stage" "$zip"
run mkdir -p "$stage"
run cp "$binary" "$stage/$APP_SLUG.exe"
run cp "$launcher_cmd" "$stage/$APP_SLUG.cmd"
stage_content "$stage/share/$APP_SLUG"

if ((dry_run)); then
  printf '  + %s - <stage> <zip> (zipfile, relative paths)\n' "${python_bin:-python}"
else
  [[ -n $python_bin ]] || {
    echo "package-windows: python is required to write the zip" >&2
    exit 2
  }
  "$python_bin" - "$stage" "$zip" <<'PY'
import os
import sys
import zipfile

root, out = sys.argv[1], sys.argv[2]
base = os.path.dirname(root)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
    for dirpath, _, files in os.walk(root):
        for name in sorted(files):
            full = os.path.join(dirpath, name)
            archive.write(full, os.path.relpath(full, base))
PY
fi

printf 'package-windows: %s\n' "$version"
