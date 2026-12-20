# Install Current on macOS

The [0.9.20 disk image](https://github.com/rajesh-zero/Current-Downloader/releases/tag/v0.9.20) is for **Apple Silicon (M-series), macOS 27.3 or later**. Check About This Mac before downloading. The app includes its own runtime. You do not need Homebrew, Python or a developer account.

1. Download **Current-0.9.20-arm64.dmg** from the release assets. To verify the file, run `shasum -a 256 ~/Downloads/Current-0.9.20-arm64.dmg` in Terminal. Compare the entire result before the filename with the SHA-256 in the release notes.
2. Double-click the DMG. Drag **Current** to **Applications**, then eject the disk image. If upgrading, quit the running copy from the menu bar first.
3. Open **Current** from Applications. This community build uses an ad hoc signature and has no Apple Developer ID or notarization.
4. If macOS says it cannot verify the developer or check the app for malicious software, dismiss the message. If you trust this release and verified the file, open **System Settings → Privacy & Security**, scroll to **Security**, click **Open Anyway** for Current, authenticate and confirm **Open**. Try launching the app again if the button has expired.
5. Press **⌘N** to add a download. Closing the window leaves Current in the menu bar. Use **Quit** there to exit.

If the checksum differs, macOS reports malware or damage, or your organization blocks installation, stop. Do not disable Gatekeeper. See [Apple’s macOS app safety guide](https://support.apple.com/en-us/102445).

Browser extensions are optional. Safari may restrict unsigned extensions separately. The optional iPhone Shortcut is available as [source and setup instructions](../Browser/iPhone/Setup.md). Keep the Current Keychain entry when upgrading to retain encrypted queue access.
