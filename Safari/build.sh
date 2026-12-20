#!/bin/bash
set -euo pipefail
source Tools/signing.sh
ext="$1/PlugIns/CurrentSafari.appex/Contents"
mkdir -p "$ext/MacOS" "$ext/Resources"
cp Safari/Info.plist "$ext/"
cp -R Browser/Safari/. "$ext/Resources/"
swiftc -swift-version 5 -module-name CurrentSafari -application-extension -parse-as-library -emit-executable \
  -Xlinker -e -Xlinker _NSExtensionMain -framework SafariServices Safari/RequestHandler.swift -o "$ext/MacOS/CurrentSafari"
sign_current --entitlements Safari/Extension.entitlements "$ext/.."
