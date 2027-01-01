# forge-ci

Shared GitHub Actions CI for Forge apps: one reusable release pipeline and the
packaging actions it runs, so every app repository carries only a thin caller
instead of its own copy of the desktop/Android/publish workflows.

Published at `TechCraft-Solutions/forge-ci`. Apps consume it by tag.

## Desktop updates

The desktop build supplies the repository, bundle and package version to Forge. A versioned TechCraft-Solutions build can check for stable releases from About. Generic runners and unversioned builds have no update identity.

For x86-64 Linux AppImages configure the caller's `FORGE_UPDATE_PUBLIC_KEY` variable with the base64 encoding of the 32-byte Ed25519 public key. Pass the matching PEM through the protected `FORGE_UPDATE_SIGNING_KEY` secret to the publish job only. Keep signing material outside the workspace, packages and build jobs. Without a public key, the app uses the official release page. With one configured, a missing or mismatched signer fails publication.

The stable job signs `forge-linux.json` as `forge-linux.sig` for the single version-matched image. Verify with `bash scripts/check.sh` using Python 3.11+, PyYAML and OpenSSL 3. Before rollout, test a signed upgrade on a disposable host and verify startup, data compatibility and rollback. Older packages need a manual upgrade to a build with the trusted key. Pin compatible Forge, nosql_orm and workflow revisions together.

Only a user-owned portable image in a private writable directory can be replaced. A previous image remains alongside it as `<stem>.<old-version>.previous.AppImage`. Early launch failure restores it automatically. For a later failure, close both versions and relaunch the preserved image. Application data is outside the binary rollback.

## Requirements

- github.com (not GitHub Enterprise Server): the workflows compose actions
  with the `$/` self-repository reference, which GHES does not support.
- The app repository is public, or forge-ci's Actions access policy allows it.
- The caller grants `contents: write` so the pipeline can publish the release.

## Usage: a caller in an app repository

The app keeps one workflow, e.g. `.github/workflows/release.yml`:

```yaml
name: Release

on:
  push:
    tags: ['v*']
  workflow_dispatch:
    inputs:
      tag:
        description: Existing tag to (re)build and publish
        required: true

permissions:
  contents: write

concurrency:
  group: release-${{ inputs.tag || github.ref }}
  cancel-in-progress: false

jobs:
  release:
    uses: TechCraft-Solutions/forge-ci/.github/workflows/app-release.yml@v1
    with:
      app_name: OmniRank
      app_slug: omnirank
      bundle_id: com.tcs.omnirank
      app_description: Rank OpenRouter LLM candidates by real benchmark value
      platforms: linux,windows,macos,android
    secrets:
      FORGE_CHECKOUT_TOKEN: ${{ secrets.FORGE_CHECKOUT_TOKEN }}
      ANDROID_KEY_BASE64: ${{ secrets.ANDROID_KEY_BASE64 }}
      ANDROID_KEY_ALIAS: ${{ secrets.ANDROID_KEY_ALIAS }}
      ANDROID_KEY_PASSWORD: ${{ secrets.ANDROID_KEY_PASSWORD }}
      # Optional Discord announcement; unset secrets simply skip it.
      DISCORD_BOT_TOKEN: ${{ secrets.DISCORD_BOT_TOKEN }}
      DISCORD_WEBHOOK_URL: ${{ secrets.WEBHOOK_URL }}
```

Pushing a `v*` tag builds the selected platforms and publishes one GitHub
Release; dispatching the workflow with an existing tag republishes it.

## What the pipeline does

| Reusable workflow | Jobs |
|---|---|
| `.github/workflows/app-release.yml` | fans out to the two below, then publishes the release and optionally announces it on Discord |
| `.github/workflows/app-desktop.yml` | Linux/Windows/macOS matrix: workspace, build, package, upload artifacts |
| `.github/workflows/app-android.yml` | JDK 21 + Android SDK/NDK: build, sign, verify the release APK |

`app-desktop.yml` and `app-android.yml` are also callable directly, e.g. for
pull-request builds without publishing.

### `app-release.yml` inputs

| Input | Required | Default | Meaning |
|---|---|---|---|
| `app_name` | yes | | Display name (`OmniRank`) |
| `app_slug` | yes | | Content directory, crate and binary name (`omnirank`) |
| `bundle_id` | yes | | Application id (`com.tcs.omnirank`) |
| `app_description` | no | `""` | One-line description for the Linux package |
| `platforms` | no | `linux,windows,macos,android` | Comma-separated platforms to build |
| `channel` | no | `stable` | Anything but `stable` marks the release a prerelease |
| `publish` | no | `true` | `false` builds artifacts without a release |
| `tag` | no | `""` | Existing tag to rebuild (default: the pushed tag) |
| `forge_ref` | no | `""` | forge commit, overrides the app's pinned refs |
| `forge_notes` | no | `""` | Engine release notes, published as the "Engine updates (Forge)" section of the release |
| `nosql_ref` | no | `""` | nosql_orm commit, overrides the app's pinned refs |
| `content_mode` | no | `bundle` | `bundle` stages schemas_db; `hub` ships NO content (the program pulls its tree from the Forge hub) |
| `hub_config` | no | `""` | KEY=VALUE file (`FORGE_HUB_URI`, `FORGE_HUB_DATABASE`) staged as `hub.env` |

`app-desktop.yml` additionally accepts `pinned_refs`, `app_dir`,
`content_dir`, `crate`, `ref` and `version`; `app-android.yml` accepts
`pinned_refs`, `app_dir`, `content_dir` and `ref`. The defaults fit a standard
Forge app layout and normally need no change.

A `content_mode: hub` package carries only the thin shell and the engine: the
app tree (and the shared `com.tcs.forge` catalogue) is pulled from MongoDB at
boot. Point it at a hub with `hub_config`, or the first-run setup page asks.

## Secrets

All are optional; a missing one degrades the build instead of failing it
except where noted.

| Secret | Used by | Purpose |
|---|---|---|
| `FORGE_CHECKOUT_TOKEN` | desktop, android | Token when `forge`/`nosql_orm` are private. Handed to git as a per-command header, never written to disk or printed |
| `ANDROID_KEY_BASE64` | android | Base64 of the release `.jks` keystore. Without it an unsigned APK is built |
| `ANDROID_KEY_ALIAS` | android | Key alias inside the keystore |
| `ANDROID_KEY_PASSWORD` | android | Keystore and key password |
| `DISCORD_BOT_TOKEN` | notify | Bot token for the announcement |
| `DISCORD_WEBHOOK_URL` | notify | Discord forum webhook; without it the announcement is skipped |

The keystore and its passwords exist only as secrets. Nothing in this
repository contains a credential.

## Engine refs: pinning and overriding

An app pins the engine commits it builds against in `ci/pinned-refs.env`:

```
FORGE_REF=<40-hex commit>
NOSQL_REF=<40-hex commit>
FORGE_REPO_URL=https://github.com/rusnakdima/forge.git
NOSQL_REPO_URL=https://github.com/rusnakdima/nosql_orm.git
```

The `prepare-workspace` action reads it from the app checkout. Resolution
order, highest first:

1. `forge_ref` / `nosql_ref` inputs to the reusable workflow;
2. `FORGE_REF` / `NOSQL_REF` in the environment;
3. `ci/pinned-refs.env` in the app.

The workspace is reconstructed as `app/` beside `forge/` beside `nosql_orm/`,
non-destructively: an engine checkout already at the requested commit is
reused, one at a different commit is a loud error, never a reset.

## App conventions

The packaging actions default to these paths in the app checkout; every one
can be overridden by an action input:

| File | Conventional path |
|---|---|
| Linux/macOS launcher | `packaging/launcher/<slug>-launcher.sh` |
| Windows launcher | `packaging/launcher/<slug>.cmd` |
| Desktop entry | `packaging/<slug>.desktop` |
| Icon | `packaging/<slug>.svg` |
| Content | `schemas_db/` (must hold `<slug>/manifest.json`) |
| Pinned refs | `ci/pinned-refs.env` |

The launchers are app-owned: they seed the packaged content into the
platform data directory and start the thin shell.

## Deployment hub

A package can carry the hub it was built for, so the app never asks for the
address on first run. Every packaging action accepts a `hub-config` input (a
KEY=VALUE file with `FORGE_HUB_URI` and optionally `FORGE_HUB_DATABASE`), and
the same variables are read from the build environment when the input is
empty; the environment wins:

```yaml
with:
  hub-config: ci/hub.env   # or export FORGE_HUB_URI / FORGE_HUB_DATABASE
```

- Desktop packages stage `hub.env` (mode 0600) in the share directory beside
  `schemas_db/` - never inside it. The app launcher seeds it into the app-data
  directory.
- Android embeds the values in the APK; the installer writes `hub.env`
  owner-only at boot.
- The engine resolves environment > `hub.env` > saved `hub.json` > manifest
  `schema_source` > default. A usable `hub.env` skips the first-run setup
  page; an unusable one is reported by class only and the setup page stays.
- Values are never printed: dry runs show the address masked. Keep the file
  out of the repository (it is a credential), e.g. materialize it from a
  secret in the workflow.

## Versioning policy

- Apps reference the moving major tag `@v1`.
- `v1` moves **only after a release proves it**: a real app release run
  against the new forge-ci commit has to pass (desktop + Android + publish)
  before the tag is force-updated. A breaking input change gets `@v2`
  instead; `v1` stays on the last proven commit.
- The tag is annotated and points at a commit on the default branch.

## Repository layout

```
forge-ci/
├── .github/workflows/
│   ├── app-release.yml     reusable entry point (workflow_call)
│   ├── app-desktop.yml     reusable desktop matrix
│   ├── app-android.yml     reusable Android build
│   └── self-check.yml      runs on this repository's pushes and PRs
├── actions/
│   ├── prepare-workspace/  pinned-refs clone of forge + nosql_orm
│   ├── package-linux/      .deb + AppImage
│   ├── package-macos/      .app + .dmg + .zip
│   ├── package-windows/    .zip
│   ├── package-android/    signed release APK + signature check
│   └── shared/             package-common.sh, sourced by the package actions
└── scripts/
    └── check.sh            static validation (scripts, YAML, references)
```

The workflows compose the actions with `$/...`, so a called workflow always
uses the actions at the same commit as itself - the tag versions everything
together.

## Local checks

```bash
bash scripts/check.sh      # bash -n, shellcheck if installed, YAML and structure
actionlint                 # if installed
```

The packaging actions can be dry-run against any app checkout:

```bash
cd path/to/App
APP_DIR=. APP_NAME=OmniRank APP_SLUG=omnirank BUNDLE_ID=com.tcs.omnirank \
  bash ../forge-ci/actions/package-linux/package-linux.sh \
  --binary target/release/omnirank --dry-run
```
