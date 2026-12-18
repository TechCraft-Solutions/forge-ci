#!/usr/bin/env bash
#
# prepare-workspace.sh - reconstruct the Forge workspace around an app
# checkout.
#
# A Forge thin-shell app cannot build alone: its Cargo.toml depends on
# `../forge`, and forge depends on a sibling `nosql_orm`. This script lays the
# two engine repositories out beside the app checkout:
#
#   <workspace>/
#   |-- app/        the app repository (default APP_DIR; the checkout that
#   |               owns ci/pinned-refs.env)
#   |-- forge/      cloned at FORGE_REF
#   `-- nosql_orm/  cloned at NOSQL_REF
#
# Environment (all optional):
#   WORKSPACE_DIR                  workspace root (default: GITHUB_WORKSPACE,
#                                  else the parent of the app checkout)
#   APP_DIR                        app checkout inside it (default: app)
#   APP_SLUG                       content directory, for the manifest check
#   PINNED_REFS                    pinned file, app-relative
#                                  (default: ci/pinned-refs.env)
#   FORGE_REF, NOSQL_REF           commits to check out
#                                  (default: PINNED_REFS)
#   FORGE_REPO_URL, NOSQL_REPO_URL  remotes (default: PINNED_REFS)
#   FORGE_CHECKOUT_TOKEN           token for private engine repositories.
#                                  Handed to git as a per-command header;
#                                  never written to a file or printed.
#
# The script is idempotent and never destructive: a directory already at the
# requested commit is reused, and an existing checkout at another commit is a
# loud error instead of being reset.

set -euo pipefail

: "${APP_SLUG:?APP_SLUG is required}"
pinned_rel=${PINNED_REFS:-ci/pinned-refs.env}
if [[ -n ${WORKSPACE_DIR:-} ]]; then
  ws_dir=$(cd -- "$WORKSPACE_DIR" && pwd -P)
else
  ws_dir=$(cd -- "${GITHUB_WORKSPACE:-$(dirname -- "$(pwd -P)")}" && pwd -P)
fi
repo_dir=$(cd -- "$ws_dir/${APP_DIR:-app}" && pwd -P)
pinned=$repo_dir/$pinned_rel

note() { printf 'prepare-workspace: %s\n' "$*" >&2; }
die() {
  note "$*"
  exit 2
}

# Defaults from the pinned file fill only unset variables: the environment
# always wins, and an empty value counts as unset.
if [[ -f $pinned ]]; then
  while IFS='=' read -r key value; do
    # A Windows checkout may hand the file over with CRLF endings; a trailing
    # CR would ride into URLs and refs and git rejects them ("Bad path").
    value=${value%$'\r'}
    [[ $key =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    [[ -n ${!key:-} ]] && continue
    export "$key=$value"
  done <"$pinned"
fi

: "${FORGE_REF:?FORGE_REF is not set and $pinned_rel does not define it}"
: "${NOSQL_REF:?NOSQL_REF is not set and $pinned_rel does not define it}"
FORGE_REPO_URL=${FORGE_REPO_URL:-https://github.com/rusnakdima/forge.git}
NOSQL_REPO_URL=${NOSQL_REPO_URL:-https://github.com/rusnakdima/nosql_orm.git}

# A hub-mode package carries no content: the app pulls its tree at first run,
# so the checkout legitimately has no schemas_db. Still catch a wrong app dir.
if [[ ${CONTENT_MODE:-bundle} == hub ]]; then
  [[ -f $repo_dir/schemas_db/$APP_SLUG/manifest.json ]] ||
    note "no bundled content at $repo_dir/schemas_db/$APP_SLUG (content-mode: hub)"
else
  [[ -f $repo_dir/schemas_db/$APP_SLUG/manifest.json ]] ||
    die "no app content at $repo_dir/schemas_db/$APP_SLUG/manifest.json"
fi

# git with the optional checkout token. `http.extraheader` is scoped to the
# one command, so the credential never lands in a git config file on disk.
git_net() {
  if [[ -n ${FORGE_CHECKOUT_TOKEN:-} ]]; then
    local auth
    auth=$(printf 'x-access-token:%s' "$FORGE_CHECKOUT_TOKEN" | base64 | tr -d '\n')
    git -c "http.extraheader=AUTHORIZATION: basic $auth" "$@"
  else
    git "$@"
  fi
}

checkout_ref() { # <label> <url> <ref> <dir>
  local label=$1 url=$2 ref=$3 dir=$4 head
  if [[ -e $dir ]]; then
    git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
      die "$dir exists and is not a git checkout; refusing to touch it"
    head=$(git -C "$dir" rev-parse HEAD)
    if [[ $head == "$ref" ]]; then
      note "$label already checked out at $ref ($dir)"
      return
    fi
    die "$dir is at $head, not $ref; move it away or set $label to a matching ref"
  fi
  note "cloning $url -> $dir"
  git_net clone --quiet --filter=blob:none --no-checkout "$url" "$dir"
  # A blobless clone is a promisor remote: even reading an object can
  # lazily fetch from it, so every command here carries the token header.
  if ! git_net -C "$dir" cat-file -e "$ref^{commit}" 2>/dev/null; then
    note "fetching $ref from $url"
    git_net -C "$dir" fetch --quiet origin "$ref" ||
      die "$label=$ref is not available from $url"
    git_net -C "$dir" cat-file -e "$ref^{commit}" 2>/dev/null ||
      die "$label=$ref is not available from $url"
  fi
  git_net -C "$dir" -c advice.detachedHead=false checkout --quiet "$ref"
  note "$label ready at $ref ($dir)"
}

checkout_ref FORGE_REF "$FORGE_REPO_URL" "$FORGE_REF" "$ws_dir/forge"
checkout_ref NOSQL_REF "$NOSQL_REPO_URL" "$NOSQL_REF" "$ws_dir/nosql_orm"

note "workspace ready: $ws_dir"
