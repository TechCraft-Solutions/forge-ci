#!/usr/bin/env bash
# Run the actual planner with a disposable app and no network or credentials.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir -p packaging/launcher
touch packaging/launcher/demo-launcher.sh packaging/demo.{desktop,svg,png}
export APP_DIR="$work" APP_SLUG=demo BUNDLE_ID=org.example.demo FORGE_BUILD_MODE=dev
unset FORGE_HUB_URI FORGE_HUB_DATABASE
check_version() {
  local plan
  plan=$(bash "$root/actions/package-linux/package-linux.sh" --dry-run --no-content \
    --binary /bin/true --version "$1")
  [[ $plan == *"Version: ${1#v}, Architecture:"* ]]
  [[ $plan == *"Version: $2, Requires:"* ]]
  [[ $plan == *"demo-$2-1.x86_64.rpm"* ]]
}
check_version 0.1.1-374088b '0.1.1~374088b'
check_version v0.1.1-rc-2 '0.1.1~rc.2'
check_version v0.1.1 0.1.1

# Installed packages are root-owned. Private deployments stay owner-only.
export FORGE_HUB_URI=mongodb://127.0.0.1:27018/
for format in linux flatpak; do
  plan=(bash "$root/actions/package-$format/package-$format.sh" --dry-run --no-content --binary /bin/true --version v0.1.1)
  [[ $(FORGE_PUBLIC_READER_VERIFIED=false "${plan[@]}") == *"mode 600"* ]]
  [[ $(FORGE_PUBLIC_READER_VERIFIED=true "${plan[@]}") == *"mode 644"* ]]
  if FORGE_PUBLIC_READER_VERIFIED=true FORGE_HUB_URI='' "${plan[@]}" >/dev/null 2>&1; then
    echo "Unexpected public fallback in $format" >&2
    exit 1
  fi
done
