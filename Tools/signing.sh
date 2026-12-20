# Sourced by build.sh and Safari/build.sh. Explicit distribution settings win.
current_local_pin="$HOME/Library/Application Support/Current/local-signing.sha1"
current_sign_mode=adhoc
if [[ -n "${CURRENT_IDENTITY:-}" ]]; then
  if [[ "$CURRENT_IDENTITY" != "-" ]]; then current_sign_mode=distribution; fi
elif [[ -f "$current_local_pin" ]]; then
  current_local_id=$(cat "$current_local_pin")
  if ! [[ $current_local_id =~ ^[0-9A-F]{40}$ ]] ||
     ! /usr/bin/security find-identity -v -p codesigning | grep -F " $current_local_id " >/dev/null; then
    echo "Current's pinned local signing identity is unavailable. Restore it in Keychain before rebuilding." >&2
    exit 1
  fi
  current_sign_mode=local
fi

sign_current() {
  case "$current_sign_mode" in
    local) /usr/bin/codesign --force --sign "$current_local_id" --options runtime --timestamp=none "$@" ;;
    distribution) /usr/bin/codesign --force --sign "$CURRENT_IDENTITY" --timestamp --options runtime "$@" ;;
    adhoc) /usr/bin/codesign --force --sign - "$@" ;;
  esac
}
