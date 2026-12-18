#!/usr/bin/env bash
#
# package-common.sh - shared argument parsing and staging helpers for the
# package-* composite actions. Sourced, never executed.
#
# Identity comes from the environment (each action.yml sets it from inputs):
#   APP_NAME     display name                         (default: APP_SLUG)
#   APP_SLUG     content dir / crate / binary name    (required)
#   BUNDLE_ID    application id, e.g. com.tcs.omnirank (required)
#   APP_DIR      the app checkout                     (default: app)
#   BINARY_NAME  the compiled binary's file name      (default: APP_SLUG)
#
# Every package script accepts:
#   --binary PATH    compiled app binary
#                    (default: target/release/<binary name>)
#   --content DIR    schemas_db root holding <slug>/ (default: schemas_db)
#   --out DIR        artifact directory               (default: dist)
#   --version V      version string embedded in the package
#                    (default: <crate version>-<git sha>)
#   --dry-run        validate the inputs and print the plan; write nothing
#
# Relative --binary/--content/--out values resolve against the app checkout,
# so a caller can pass the same paths from any working directory.

: "${APP_SLUG:?APP_SLUG is required}"
: "${BUNDLE_ID:?BUNDLE_ID is required}"
app_name=${APP_NAME:-$APP_SLUG}
repo_root=$(cd -- "${APP_DIR:-app}" && pwd -P)
binary_name=${BINARY_NAME:-$APP_SLUG}

binary=""
content=""
out=""
version=""
dry_run=0

package_usage() {
  cat <<EOF
Usage: package-<platform>.sh [options]

  --binary PATH    compiled $app_name binary
  --content DIR    schemas_db root holding $APP_SLUG/
  --out DIR        artifact directory (default dist)
  --version V      version string (default <crate version>-<git sha>)
  --dry-run        print the plan; write nothing
  -h, --help       show this help
EOF
}

parse_package_args() {
  while (($#)); do
    case $1 in
      --binary)
        binary=${2:?--binary needs a path}
        shift
        ;;
      --content)
        content=${2:?--content needs a path}
        shift
        ;;
      --out)
        out=${2:?--out needs a path}
        shift
        ;;
      --version)
        version=${2:?--version needs a value}
        shift
        ;;
      --dry-run) dry_run=1 ;;
      -h | --help)
        package_usage
        exit 0
        ;;
      *)
        printf 'package: unknown option %s (try --help)\n' "$1" >&2
        exit 2
        ;;
    esac
    shift
  done
  [[ -n $binary ]] || binary=$repo_root/target/release/$binary_name
  [[ $binary == /* ]] || binary=$repo_root/$binary
  [[ -n $content ]] || content=$repo_root/schemas_db
  [[ $content == /* ]] || content=$repo_root/$content
  [[ -n $out ]] || out=$repo_root/dist
  [[ $out == /* ]] || out=$repo_root/$out
  if [[ -z $version ]]; then
    local crate_version sha
    crate_version=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$repo_root/Cargo.toml" | head -n 1)
    sha=$(git -C "$repo_root" rev-parse --short HEAD 2>/dev/null || printf 'local')
    version="${crate_version:-0.0.0}-$sha"
  fi
  # A tag ("v1.2.3") loses its prefix; the version is embedded in file names
  # and compared by the launchers, so keep it to a portable alphabet.
  version=${version#v}
  version=$(printf '%s' "$version" | LC_ALL=C tr -c 'A-Za-z0-9._-' '-')
}

# The inputs every platform needs. A dry run validates them too, so a broken
# workflow step fails before the real packaging starts.
require_inputs() {
  [[ -f $binary ]] ||
    {
      printf 'package: binary not found: %s (build it first: cargo build --release -p %s)\n' \
        "$binary" "$APP_SLUG" >&2
      exit 2
    }
  [[ -f $content/$APP_SLUG/manifest.json ]] ||
    {
      printf 'package: no app content at %s/%s/manifest.json\n' "$content" "$APP_SLUG" >&2
      exit 2
    }
}

# app_file <variable> <configured value> <default, app-relative>
#
# Resolve an app-owned file (launcher, desktop entry, icon). An empty
# configured value falls back to the conventional path; a relative path
# resolves against the app checkout. A missing file is fatal.
app_file() {
  local var=$1 configured=$2 default=$3 path
  path=${configured:-$default}
  [[ $path == /* ]] || path=$repo_root/$path
  [[ -e $path ]] || {
    printf 'package: missing app file: %s\n' "$path" >&2
    exit 2
  }
  printf -v "$var" '%s' "$path"
}

# Run a command, or print it during a dry run.
run() {
  if ((dry_run)); then
    printf '  + %s\n' "$*"
  else
    "$@"
  fi
}

# Write a small text file (the content-version stamp), or print the plan.
write_stamp() { # <path> <value>
  if ((dry_run)); then
    printf '  + write %s = %s\n' "$1" "$2"
  else
    printf '%s\n' "$2" >"$1"
  fi
}

# Copy the app content and the version stamp into a <share dir>.
stage_content() { # <share-dir>
  run mkdir -p "$1"
  run cp -R "$content" "$1/schemas_db"
  write_stamp "$1/content-version" "$version"
}
