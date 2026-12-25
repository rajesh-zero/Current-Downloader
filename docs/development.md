# Developing Current

Start with the [build instructions](../README.md). Run commands from the repository root.

## Where to make changes

| Path | Responsibility |
| --- | --- |
| `Sources/App.swift` and `Sources/Controls.swift` | Windows, menu bar, download forms and preferences |
| `Sources/Queue.swift` | Job state, scheduling and worker messages |
| `Sources/DownloadInspector.swift` | Selected transfer, HTTP ranges and torrent views |
| `Sources/History*.swift` | Queue persistence, encryption and helper communication |
| [`media-rules.json`](../media-rules.json) | Watch pages and direct file preferences shared by the browser extensions and media engine |
| `worker.py` | Direct transfers, media extraction, conversion and BitTorrent |
| `Browser/Extension/` | Shared extension source. The build generates Firefox and Safari copies. |
| `Safari/` | Native Safari extension and entitlements |
| `Tools/` | Runtime assembly, icons, dependency notices, signing and packaging |
| `Tests/` | Swift, Python, shell and JavaScript checks |

## Add a media site

Edit [`media-rules.json`](../media-rules.json) and add an object to the array. For example, to send a site's watch page to Current and prefer a direct file at the selected resolution, use this rule.

```json
{
  "host": "video.example.org",
  "path": "/watch",
  "query": "id",
  "preferDirect": true
}
```

- The floating button sends the page URL for a match. Current resolves it again when starting or retrying a download. The page must already be supported by the extractor.
- Each rule needs a host or a path. All supplied conditions must match. Put specific rules first, since the first match sets the download preference.
- `host` matches the lowercase domain and its subdomains. `path` matches the exact URL path. `query` names a required parameter whose first value must be nonempty. Omit the path and query to cover a whole domain.
- `preferDirect` defaults to false. Enabling it favors direct HTTP files over streaming playlists of equal resolution. Explicit stream choices still apply.

Keep private URLs, tokens and cookies out of the file. Login handling and permission checks stay in the site integrations.

Run `./build.sh` and reload the extension and page. For extension-only testing, run `python3 Browser/package.py` before loading the unpacked extension or running `node Tests/extension.js`. Packaging validates the rules and generates `media-rules.js` for Chromium, Firefox and Safari. The worker reads the same JSON from its resources.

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

## Automated releases

GitHub Actions builds an Apple Silicon DMG and a matching dependency sources ZIP for stable version tags. No personal GitHub token, Apple account or local signing key is required. The app is ad hoc signed and unnotarized.

Start from an up-to-date main branch with your changes committed. Replace 0.9.24 below with the next version.

```sh
python3 Tools/version.py bump 0.9.24
git diff
git add Info.plist Safari/Info.plist Browser/Extension/manifest.json README.md docs/install.md
git commit -m "Prepare Current 0.9.24"
git tag v0.9.24
git push --atomic origin main v0.9.24
```

If main requires review, merge the version changes first. Tag the merged commit on main and push the tag. Only a pushed tag like `v0.9.24` publishes. A manual **Actions → Release Current → Run workflow** or a packaging change on main runs a test build only. Download its artifact from the run summary within seven days.

The workflow checks versions, runs the test suite, checks the app signature and dependency notices, and verifies the disk image. It uploads both files to a draft and checks GitHub’s SHA-256 digests before publishing as Latest. GitHub generates the change list from merged pull requests. The publish job alone has write access to releases.

If a build or upload fails, open the failed run in Actions, inspect the log and rerun failed jobs for transient errors. A retry replaces matching files in an existing draft for that tag. Published releases are never overwritten. For a source fix, commit the change and use a new version. Avoid pushing old version tags since each successful publication becomes Latest.

### Measuring worker performance

Run `.venv/bin/python Tests/performance.py` for development or
`Current.app/Contents/Resources/runtime/bin/python -IB Tests/performance.py`
for the bundled interpreter. Run from the checkout matching the build.
Each sample starts a new worker and downloads from a loopback server.
The reported median includes process startup, transfer and exit. The test
checks every saved file outside the timed interval. Compare the same runtime,
hardware and power mode. This test does not measure public network speed.
