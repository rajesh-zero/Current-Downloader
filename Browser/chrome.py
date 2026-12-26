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
manifest["optional_permissions"] = ["nativeMessaging","downloads"]
manifest["icons"] = {str(n): f"icon{n}.png" for n in (16,32,48,128)}
manifest["action"]["default_icon"] = manifest["icons"]
archive = out / f"Send-to-Current-{manifest['version']}-Chrome.zip"
with ZipFile(archive, "w", compression=ZIP_DEFLATED) as package:
    package.writestr("manifest.json", json.dumps(manifest, indent=2))
    popup = (src/"popup.html").read_text().replace("<h2>Current</h2>", """<h2>Current</h2>
<div id="activity" role="status"></div>
<details hidden id="pairing"><summary>Mac connection</summary>
<p>In Current Settings → Browser integration, pair this extension ID to see live transfer totals.</p>
<code id="extensionID"></code><p><button id="connect">Connect to Current</button></p>
<label><input type="checkbox" id="takeOver"> Hand off browser downloads on sites with capture enabled</label>
<p>Chrome pauses eligible downloads. Once Current opens the review, Chrome cancels its copy. If Current cannot accept it, Chrome resumes.</p></details>
<script src="chrome-status.js"></script>""")
    package.writestr("popup.html", popup)
    package.writestr("background.js", (src/"background.js").read_text()+"\n"+(root/"Browser/Chrome/chrome-downloads.js").read_text())
    package.write(root/"Browser/Chrome/chrome-status.js", "chrome-status.js")
    for name in ("popup.js", "video.js", "media-rules.js"):
        package.write(src/name, name)
    for n, name in manifest["icons"].items():
        subprocess.run(["sips", "-z", n, n, icons/"icon_128x128.png", "--out", out/name],
                       check=True, stdout=subprocess.DEVNULL)
        package.write(out/name, name)
print(archive)
