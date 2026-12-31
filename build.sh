#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
for tool in swiftc uv node ffmpeg ffprobe; do
  if ! command -v "$tool" >/dev/null; then
    echo "Missing $tool. See the build instructions in README.md." >&2
    exit 1
  fi
done
source Tools/signing.sh
if [ ! -x .venv/bin/python ]; then
  uv venv --managed-python --python 3.12 .venv
fi
uv pip sync --python .venv/bin/python requirements.txt
mkdir -p .build
stage=$(mktemp -d .build/update.XXXXXX)
# Keep failed builds from exposing extra Current.app handlers to Launch Services.
trap 'rm -rf "$stage"' EXIT
app="$stage/Current.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources/Browser"
optimization=-O
if [[ "${1:-}" == --quick ]]; then optimization=-Onone; fi
if [[ "$current_sign_mode" == local ]]; then
  source Tools/history-helper.sh
  swiftc "$optimization" -swift-version 5 -parse-as-library -D CURRENT_LOCAL "$stage/SigningConfig.swift" Sources/*.swift -o "$app/MacOS/Current"
else
  swiftc "$optimization" -swift-version 5 -parse-as-library Sources/*.swift -o "$app/MacOS/Current"
fi
swiftc "$optimization" Tools/NativeHTTP.swift -o "$app/MacOS/CurrentHTTP"
sign_current "$app/MacOS/CurrentHTTP"
swiftc "$optimization" Tools/BrowserBridge.swift -o "$app/MacOS/CurrentBrowser"
sign_current "$app/MacOS/CurrentBrowser"
cp worker.py media-rules.json "$app/Resources/"
cp Info.plist "$app/"
chrome_zip="$(.venv/bin/python Browser/chrome.py)"
cp -R Browser/{Extension,Firefox,iPhone,Setup.html} "$app/Resources/Browser/"
unzip -q "$chrome_zip" -d "$app/Resources/Browser/Chrome"
if [ ! -f .build/Current.icns ] || [ Tools/Icon.swift -nt .build/Current.icns ]; then
  mkdir -p .build/Current.iconset
  swift Tools/Icon.swift .build/Current.iconset
  iconutil -c icns .build/Current.iconset
fi
cp .build/Current.icns "$app/Resources/"
cp .build/Current.iconset/icon_128x128.png Browser/Safari/icon128.png
sips -z 48 48 Browser/Safari/icon128.png --out Browser/Safari/icon48.png >/dev/null
cp -R Browser/Safari "$app/Resources/Browser/"
bash Safari/build.sh "$app"
if [ "${1:-}" != --quick ]; then
  if [ ! -f .build/pack/ready ] || [ Tools/runtime.py -nt .build/pack/ready ] || [ Tools/precompile.py -nt .build/pack/ready ] || [ requirements.txt -nt .build/pack/ready ]; then
    .venv/bin/python Tools/runtime.py "$stage"
    mkdir -p .build/pack
    if [ -d .build/pack/runtime ]; then mv .build/pack/runtime "$stage/previous-runtime"; fi
    mv "$stage/runtime" .build/pack/runtime
    touch .build/pack/ready
  fi
  cp -cR .build/pack/runtime "$app/Resources/"
  .venv/bin/python Tools/notices.py "$app/Resources"
fi
if [[ "$current_sign_mode" == distribution ]]; then
  while IFS= read -r -d '' file; do
    if file -b "$file" | grep -q Mach-O; then sign_current "$file"; fi
  done < <(find "$app/Resources/runtime" -type f -print0)
fi
sign_current "$stage/Current.app"
codesign --verify "$stage/Current.app"
.venv/bin/python - "$stage/Current.app" <<'PY'
import ctypes,sys,os,shutil
from pathlib import Path
built=Path(sys.argv[1])
if Path('Current.app').exists():
    lib=ctypes.CDLL(None,use_errno=True)
    if lib.renamex_np(os.fsencode(built),b'Current.app',2):
        raise OSError(ctypes.get_errno())
    shutil.rmtree(built)
else:
    built.rename('Current.app')
shutil.rmtree(built.parent)
PY
