#!/bin/bash
# Explicit distribution path. No submissions unless --submit is supplied.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:---check}" in
  --check|--sign|--submit) ;;
  *) echo "Expected --check, --sign or --submit" >&2; exit 2;;
esac
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
test "$version" = "$(plutil -extract CFBundleShortVersionString raw Safari/Info.plist)"
xcrun --find notarytool >/dev/null
xcrun --find stapler >/dev/null
identity=${CURRENT_IDENTITY:-}
if [[ "$identity" != "Developer ID Application: "* ]] || ! security find-identity -v -p codesigning | grep -Fq "\"$identity\""; then
  echo "A valid Developer ID Application identity in CURRENT_IDENTITY is required." >&2
  exit 3
fi
if [[ "${1:---check}" == --check ]]; then echo "Signing tools and identity available"; exit 0; fi
if [[ "${1:-}" == --submit ]]; then
  : "${CURRENT_NOTARY_PROFILE:?Set an existing notarytool keychain profile}"
fi
export CURRENT_IDENTITY="$identity"
./build.sh
codesign --verify --deep --strict Current.app
inventory=Current.app/Contents/Resources/ThirdParty/Inventory.json
.venv/bin/python - "$inventory" <<'PY'
import json,sys
data=json.load(open(sys.argv[1]))
if data['unresolved'] or any(not row['notices'] for row in data['python']+data['native']):
    raise SystemExit('Review unresolved dependency notices before distribution')
PY
Tests/run.sh
Tools/dmg.sh
image="Current-$version-arm64.dmg"
codesign --force --timestamp --sign "$identity" "$image"
if [[ "${1:-}" == --submit ]]; then
  xcrun notarytool submit "$image" --keychain-profile "$CURRENT_NOTARY_PROFILE" --wait
  xcrun stapler staple "$image"
  xcrun stapler validate "$image"
  spctl --assess --type open --context context:primary-signature -v "$image"
fi
