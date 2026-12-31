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
#   --no-content     production package: stage NO schema content; the program
#                    pulls its tree from the Forge hub on first run
#   --hub-config FILE  deployment hub from a KEY=VALUE file (dev FORGE_HUB_URI,
#                    prod FORGE_PUBLIC_HUB_URI, optional FORGE_HUB_DATABASE)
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
hub_config_file=""
dry_run=0
no_content=0

package_usage() {
  cat <<EOF
Usage: package-<platform>.sh [options]

  --binary PATH    compiled $app_name binary
  --content DIR    schemas_db root holding $APP_SLUG/
  --no-content     stage no schema content (the program pulls it from the hub)
  --hub-config FILE  deployment hub from a KEY=VALUE file (dev FORGE_HUB_URI,
                   prod FORGE_PUBLIC_HUB_URI, optional FORGE_HUB_DATABASE)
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
      --no-content) no_content=1 ;;
      --hub-config)
        hub_config_file=${2:?--hub-config needs a path}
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

  resolve_hub
}

package_config_error() {
  printf 'package: %s\n' "$1" >&2
  exit 2
}

# Resolve each field from the environment, --hub-config, then the explicit
# FORGE_ENV_FILE or the app checkout's mode file. Never probe the caller's PWD.
resolve_hub() {
  local mode=${FORGE_BUILD_MODE:-dev} verified=${FORGE_PUBLIC_READER_VERIFIED:-false}
  local mode_file=${FORGE_ENV_FILE:-$repo_root/.env.$mode}
  local public=${FORGE_PUBLIC_HUB_URI:-}
  hub_uri=${FORGE_HUB_URI:-}
  hub_database=${FORGE_HUB_DATABASE:-}
  api_url=${FORGE_API_URL:-}
  case $mode in
    dev | prod) ;;
    *) package_config_error 'FORGE_BUILD_MODE must be dev or prod' ;;
  esac
  if [[ -n $public && -n $hub_uri && $public != "$hub_uri" ]]; then
    package_config_error 'Conflicting public and generic hub settings'
  fi
  if [[ $verified == true ]]; then
    # The release permission job maps the exact verified URI to FORGE_HUB_URI.
    # An app-controlled file must not supply even the database for this path.
    if [[ -z $hub_uri || -n $hub_config_file || -n ${FORGE_ENV_FILE:-} ]]; then
      package_config_error 'Verified public reader must come directly from the environment'
    fi
  else
    if [[ $mode == prod ]]; then
      if [[ -n $hub_uri && -z $public ]]; then
        package_config_error 'Production requires FORGE_PUBLIC_HUB_URI, not a generic hub'
      fi
      hub_uri=$public
    elif [[ -n $public ]]; then
      package_config_error 'FORGE_PUBLIC_HUB_URI requires production mode'
    fi
    if [[ -n $hub_config_file ]]; then
      read_hub_file "$hub_config_file" "$mode"
    fi
    if [[ -n ${FORGE_ENV_FILE:-} || -f $mode_file ]]; then
      read_hub_file "$mode_file" "$mode"
    fi
  fi
  if [[ $hub_database == *$'\n'* || $hub_database == *$'\r'* ]]; then
    package_config_error 'Invalid FORGE_HUB_DATABASE'
  fi
  if [[ -n $api_url ]]; then
    if [[ $api_url == *[[:space:]]* || $api_url == *$'\r'* ]]; then
      package_config_error 'Invalid FORGE_API_URL'
    fi
    case "$mode:$api_url" in
      *:https://* | dev:http://127.0.0.1* | dev:http://localhost*) ;;
      *) package_config_error 'FORGE_API_URL must use https:// (or loopback http:// in dev)' ;;
    esac
  fi
  # A bundled offline app may omit a deployment entirely.
  if [[ -z $hub_uri ]] && { ((no_content)) || [[ -n $hub_database ]]; }; then
    if [[ $mode == prod ]]; then
      package_config_error 'FORGE_BUILD_MODE=prod needs FORGE_PUBLIC_HUB_URI'
    fi
    hub_uri=mongodb://127.0.0.1:27018/
  fi
}

# Parse a narrow set of literal assignments. Never source an env file.
read_hub_file() { # <file> <mode>
  local line key value uri="" database="" file_api_url="" mode=$2
  [[ -f $1 && -r $1 ]] || package_config_error 'Requested hub configuration file is unavailable'
  case "$mode:${1##*/}" in
    dev:.env.prod | prod:.env.dev) package_config_error 'Hub file belongs to the other build mode' ;;
  esac
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line#"${line%%[![:space:]]*}"}
    [[ -z $line || $line == \#* ]] && continue
    line=${line#export }
    [[ $line == *=* ]] || continue
    key=${line%%=*}
    key=${key%"${key##*[![:space:]]}"}
    value=${line#*=}
    value=${value#"${value%%[![:space:]]*}"}
    value=${value%"${value##*[![:space:]]}"}
    if [[ $value == \"*\" || $value == \'*\' ]]; then
      value=${value:1:${#value}-2}
    fi
    [[ -n $value ]] || continue
    case "$mode:$key" in
      dev:FORGE_HUB_URI | prod:FORGE_PUBLIC_HUB_URI)
        [[ -z $uri || $uri == "$value" ]] || package_config_error 'Conflicting hub URIs in file'
        uri=$value ;;
      prod:FORGE_HUB_URI | dev:FORGE_PUBLIC_HUB_URI)
        package_config_error 'Wrong hub credential for selected build mode' ;;
      *:FORGE_HUB_DATABASE)
        [[ -z $database || $database == "$value" ]] || package_config_error 'Conflicting hub databases in file'
        database=$value ;;
      *:FORGE_API_URL)
        [[ -z $file_api_url || $file_api_url == "$value" ]] || package_config_error 'Conflicting FORGE_API_URL values in file'
        file_api_url=$value ;;
      *:FORGE_BUILD_MODE)
        [[ $value == "$mode" ]] || package_config_error 'Conflicting FORGE_BUILD_MODE in file' ;;
    esac
  done <"$1"
  [[ -n $hub_uri ]] || hub_uri=$uri
  [[ -n $hub_database ]] || hub_database=$database
  [[ -n $api_url ]] || api_url=$file_api_url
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
      if ((no_content)); then
        return 0
      fi
      printf 'package: no app content at %s/%s/manifest.json\n' "$content" "$APP_SLUG" >&2
      exit 2
    }
}

# app_file <configured value> <default, app-relative>
#
# Resolve an app-owned file (launcher, desktop entry, icon) and print its
# path. An empty configured value falls back to the conventional path; a
# relative path resolves against the app checkout. A missing file is fatal.
app_file() {
  local configured=$1 default=$2 path
  path=${configured:-$default}
  [[ $path == /* ]] || path=$repo_root/$path
  [[ -e $path ]] || {
    printf 'package: missing app file: %s\n' "$path" >&2
    exit 2
  }
  printf '%s\n' "$path"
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

# Copy the app content and the version stamp into a <share dir>. A production
# package stages no content: it records that the program pulls its tree from
# the hub instead, so a launcher can tell the two packages apart. The
# deployment hub (when one was resolved) is staged beside the content either
# way.
stage_content() { # <share-dir>
  if ((no_content)); then
    run mkdir -p "$1"
    write_stamp "$1/content-source" "hub"
  else
    run mkdir -p "$1"
    run cp -R "$content" "$1/schemas_db"
    write_stamp "$1/content-version" "$version"
  fi
  stage_hub_config "$1"
}

# The URI with its credential hidden, for the dry-run plan only. Never called
# on a value that is written, and never printed for a real run.
mask_hub_uri() { # <uri>
  local uri=$1 scheme="" rest
  if [[ $uri == *://* ]]; then
    scheme=${uri%%://*}://
    rest=${uri#*://}
  else
    rest=$uri
  fi
  if [[ $rest == *\?* ]]; then
    rest="${rest%%\?*}?***"
  fi
  [[ $rest == *@* ]] && rest="***@${rest##*@}"
  printf '%s%s' "$scheme" "$rest"
}

# Stage the deployment hub as `hub.env` in the <share dir>, owner-only by default
# (except verified public Linux installers), or print the masked plan during a dry run. A launcher
# seeds the file into the app-data directory; nothing here goes into
# schemas_db or shared content.
stage_hub_config() { # <share-dir>
  [[ -n $hub_uri || -n $hub_database || -n $api_url ]] || return 0
  if [[ -n $hub_uri ]]; then
    case $hub_uri in
      mongodb://* | mongodb+srv://*) ;;
      *)
        printf 'package: FORGE_HUB_URI is not a MongoDB URI (mongodb:// or mongodb+srv://)\n' >&2
        exit 2
        ;;
    esac
    if [[ $hub_uri == *[[:space:]]* ]]; then
      printf 'package: FORGE_HUB_URI contains whitespace\n' >&2
      exit 2
    fi
  fi
  local target=$1/hub.env mode=600
  if [[ ${FORGE_PUBLIC_READER_VERIFIED:-false} == true ]]; then
    # A system install belongs to root. Only distribute the exact reader
    # passed by the permission job, never a fallback or a private file.
    if [[ -z ${FORGE_HUB_URI:-} || $hub_uri != "$FORGE_HUB_URI" || -n $hub_config_file ]]; then
      echo 'package: verified public reader must come directly from the environment' >&2
      exit 2
    fi
    mode=644
  fi
  if ((dry_run)); then
    printf '  + write %s (FORGE_HUB_URI=%s, FORGE_HUB_DATABASE=%s) mode %s\n' \
      "$target" "$(mask_hub_uri "$hub_uri")" "${hub_database:-<default>}" "$mode"
    return 0
  fi
  run mkdir -p "$1"
  (
    umask 077
    {
      printf '# The hub this package was built for. Read by the engine as the\n'
      printf '# packaged deployment config; never part of schemas_db.\n'
      if [[ -n $hub_uri ]]; then
        printf 'FORGE_HUB_URI=%s\n' "$hub_uri"
      fi
      if [[ -n $hub_database ]]; then
        printf 'FORGE_HUB_DATABASE=%s\n' "$hub_database"
      fi
      if [[ -n $api_url ]]; then
        printf 'FORGE_API_URL=%s\n' "$api_url"
      fi
    } >"$target"
  )
  chmod "$mode" "$target"
}
