#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Tools/signing.sh
[[ "$current_sign_mode" == local ]] || { echo 'Requires a configured local signing identity.' >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
id="local.current.test.$(uuidgen)"
cat > "$work/Config.swift" <<SWIFT
let localSigningID = "$current_local_id"
let historyHelperID = "$id.helper"
let historyParentID = "$id"
extension HistoryCipher { static let historyService = "$id" }
SWIFT
cat > "$work/Test.swift" <<'SWIFT'
import Foundation
@main struct Test {
    static func main() throws {
        let file = URL(filePath:CommandLine.arguments[1])
        let sample = Data(repeating:42,count:256000)
        #if FIRST
        let session = try HistorySession(create:true)
        try session.transform(sample,position:5,seal:true).write(to:file)
        #else
        let session = try HistorySession(create:false)
        let record = try Data(contentsOf:file)
        let opened = try session.transform(record,position:5,seal:false)
        precondition(opened == sample)
        precondition((try? session.transform(record,position:4,seal:false)) == nil)
        print("Changed build reopened the test history with Keychain prompts disabled")
        #endif
    }
}
SWIFT
sources=(-parse-as-library -D CURRENT_LOCAL -D SIGNING_TEST Sources/HistoryCipher.swift Sources/HistorySession.swift "$work/Config.swift")
swiftc "${sources[@]}" -D HISTORY_HELPER Tools/CurrentHistory.swift -o "$work/CurrentHistory"
sign_current --identifier "$id.helper" "$work/CurrentHistory"
if "$work/CurrentHistory" initialize; then echo "Unexpected caller accepted"; exit 1; fi
for build in FIRST SECOND; do
  swiftc "${sources[@]}" -D "$build" "$work/Test.swift" -o "$work/$build"
  sign_current --identifier "$id" "$work/$build"
  codesign --verify --strict "$work/$build"
  codesign -d -r- "$work/$build" 2>&1 | grep '^designated =>' > "$work/$build.req"
  "$work/$build" "$work/record"
done
cmp "$work/FIRST.req" "$work/SECOND.req"
security delete-generic-password -s "$id" -a queue-v1 >/dev/null 2>&1
