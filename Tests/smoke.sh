#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'if [ -n "${server:-}" ]; then kill "$server"; fi; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/Smoke.app/Contents/"{MacOS,Resources}
ln -s "$PWD/.venv" "$tmp/.venv"
cp worker.py media-rules.json "$tmp/Smoke.app/Contents/Resources/"
if [ -d Current.app/Contents/Resources/runtime ]; then
  cp -cR Current.app/Contents/Resources/runtime "$tmp/Smoke.app/Contents/Resources/"
  unlink "$tmp/.venv"
fi
# A test process must never claim the app’s URL schemes or document types.
cat > "$tmp/Smoke.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>CurrentSmoke</string>
<key>CFBundleExecutable</key><string>CurrentSmoke</string>
<key>CFBundleIdentifier</key><string>local.current.tests.smoke</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc Sources/PreferenceSync.swift Sources/PhoneInbox.swift Sources/History.swift Sources/HistoryCipher.swift Sources/Queue.swift Sources/MediaInspector.swift Sources/Social.swift Tests/Smoke.swift -o "$tmp/Smoke.app/Contents/MacOS/CurrentSmoke"
mkdir "$tmp/web"
echo "data" > "$tmp/web/binary"
ffmpeg -loglevel error -f lavfi -i sine=duration=1 "$tmp/web/test.m4a"
echo '<html><head><title>Fixture</title></head><body><audio controls src="/test.m4a"></audio></body></html>' > "$tmp/web/index.html"
.venv/bin/python -u -m http.server 0 --bind 127.0.0.1 --directory "$tmp/web" > "$tmp/log" &
server=$!
for i in {1..40}; do [ -s "$tmp/log" ] && break; sleep .1; done
port=$(awk '/Serving HTTP/{print $6}' "$tmp/log")
"$tmp/Smoke.app/Contents/MacOS/CurrentSmoke" "http://127.0.0.1:$port/index.html"
