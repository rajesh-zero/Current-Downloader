# Developing Current

Start with the [build instructions](../README.md). Run commands from the repository root.

## Where to make changes

| Path | Responsibility |
| --- | --- |
| `Sources/App.swift` and `Sources/Controls.swift` | Windows, menu bar, download forms and preferences |
| `Sources/Queue.swift` | Job state, scheduling and worker messages |
| `Sources/DownloadInspector.swift` | Selected transfer, HTTP ranges and torrent views |
| `Sources/History*.swift` | Queue persistence, encryption and helper communication |
| `worker.py` | Direct transfers, media extraction, conversion and BitTorrent |
| `Browser/Extension/` | Shared extension source. The build generates Firefox and Safari copies. |
| `Safari/` | Native Safari extension and entitlements |
| `Tools/` | Runtime assembly, icons, dependency notices, signing and packaging |
| `Tests/` | Swift, Python, shell and JavaScript checks |

## Development loop

Run `./build.sh --quick` for UI work. It replaces the local bundle with one that uses the adjacent `.venv`. Keep it in the checkout. Run `./build.sh` again before installing, testing the bundled runtime or making a disk image. Quit Current from the menu bar before switching builds. Local builds share the same app identifier and queue.

After changing Homebrew dependencies, remove the cache marker with `rm -f .build/pack/ready` and rebuild. If Python cannot find its standard library, move your existing `.venv` aside and rerun the build to create a managed Python 3.12 environment.

## Checks

Use a logged-in macOS desktop session. `Tests/run.sh` verifies the app signature and exercises the UI, menu lifetime, browser event simulation, queue, generated media, local HTTP servers and loopback torrent peers. Test windows may briefly appear. Run focused checks while iterating.

```sh
node Tests/extension.js
bash Tests/ui.sh
.venv/bin/python Tests/selection.py
```


Optional live checks from the repository root after a full build use public websites and temporary storage.

- `swift Tests/LiveOverlay.swift` checks button placement and clicks on YouTube, W3Schools and W3C in WebKit with simulated extension storage. Safari permissions and extension activation require separate testing.
- `.venv/bin/python Tests/live-media.py` downloads two sample videos and inspects the MP4 outputs.
- `.venv/bin/python Tests/live-ubuntu.py` disables peer discovery and checks automatic recovery using the official Ubuntu 26.04.1 mirror. It stops after a verified piece. The release must still be available.

- `.venv/bin/python Tests/live-social.py` checks audio tracks in public Facebook and Instagram samples. Set `CURRENT_FACEBOOK_URL` and `CURRENT_INSTAGRAM_URL` to public sample video links first.
- `swiftc -parse-as-library Sources/Social.swift Tests/LiveSocialWindow.swift -o .build/LiveSocialWindow && .build/LiveSocialWindow` checks signed-out site loading in temporary WebKit views.

Run Tests/run.sh after building. Optional Tests/large.py accepts 1, 10 and 50 as sizes in GiB. It writes a temporary file for each size, compares every byte and then removes it. Keep at least 32 GiB free beyond the selected size. Tests/live-native.py, Tests/live-media.py, Tests/live-social.py, Tests/live-ubuntu.py and Tests/LiveOverlay.swift contact public sites.

## Signing and packaging

The default build on a fresh Mac is ad hoc. Set `CURRENT_IDENTITY=-` to explicitly choose that mode. macOS may ask for Keychain approval again when the app changes. Only encrypted queues depend on the existing key. SQLite user_version 1 marks encrypted history and 2 marks plain text. Changes rewrite every row and the version in one transaction.

For a Mac already configured with a local signing identity, the file `~/Library/Application Support/Current/local-signing.sha1` selects its uppercase certificate fingerprint. A missing or invalid pinned identity stops the build. Keep all signing material outside the checkout.

With encryption enabled, the locally signed app uses **CurrentHistory** to encrypt and decrypt history records over private pipes. It checks the parent app's signature before requesting its single Keychain item. The app checks the helper signature, and the helper keeps the key inside its own process. An unchanged signed helper is reused from the Signing folder alongside the pin. Changing its source or certificate, losing the cached executable, or resetting Keychain access may require approval again. If prompted for the first time, check that CurrentHistory is requesting access to the Current history item. Always Allow saves approval for that helper. Do not delete the history key.

Run `bash Tests/local-signing.sh` to check two different local builds against a disposable Keychain item. This test never opens the real download database.

Run `Tools/dmg.sh` after a full build to package a local disk image. The version comes from the built app. When updating versions, keep the app and Safari plists in sync.

Tools/release.sh --check evaluates the signing preflight for a future distribution build. Signing requires an installed Developer ID Application identity. The signed distribution path and notarization have not been exercised. ThirdParty/Inventory.json inside the bundle indexes staged library notices. Redistribution review is still required before public release.
