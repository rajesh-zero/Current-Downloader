#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
codesign --verify --strict Current.app
# Preview and test bundles must never become handlers for production links.
python3 - <<'PYTEST'
import plistlib
from pathlib import Path
for path in Path('.build').rglob('*.app/Contents/Info.plist'):
    with path.open('rb') as stream:
        info = plistlib.load(stream)
    schemes = {s.lower() for entry in info.get('CFBundleURLTypes', []) for s in entry.get('CFBundleURLSchemes', [])}
    if info.get('CFBundleIdentifier') == 'local.current.transfers' or 'currentdl' in schemes:
        raise SystemExit(f'Unexpected Current registration in {path}')
PYTEST
for file in Browser/Extension/*.js; do node --check "$file"; done
node Tests/extension.js
node Tests/chrome-downloads.js
node Tests/popup.js
bash Tests/smoke.sh
bash Tests/ui.sh
bash Tests/menu-lifetime.sh
swiftc -parse-as-library Sources/Social.swift Tests/SocialSession.swift -o .build/test-session
.build/test-session
bash Tests/profile.sh
for test in restarts archive record artwork export space mirrors renew keepalive engine check extractor media selection social; do
  .venv/bin/python "Tests/$test.py"
done
