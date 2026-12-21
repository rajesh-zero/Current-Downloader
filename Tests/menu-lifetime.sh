#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'if [ -n "${server:-}" ]; then kill "$server" 2>/dev/null || true; fi; rm -rf "$tmp"' EXIT
app="$tmp/TrayCheck.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" "$tmp/web"
ln -s "$PWD/.venv" "$tmp/.venv"
cp worker.py media-rules.json "$app/Resources/"
dd if=/dev/urandom of="$tmp/web/check.bin" bs=1024 count=512 2>/dev/null
.venv/bin/python -u -m http.server 0 --bind 127.0.0.1 --directory "$tmp/web" > "$tmp/server" 2>&1 &
server=$!
cat > "$app/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.current.tests.tray</string>
<key>CFBundleExecutable</key><string>TrayCheck</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
# Exercise the actual window and MenuBarExtra scenes with a disposable queue.
sed -e 's/private var store = QueueStore()/private var store = QueueStore(history:URL(filePath:ProcessInfo.processInfo.environment["TEST_HISTORY"]!),monitor:false)/' \
    -e '/@main struct CurrentApp: App {/a\
    @Environment(\\.openWindow) private var openWindow
' \
    -e 's/notifications.install(store)/LifetimeCheck.start(store,openWindow)/' Sources/App.swift > "$tmp/App.swift"
grep -q TEST_HISTORY "$tmp/App.swift"
cat > "$tmp/Check.swift" <<'SWIFT'
import SwiftUI

@MainActor enum LifetimeCheck {
    static var started = false
    static func start(_ store:QueueStore,_ openWindow:OpenWindowAction) {
        guard !started else { return }
        started = true
        Task {
            try? await Task.sleep(for:.seconds(1))
            @MainActor func mainWindow() -> NSWindow? {
                NSApp.windows.first { $0.identifier?.rawValue == "main" && $0.isVisible }
            }
            guard let main = mainWindow() else { exit(3) }
            guard NSApp.activationPolicy() == .regular else { exit(10) }
            guard store.offerHistoryEncryption, let sheet = main.attachedSheet else { print("No first launch sheet"); exit(15) }
            sheet.cancelOperation(nil)
            try? await Task.sleep(for:.milliseconds(500))
            guard !store.offerHistoryEncryption, store.historyEncrypted == false, main.attachedSheet == nil else { print("Could not dismiss prompt"); exit(16) }
            print("First launch prompt and skipping history encryption passed")
            main.miniaturize(nil)
            try? await Task.sleep(for:.milliseconds(600))
            guard main.isMiniaturized, NSApp.activationPolicy() == .regular else { exit(11) }
            main.deminiaturize(nil)
            try? await Task.sleep(for:.milliseconds(600))
            let env = ProcessInfo.processInfo.environment
            let folder = URL(filePath:env["TEST_HISTORY"]!).deletingLastPathComponent()
            store.addBatch([Job(url:env["TEST_URL"]!,kind:"File",quality:"",folder:folder.path,name:"check.bin",limitKiB:192)])
            guard store.activeCount == 1 else { exit(4) }
            main.performClose(nil)
            for _ in 0..<100 {
                try? await Task.sleep(for:.milliseconds(100))
                if store.jobs.first?.state == "Completed" { break }
            }
            guard mainWindow() == nil, store.jobs.first?.state == "Completed" else { exit(5) }
            guard NSApp.activationPolicy() == .accessory else { exit(12) }
            print("Download completed with main window closed and Dock icon hidden")
            guard NSApp.windows.contains(where: { $0.level == .statusBar && $0.isVisible && !$0.title.isEmpty }) else { exit(6) }
            openWindow(id:"main")
            NSApp.activate(ignoringOtherApps:true)
            try? await Task.sleep(for:.milliseconds(600))
            guard let reopened = mainWindow(), NSApp.activationPolicy() == .regular else { exit(8) }
            reopened.performClose(nil)
            try? await Task.sleep(for:.milliseconds(500))
            guard NSApp.activationPolicy() == .accessory else { exit(13) }
            print("Tray survived close")
            NSApp.terminate(nil)
            try? await Task.sleep(for:.seconds(2))
            exit(9)
        }
    }
}
SWIFT
swiftc -parse-as-library "$tmp/App.swift" "$tmp/Check.swift" $(find Sources -name '*.swift' ! -name App.swift) -o "$app/MacOS/TrayCheck"
port=$(awk '/Serving HTTP/{print $6}' "$tmp/server")
TEST_URL="http://127.0.0.1:$port/check.bin" TEST_HISTORY="$tmp/queue.json" "$app/MacOS/TrayCheck" -showTray YES -trayOnly NO | tee "$tmp/log"
cmp "$tmp/web/check.bin" "$tmp/check.bin"
grep -q 'Tray survived close' "$tmp/log"
