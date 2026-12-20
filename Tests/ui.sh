#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed 's/@main struct CurrentApp/struct CurrentApp/' Sources/App.swift > "$tmp/App.swift"
swiftc -parse-as-library "$tmp/App.swift" $(find Sources -name '*.swift' ! -name App.swift) Tests/UI.swift -o "$tmp/CurrentUITest"
"$tmp/CurrentUITest"
