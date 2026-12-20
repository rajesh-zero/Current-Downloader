# Preserve the exact signed helper across app versions and clean builds.
# The login Keychain may require a new approval if this executable changes.
helper_sources=(Sources/HistoryCipher.swift Sources/HistorySession.swift Tools/CurrentHistory.swift)
cat > "$stage/SigningConfig.swift" <<SWIFT
let localSigningID = "$current_local_id"
let historyHelperID = "local.current.transfers.history-helper"
let historyParentID = "local.current.transfers"
SWIFT
cache="$(dirname "$current_local_pin")/Signing"
mkdir -p -m 700 "$cache"
digest=$(cat "${helper_sources[@]}" "$stage/SigningConfig.swift" | shasum -a 256 | awk '{print $1}')
helper="$cache/CurrentHistory-$digest"
if [[ ! -e "$helper" ]]; then
  swiftc -parse-as-library -D CURRENT_LOCAL -D HISTORY_HELPER "${helper_sources[@]}" "$stage/SigningConfig.swift" -o "$stage/CurrentHistory"
  sign_current --identifier local.current.transfers.history-helper "$stage/CurrentHistory"
  cp -n "$stage/CurrentHistory" "$helper"
fi
cp "$helper" "$app/MacOS/CurrentHistory"
codesign --verify --strict -R="identifier \"local.current.transfers.history-helper\" and certificate leaf = H\"$current_local_id\"" "$app/MacOS/CurrentHistory"
