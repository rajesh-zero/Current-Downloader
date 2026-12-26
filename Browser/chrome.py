"""Build an allowlisted Chrome Web Store ZIP with the manifest at its root."""
import json
from pathlib import Path
import subprocess
import sys
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parents[1]
subprocess.run([sys.executable, "Browser/package.py"], cwd=root, check=True)
src = root / "Browser/Extension"
out = root / ".build/chrome"
out.mkdir(parents=True, exist_ok=True)
icons = out / "Current.iconset"
icons.mkdir(exist_ok=True)
subprocess.run(["swift", "Tools/Icon.swift", icons], cwd=root, check=True)
manifest = json.loads((src / "manifest.json").read_text())
manifest["icons"] = {str(n): f"icon{n}.png" for n in (16,32,48,128)}
manifest["action"]["default_icon"] = manifest["icons"]
archive = out / f"Send-to-Current-{manifest['version']}-Chrome.zip"
with ZipFile(archive, "w", compression=ZIP_DEFLATED) as package:
    package.writestr("manifest.json", json.dumps(manifest, indent=2))
    for name in ("popup.html", "popup.js", "video.js", "background.js", "media-rules.js"):
        package.write(src/name, name)
    for n, name in manifest["icons"].items():
        subprocess.run(["sips", "-z", n, n, icons/"icon_128x128.png", "--out", out/name],
                       check=True, stdout=subprocess.DEVNULL)
        package.write(out/name, name)
print(archive)
