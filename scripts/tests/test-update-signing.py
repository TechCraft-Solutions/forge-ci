"""Exercise the publish job's isolated signing step using only synthetic bytes."""
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import yaml

workflow = Path(__file__).resolve().parents[2] / '.github/workflows/app-release.yml'
steps = yaml.safe_load(workflow.read_text())['jobs']['publish']['steps']
sign = next(step for step in steps if step['name'] == 'Sign the portable Linux update')
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    release = root / 'release'
    release.mkdir()
    image = release / 'Example-0.1.1-x86_64.AppImage'
    image.write_bytes(b'\x7fELF\x02\x01\x01\x00AI\x02test')
    key = subprocess.check_output(['openssl', 'genpkey', '-algorithm', 'ED25519'])
    der = subprocess.check_output(['openssl', 'pkey', '-pubout', '-outform', 'DER'], input=key)
    public = root / 'public.der'
    public.write_bytes(der)
    env = dict(PATH=os.defpath, TMPDIR=directory, TAG='v0.1.1', GITHUB_REPOSITORY='TechCraft-Solutions/Example',
               SIGNING_KEY=key.decode(), PUBLIC_KEY=base64.b64encode(der[-32:]).decode())
    for overrides in [{'TAG': 'v0.1.1-rc'}, {'TAG': 'v0.2.0'}, {'PUBLIC_KEY': ''}, {'GITHUB_REPOSITORY': 'Other/Example'}]:
        attempt = subprocess.run([sys.executable, '-c', sign['run']], cwd=root, env={**env, **overrides},
                                 stderr=subprocess.PIPE)
        assert attempt.returncode and not (release / 'forge-linux.sig').exists()
    subprocess.run([sys.executable, '-c', sign['run']], cwd=root, env=env, check=True)
    manifest = release / 'forge-linux.json'
    data = json.loads(manifest.read_bytes())
    assert data == dict(repository=env['GITHUB_REPOSITORY'], version='0.1.1', platform='linux-x86_64',
                        asset=image.name, bytes=image.stat().st_size,
                        sha256=base64.b64encode(hashlib.sha256(image.read_bytes()).digest()).decode())
    subprocess.run(['openssl', 'pkeyutl', '-verify', '-rawin', '-pubin', '-inkey', public,
                    '-keyform', 'DER', '-sigfile', release / 'forge-linux.sig', '-in', manifest], check=True)
