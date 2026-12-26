#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
app="$folder/OfferTest.app/Contents"
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.current.tests.offer</string>
<key>CFBundleExecutable</key><string>OfferTest</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key><array><string>currentoffertest</string></array></dict></array>
</dict></plist>
PLIST
sed -e 's/local.current.transfers/local.current.tests.offer/g' -e 's/currentdl:/currentoffertest:/g' Tools/BrowserBridge.swift > "$folder/Host.swift"
swiftc "$folder/Host.swift" -o "$app/MacOS/CurrentBrowser"
cat > "$folder/main.swift" <<'SWIFT'
import AppKit
@MainActor final class Receiver:NSObject,NSApplicationDelegate {
    let store = QueueStore(history:Bundle.main.bundleURL.deletingLastPathComponent().appending(path:"db/queue.json"),monitor:false)
    func application(_ application:NSApplication, open urls:[URL]) {
        guard var c = URLComponents(url:urls[0],resolvingAgainstBaseURL:false),
              c.scheme=="currentoffertest" else { exit(2) }
        c.scheme="currentdl"
        store.receive(c.url!)
        if let request=store.mediaRequests.first {
            try! Data(request.url.utf8).write(to:Bundle.main.bundleURL.deletingLastPathComponent().appending(path:"receipt"))
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { exit(0) }
    }
}
MainActor.assumeIsolated {
let app = NSApplication.shared
let receiver = Receiver()
app.delegate = receiver
DispatchQueue.main.asyncAfter(deadline:.now()+15) { exit(1) }
app.run()
}
SWIFT
swiftc Sources/{PreferenceSync,PhoneInbox,History,HistoryCipher,Queue,MediaInspector,Social}.swift "$folder/main.swift" -o "$app/MacOS/OfferTest"
codesign --force --sign - "$folder/OfferTest.app"
if [[ "${LIVE_CHROME:-}" == 1 ]]; then node Tests/chrome-live.cjs "$app/MacOS/CurrentBrowser"; exit; fi
python3 - "$app/MacOS/CurrentBrowser" <<'PY'
import json,subprocess,sys,struct
from pathlib import Path
host = Path(sys.argv[1])
def send(url):
    data=json.dumps(dict(type="offer",url=url,name="fixture.zip")).encode()
    msg=subprocess.check_output([host],input=struct.pack("<I",len(data))+data,timeout=12)
    assert struct.unpack("<I",msg[:4])[0]==len(msg)-4
    return json.loads(msg[4:])["ok"]
assert not send("file:///etc/hosts")
assert not send("https://user:pass@example.org/")
url="https://example.org/test.zip?sig=a%2Bb&v=1"
assert send(url), "No acknowledgement"
assert (host.parents[3]/"receipt").read_text()==url
print("Native host → macOS open event → isolated Current queue → acknowledgment passed")
PY
