# Current

A native macOS download manager for direct files, web media and BitTorrent. Start a transfer with **⌘N**, then close the window and follow its progress from the menu bar.

**[Download Current 0.9.23 for Apple Silicon](https://github.com/rajesh-zero/Current-Downloader/releases/download/v0.9.23/Current-0.9.23-arm64.dmg)** · [Installation and first launch](docs/install.md)

Resize, hide and sort columns, click **#** to order downloads by date added, and right-click a transfer to copy its original link.

Requires macOS 27.3 or later. This DMG is ad hoc signed and unnotarized. Check the [release checksum](https://github.com/rajesh-zero/Current-Downloader/releases/tag/v0.9.23) before opening. If macOS cannot verify the developer, follow the per-app approval steps in the installation guide.

![Current showing a paused download](docs/images/current-app.png)

**[User guide](docs/guide.md)** · **[Development and testing](docs/development.md)** · **[iPhone handoff](Browser/iPhone/Setup.md)** · **[Contributing](CONTRIBUTING.md)**

## Download history

New installations now ask whether to encrypt download history. You can skip Keychain access and save history in plain text, or enable encryption with Mac authentication. Existing encrypted histories stay protected. Change the setting anytime under **Settings → Download history**.

## What you can do

- **Files** — Resume supported downloads, inspect parallel requests, add mirrors and verify SHA-256 checksums.
- **Media** — Choose quality, save as MP4 or MKV, extract audio and import playlists with yt-dlp and FFmpeg.
- **Torrents** — Open magnets or torrent files, prioritize individual files and inspect pieces, live peers and transfer rates.
- **Queue** — Schedule transfers, limit bandwidth, organize destinations and preview completed downloads.
- **Browsers** — Send links and videos from Safari, Chromium or Firefox. Browser integration is optional and requires separate setup.

## Build and install

Maintainers can [publish a new release](docs/development.md#automated-releases) by pushing a version tag.

To build Current yourself, use an Apple Silicon Mac. Tested on macOS 27.3 with Swift 6.4.4. Earlier systems and Intel Macs are unverified. You can build locally without a paid Apple developer account.

1. Install Apple Command Line Tools with `xcode-select --install` if needed. Wait for installation to finish. Install [Homebrew](https://brew.sh/) if you don't have it.
2. In Terminal, run the following commands. The first build needs internet access. It creates a managed Python 3.12 environment and installs the packages pinned in [requirements.txt](requirements.txt).

   ```sh
   brew install uv ffmpeg node
   git clone https://github.com/rajesh-zero/Current-Downloader.git
   cd Current-Downloader
   ./build.sh
   codesign --verify --strict Current.app
   ```

3. Open the project folder with `open .` and drag **Current.app** into **Applications**. Launch it from there. To try it in place first, run `open ./Current.app`. Keep one installed copy to avoid duplicate browser link handlers.

The full app includes the transfer runtime. Run `Tests/run.sh` in the checkout to check your build. For a local installer, run `Tools/dmg.sh` after a full build.

## First download

Press **⌘N**, paste a direct file URL and choose a folder. Click **Download**, then select the row to inspect progress. Double-click a completed item to reveal it in Finder. **Clear All** removes completed entries and keeps the files.

For browser capture, open **Settings → Browser Setup**. Local Safari builds may require temporary extension approval. See the [guide](docs/guide.md) for setup, media sign-in and limitations. Use content you have permission to download. DRM-protected media is unsupported.

## Updates and privacy

Quit Current from the menu bar, run `git pull --ff-only` and `./build.sh`, then replace the installed app. Keep the Current Keychain entry if your history is encrypted. macOS may request approval after a rebuild.

Current includes **Settings → Download history → Encrypt download history**. First launch offers optional encryption. Skipping it saves history, including private links, in plain text. Existing encrypted queues stay encrypted. See the [history and privacy guide](docs/guide.md#download-history).

Automatic link inspection can contact the source before you click Download. You can disable it in Settings. Torrent peers can see your network address. Review [data storage and limits](docs/guide.md#data-and-limits) before sharing logs or exporting your queue.

## License

Current's original code is available under the [MIT License](LICENSE). Third-party components retain their own licenses. Review the [packaging notes](docs/development.md#signing-and-packaging) before distributing a bundled app.
