#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
codesign --verify --strict Current.app
test -x Current.app/Contents/Resources/runtime/bin/python || {
  echo "Build with ./build.sh before packaging a standalone app." >&2
  exit 1
}
version=$(plutil -extract CFBundleShortVersionString raw Current.app/Contents/Info.plist)
work=$(mktemp -d .build/disk.XXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/contents"
cp -cR Current.app "$work/contents/"
ln -s /Applications "$work/contents/Applications"
cp -R Current.app/Contents/Resources/Browser "$work/contents/Browser"
cp -R README.md CONTRIBUTING.md requirements.txt docs "$work/contents/"
if [[ -f LICENSE ]]; then cp LICENSE "$work/contents/"; fi
hdiutil create -quiet -volname 'Current' -srcfolder "$work/contents" -fs HFS+ -format UDZO "$work/Current.dmg"
hdiutil verify "$work/Current.dmg"
mv "$work/Current.dmg" "Current-$version-arm64.dmg"
