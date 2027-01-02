#!/usr/bin/env bash
#
# check.sh - static checks for the forge-ci tree, run by self-check.yml.
#
# Verifies, without building anything:
#   * every shell script parses (bash -n) and passes shellcheck when installed;
#   * every workflow and action YAML parses;
#   * every `$/<path>` reference resolves to an existing workflow or action;
#   * inputs/secrets are declared before they are used;
#   * a caller's `with:`/`secrets:` names match the called workflow's or
#     action's declarations;
#   * composite actions are well formed (runs.using composite, run steps have
#     a shell);
#   * nothing hardcodes a network port.
#
# Usage: scripts/check.sh

set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
fail=0

ok() { printf 'ok    %s\n' "$1"; }
bad() {
  printf 'FAIL  %s\n' "$1" >&2
  fail=1
}

# --- shell scripts ----------------------------------------------------------

while IFS= read -r script; do
  if bash -n "$script" 2>/dev/null; then
    ok "bash -n ${script#"$root"/}"
  else
    bad "bash -n ${script#"$root"/}"
  fi
done < <(find "$root" -type f -name '*.sh' | sort)

if command -v shellcheck >/dev/null 2>&1; then
  # -x follows the `source ../shared/package-common.sh` directives;
  # .shellcheckrc resolves them relative to each script (source-path=SCRIPTDIR).
  mapfile -t scripts < <(find "$root" -type f -name '*.sh' | sort)
  if shellcheck -x "${scripts[@]}"; then
    ok "shellcheck"
  else
    bad "shellcheck"
  fi
else
  echo "skip  shellcheck (not installed)"
fi

# --- YAML and structure -----------------------------------------------------

if python3 -c 'import yaml' 2>/dev/null; then
  if python3 - "$root" <<'PY'
import pathlib
import re
import sys

import yaml

root = pathlib.Path(sys.argv[1])
problems = []


def rel(path):
    return str(path.relative_to(root))


def load(path):
    with open(path, encoding="utf-8") as handle:
        return yaml.safe_load(handle)


workflow_paths = sorted((root / ".github" / "workflows").glob("*.yml"))
action_paths = sorted(root.glob("actions/*/action.yml"))
docs = {path: load(path) for path in workflow_paths + action_paths}

# Parse and shape checks.
for path, doc in docs.items():
    if not isinstance(doc, dict):
        problems.append(f"{rel(path)}: not a mapping")
        continue
    if path in workflow_paths:
        if "jobs" not in doc:
            problems.append(f"{rel(path)}: no jobs")
        if doc.get("on", doc.get(True)) is None:
            problems.append(f"{rel(path)}: no on:")
    else:
        if (doc.get("runs") or {}).get("using") != "composite":
            problems.append(f"{rel(path)}: runs.using is not composite")
        for step in (doc.get("runs") or {}).get("steps") or []:
            if "run" in step and "shell" not in step:
                problems.append(f"{rel(path)}: a run step has no shell")

# Input declarations come from both triggers (a dispatch workflow declares
# its inputs under `workflow_dispatch`); secret declarations exist only for
# `workflow_call` - a dispatch-only workflow draws repo/org secrets and has
# nothing to declare. The third flag says whether secrets must be declared.
declared = {}
for path in workflow_paths:
    triggers = docs[path].get("on", docs[path].get(True)) or {}
    triggers = triggers if isinstance(triggers, dict) else {}
    call = triggers.get("workflow_call") or {}
    dispatch = triggers.get("workflow_dispatch") or {}
    dispatch = dispatch if isinstance(dispatch, dict) else {}
    declared[path] = (
        set((call.get("inputs") or {})) | set((dispatch.get("inputs") or {})),
        set((call.get("secrets") or {})),
        bool(call),
    )


def check_uses(text, where, with_keys, secret_keys):
    for ref in sorted(set(re.findall(r"uses:\s*(\$/[\w./-]+)", text))):
        if ref.endswith("@") or re.search(re.escape(ref) + r"@", text):
            problems.append(f"{where}: {ref} must not carry an @ref")
        target = root / ref[2:]
        if not target.exists():
            problems.append(f"{where}: unresolved {ref}")
    for ref in sorted(set(re.findall(r"uses:\s*(\$/[\w./-]+)", text))):
        target = root / ref[2:]
        if not target.exists():
            continue
        if target.is_dir() and (target / "action.yml").is_file():
            inputs = set((load(target / "action.yml") or {}).get("inputs") or {})
            for key in with_keys.pop(ref, ()):
                if key not in inputs:
                    problems.append(f"{where}: action input {key} is not declared by {ref}")
        elif target in declared:
            inputs, secrets, declares_secrets = declared[target]
            for key in with_keys.pop(ref, ()):
                if key not in inputs:
                    problems.append(f"{where}: workflow input {key} is not declared by {ref}")
            for key in secret_keys.pop(ref, ()):
                if declares_secrets and key not in secrets:
                    problems.append(f"{where}: workflow secret {key} is not declared by {ref}")


for path in workflow_paths:
    text = path.read_text(encoding="utf-8")
    doc = docs[path]
    where = rel(path)
    with_keys, secret_keys = {}, {}
    for job_id, job in (doc.get("jobs") or {}).items():
        uses = job.get("uses") or ""
        if uses.startswith("$/"):
            with_keys[uses] = set(job.get("with") or {})
            secret_keys[uses] = set(job.get("secrets") or {})
        for step in job.get("steps") or []:
            uses = step.get("uses") or ""
            if uses.startswith("$/"):
                with_keys.setdefault(uses, set()).update(step.get("with") or {})
    check_uses(text, where, with_keys, secret_keys)

    inputs, secrets, declares_secrets = declared[path]
    for name in sorted(set(re.findall(r"inputs\.([A-Za-z0-9_-]+)", text))):
        if name not in inputs:
            problems.append(f"{where}: input {name} is used but not declared")
    for name in sorted(set(re.findall(r"secrets\.([A-Za-z0-9_-]+)", text))):
        if declares_secrets and name not in secrets:
            problems.append(f"{where}: secret {name} is used but not declared")

for path in action_paths:
    text = path.read_text(encoding="utf-8")
    inputs = set((docs[path].get("inputs") or {}))
    for name in sorted(set(re.findall(r"inputs\.([A-Za-z0-9_-]+)", text))):
        if name not in inputs:
            problems.append(f"{rel(path)}: input {name} is used but not declared")

# No hardcoded network ports in the YAML (ports belong to runtime config).
port = re.compile(r"(?:localhost|127\.0\.0\.1):\d{2,5}\b|--port[= ]\d+")
for path in workflow_paths + action_paths:
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        if port.search(line):
            problems.append(f"{rel(path)}:{number}: hardcoded port: {line.strip()}")

for problem in problems:
    print(f"  {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
PY
  then
    ok "YAML parses and the workflow/action structure is consistent"
  else
    bad "YAML or the workflow/action structure"
  fi
else
  echo "skip  YAML and structure checks (PyYAML not installed)"
fi

if bash "$root/scripts/tests/test-package-hub.sh"; then
  ok "Desktop deployment reader and mode isolation"
else
  bad "Desktop deployment reader and mode isolation"
fi

if bash "$root/scripts/tests/test-linux-versions.sh"; then
  ok "Linux preview and stable versions"
else
  bad "Linux preview and stable versions"
fi

if python3 -B "$root/scripts/tests/test-update-signing.py"; then
  ok "Signed Linux update and rejected metadata"
else
  bad "Signed Linux update and rejected metadata"
fi

if python3 -c 'import yaml' 2>/dev/null; then
  if python3 -B "$root/scripts/tests/test-release-cache.py"; then
    ok "Release cache isolation and pinned dx reuse"
  else
    bad "Release cache isolation and pinned dx reuse"
  fi
fi

if ((fail)); then
  echo "check: FAILED" >&2
  exit 1
fi
echo "check: PASS"
