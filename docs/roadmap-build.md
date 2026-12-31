# Current 0.9.30 local build

The public installer link in the README still targets 0.9.24. To try the changes locally, follow the build instructions and see [Chrome setup](chrome.md).

- Settings includes transfer statistics, startup at login, optional Spotlight indexing and separate app and media engine update controls. Spotlight receives completed names and queue IDs. Disable it before uninstalling to request removal. Statistics reflect the retained queue.
- For paused torrents use Details → Trackers and storage. Moving partial data requires a folder on the same drive. Resuming starts a fresh torrent session which checks existing data. Leave extra trackers blank for private torrents.
- In Finder select a torrent file and use Services → Send to Current. Enable the service in Keyboard Shortcuts if necessary. Selected URL text also works. In Raycast add a script directory containing a copy of [send-to-current.swift](../Tools/send-to-current.swift). The script needs Swift.
- In Shortcuts take a URL as input, URL encode it, append it to `currentdl://add?url=` and use Open URLs. Review the result in Current.
- The one-shot shutdown option requests the system confirmation dialog. It never forces shutdown.

## Signing updates

The opt-in updater checks on launch and daily while running. It downloads a newer verified disk image, then lets you open the installer in Settings. Quit before replacing the app. This signature is independent of Apple signing and notarization.

Keep the private key in the maintainer account under `~/Library/Application Support/Current Release Signing/update.key` and securely back it up outside the repository. Running `swift Tools/sign-update.swift` creates a key if missing and prints the public key. A fork must replace the public key in Sources/SignedUpdates.swift before building.

After CI publishes a release, verify the exact published Apple Silicon DMG and place it at the repository root. Run `swift Tools/sign-update.swift 0.9.30` with the matching version. Run `swiftc -parse-as-library Sources/SignedUpdates.swift Tests/Updates.swift -o .build/verify-release && .build/verify-release`. Attach Current-update.json to that same GitHub release. Never repackage the DMG after signing. The release workflow cannot access the private key. Without the manifest the updater leaves the app untouched.
