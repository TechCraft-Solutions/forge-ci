#!/usr/bin/env bash
# Exercise only synthetic deployment inputs, without running a compiler or installer.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir -p app/packaging/launcher
touch app/packaging/launcher/demo{.cmd,-launcher.sh} app/packaging/demo.{desktop,svg,png,icns,ico}
clean=(env -i "PATH=$PATH" "HOME=$work" "APP_DIR=$work/app" APP_SLUG=demo BUNDLE_ID=org.example.demo)
common=$root/actions/shared/package-common.sh
reader='mongodb+srv://reader:synthetic-private@public.invalid/?custom=user@synthetic-query'
stage() {
  # These variables belong to the clean subprocess.
  # shellcheck disable=SC2016
  "${clean[@]}" "$@" bash -eu -c '
    source "$1"
    args=(--no-content --version 1)
    if [[ -n ${CONFIG:-} ]]; then args+=(--hub-config "$CONFIG"); fi
    parse_package_args "${args[@]}"
    stage_hub_config output
  ' test "$common"
}
reject() {
  local status=0
  stage "$@" >log 2>&1 || status=$?
  [[ $status == 2 && $(<log) != *synthetic-private* ]] || {
    echo 'Expected a redacted configuration rejection' >&2
    exit 1
  }
}
expect() {
  local uri=$1 db=$2
  shift 2
  stage "$@"
  local expected="FORGE_HUB_URI=$uri"
  if [[ -n $db ]]; then expected+=$'\n'"FORGE_HUB_DATABASE=$db"; fi
  [[ $(sed '/^#/d' output/hub.env) == "$expected" ]] || {
    echo 'Unexpected deployment content' >&2
    exit 1
  }
}

# An unrelated working directory must never provide a hub.
echo 'FORGE_PUBLIC_HUB_URI=mongodb://unrelated.invalid/' >.env.prod
echo 'FORGE_HUB_URI=mongodb://unrelated.invalid/' >.env.dev
prod=FORGE_BUILD_MODE=prod
reject "$prod"
expect mongodb://127.0.0.1:27018/ ''
printf 'export FORGE_HUB_URI="mongodb://dev.invalid/"\r\nFORGE_HUB_DATABASE=Dev' >app/.env.dev
printf 'FORGE_PUBLIC_HUB_URI=%s\nFORGE_HUB_DATABASE=Schemas\n' "$reader" >app/.env.prod
# This literal must never be evaluated by the file parser.
# shellcheck disable=SC2016
echo 'FORGE_DATA_URI=$(touch must-not-run)' >>app/.env.prod
expect mongodb://dev.invalid/ Dev
expect "$reader" Schemas "$prod"
[[ ! -e must-not-run ]]
echo 'FORGE_PUBLIC_HUB_URI=mongodb://explicit.invalid/' >override
echo 'FORGE_PUBLIC_HUB_URI=mongodb://option.invalid/' >option
expect mongodb://explicit.invalid/ '' "$prod" FORGE_ENV_FILE=override
expect mongodb://option.invalid/ Schemas "$prod" CONFIG=option
expect mongodb://env.invalid/ Custom "$prod" CONFIG=option FORGE_PUBLIC_HUB_URI=mongodb://env.invalid/ FORGE_HUB_DATABASE=Custom
expect "$reader" Schemas "$prod" FORGE_PUBLIC_HUB_URI="$reader" FORGE_HUB_URI="$reader"
reject FORGE_BUILD_MODE=unknown
reject "$prod" FORGE_ENV_FILE=missing
reject "$prod" CONFIG=missing
reject "$prod" FORGE_ENV_FILE=app/.env.dev
reject CONFIG=app/.env.prod
reject "$prod" FORGE_HUB_URI=mongodb://generic.invalid/
reject "$prod" FORGE_PUBLIC_HUB_URI="$reader" FORGE_HUB_URI=mongodb://generic.invalid/
reject "$prod" FORGE_HUB_DATABASE=$'Schemas\nFORGE_DATA_URI=invalid'
echo 'FORGE_BUILD_MODE=dev' >mixed
reject "$prod" CONFIG=mixed
echo 'FORGE_HUB_URI=mongodb://generic.invalid/' >mixed
reject "$prod" FORGE_ENV_FILE=mixed
echo 'FORGE_PUBLIC_HUB_URI=mongodb://reader.invalid/' >>mixed
reject "$prod" CONFIG=mixed
echo 'FORGE_PUBLIC_HUB_URI=mongodb://duplicate.invalid/' >>option
reject "$prod" CONFIG=option

# Only the permission job may supply the verified mapping. Ignore checkout
# defaults completely, including its database, and refuse explicit file inputs.
verified=(FORGE_PUBLIC_READER_VERIFIED=true "$prod" FORGE_HUB_URI="$reader")
reject "$prod" FORGE_PUBLIC_READER_VERIFIED=true
reject "${verified[@]}" CONFIG=override
reject "${verified[@]}" FORGE_ENV_FILE=override
expect "$reader" '' "${verified[@]}"
for platform in linux flatpak windows macos; do
  plan=$("${clean[@]}" "${verified[@]}" bash "$root/actions/package-$platform/package-$platform.sh" \
    --dry-run --version 1 --binary /bin/true --no-content)
  [[ $plan == *'mode 644'* && $plan != *synthetic-private* && $plan != *synthetic-query* ]]
done
echo 'Desktop package hub checks passed'
