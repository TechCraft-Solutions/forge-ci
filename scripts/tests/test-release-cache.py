"""Check the release dependency cache boundaries without a network or package."""
from pathlib import Path
import subprocess
import tempfile
import os

import yaml

root = Path(__file__).resolve().parents[2]


def steps(file, job):
    return yaml.safe_load((root / ".github/workflows" / file).read_text())["jobs"][job]["steps"]


def cache(items):
    [action] = [s for s in items if s.get("uses") == "Swatinem/rust-cache@v2"]
    opts = action["with"]
    assert not opts["cache-workspace-crates"] and not opts["cache-bin"]
    assert not opts.get("cache-on-failure", False)
    return opts


reader = steps("app-release.yml", "verify-client")
assert cache(reader)["shared-key"] == "forge-reader-check"
assert any("target/debug/forge-check-client" in s.get("run", "") for s in reader)
desktop = cache(steps("app-desktop.yml", "build"))
assert "matrix.name" in desktop["shared-key"]
apk = steps("app-android.yml", "apk")
android = cache(apk)
assert "ANDROID_NDK_VERSION" in android["shared-key"]
assert "ANDROID_TARGET" in android["shared-key"]
[package] = [s for s in apk if s.get("uses") == "$/actions/package-android"]
base = package["env"]["FORGE_CARGO_TARGET_DIR"].replace("${{ github.workspace }}", "/runner")
workspace, subtree = android["workspaces"].split(" -> ")
cached = Path("/runner", workspace, subtree.replace("${{ env.ANDROID_TARGET }}", "abi"))
assert cached.resolve() == Path(base, "abi")
assert [s["with"]["path"] for s in apk if s.get("uses") == "actions/cache@v4"] == ["~/.cargo/bin/dx"]

install = yaml.safe_load((root / "actions/package-android/action.yml").read_text())["runs"]["steps"][0]["run"]
with tempfile.TemporaryDirectory() as temp:
    def fake(name, command):
        path = Path(temp, name)
        path.write_text("#!/bin/sh\n" + command + "\n")
        path.chmod(0o700)

    fake("cargo", 'echo "$@" >> calls; echo 0.7.12 > version')
    fake("dx", 'echo "dioxus $(cat version)"')
    for version in ("0.7.12", "0.7.11", "0.7.12"):
        Path(temp, "version").write_text(version)
        subprocess.run(["bash", "-c", install], cwd=temp, check=True,
                       env=dict(PATH=temp + ":" + os.defpath, DIOXUS_CLI_VERSION="0.7.12"))
    assert Path(temp, "calls").read_text().splitlines() == [
        "install dioxus-cli --version =0.7.12 --locked --force"]
