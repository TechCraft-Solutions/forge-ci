# Changelog

All notable changes to forge-ci, the shared Forge app release pipeline, are documented here.

## [Unreleased]

### Added
- App releases separate "Engine updates (Forge)" (the `forge_notes` input) from "App updates" (GitHub's generated notes).

### Fixed
- Android packaging probes `build-app.sh --help` for `--icon-dir`: a stale pinned forge ref warns and keeps the default icon instead of failing the APK build.
- Ignore actionlint diagnostics for the `$/` repository shorthand.

## [1.16] - 2026-12-20
### Fixed
- Flatpak bundles the libraries the GNOME runtime lacks.

## [1.15] - 2026-12-20
### Added
- Android build accepts the app-owned launcher icon.
### Fixed
- Upload the rpm and Windows installer assets.
- The check reads dispatch inputs and requires secret declarations only for `workflow_call`.

## [1.14] - 2026-12-20
### Fixed
- Ship the AppStream description the Flatpak metadata needs.

## [1.13] - 2026-12-20
### Fixed
- Current GNOME runtime in the Flatpak action default.

## [1.12] - 2026-12-20
### Changed
- Generic GitHub setup tooling now lives here.
### Fixed
- Current GNOME Flatpak runtime and the NSIS install path.

## [1.11] - 2026-12-20
### Added
- AppImage library bundling plus rpm and Windows installer packages.
### Fixed
- Stage the rpm payload under the package root.

## [1.10] - 2026-12-20
### Added
- Build and upload `.flatpak` on Linux through the shared package-flatpak action.

## [1.9] - 2026-12-20
### Added
- One parameterized package-flatpak action.
- Kernel fan-out workflow and app registry.
### Changed
- Packaging enforces the dev/prod hub mode.

## [1.8] - 2026-12-19
### Added
- Hub address wired from secrets into every package.

## [1.7] - 2026-12-19
### Fixed
- Sign the finished APK with apksigner instead of dx `jks_file`.

## [1.6] - 2026-12-18
### Fixed
- act-local fixes, a green self-check and content-free packaging; the shared pipeline is published.

## Earlier releases (v1–v1.5) - 2026-12-18
### Added
- Shared reusable Forge app release workflows and packaging actions.
### Fixed
- CRLF stripped from pinned values, with LF enforced in the repo.
- The removed Android `tools` SDK package is no longer installed.
- protoc installed for etcd-client on every runner.
- Engine stylesheet generated in a clean checkout.
