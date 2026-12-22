# Current user guide

## Using Current

With **Show Current in the menu bar** enabled (the default), closing the main window with the red button or ⌘W hides Current from the Dock and keeps downloads running. Minimizing keeps the Dock icon. Click Current in the menu bar and choose **Open Current** to bring back the window and Dock icon. The optional **Hide Dock icon even when the main window is open** setting keeps it hidden throughout. Choose **Quit** or press ⌘Q to exit completely.

Click a download in any list layout to open its bottom panel. **General** shows the destination, transfer totals and rates. Click the folder to open it or copy the path beside it. **Details** includes transfer settings. **Progress** charts the last minute of download speed during a transfer. For torrents with up to 1,000 pieces, each square represents one piece in file order. Larger torrents use 1,000 squares with proportional color fills and exact piece counts. Green means verified locally, yellow indicates a piece with a pending download request, blue means available from peers and gray means unavailable. A thin yellow mark keeps requests visible in large groups. Hover over a square for its piece range, size, verified percentage and counts. Move away to restore the totals. Scroll or enlarge the panel to see more rows. The piece count covers the whole torrent, even when only some files are selected. **Connections** shows a file map with numbered HTTP requests or connected torrent peers with IP address, port, completion and speeds. Use the eye button to hide addresses or right-click a visible address to copy it. Peer addresses are excluded from saved queue records. Match each color and number to a row for its source host, byte span, progress and speed. Green ranges are complete. Hover a row for exact byte offsets. The numbers follow download workers as they take on new ranges. Requests can reuse a network connection. Individual speeds are sampled over shorter intervals than the overall rate. Media jobs report aggregate speed. Upload statistics cover the current torrent session. Older entries without an added date show a dash. Drag the top edge to resize the panel. Current remembers the height. Double-click the handle to reset it. Click the selected row again, click empty list space or use × to close. Select several rows for bulk actions. Completed files show a Quick Look thumbnail when available, otherwise their file icon. Click the thumbnail for a larger preview. Folders and incomplete transfers show a folder icon. Double-click a completed download to reveal it in Finder.

- Press **⌘N** and paste an HTTP(S) URL, a magnet link or a local torrent path. You can also drop links and torrent files on the main window. Pasting a direct file link such as MKV or MP4 in File mode skips media inspection and preserves the source bytes. Select Media explicitly to convert a direct video. For a previously failed media job with a direct URL, right-click and choose **Retry as File…** to create a new transfer. Replace expired links before starting.
- The floating video button fills **Name** with the tab title. Edit it or open the menu beside it to choose **Use Original Name**. For regular browser links choose **Use Tab Title** from the same menu. A pasted URL has no tab title, so you can type your own. Current adds the final file extension and numbers duplicate names. Reload previously open pages after updating the extension.
- For media, choose the quality and output container. MP4 is the starting preference. Current remembers the last video format. Original keeps the output from yt-dlp. Conversion first attempts a stream copy. MP4 may need re-encoding, which takes extra time and disk space. Codec compatibility varies by player. Choose a subtitle track when one is available for MP4 or MKV. Use Quality for audio extraction or choose a specific video stream by resolution, frame rate, codec and bitrate when available. Select an audio track for separate streams. MP3 export remembers your target bitrate. Higher bitrates cannot restore lost detail.
- Press **⇧⌘B** to paste multiple links or import a playlist. Review the list before adding. Import reads up to the first 200 entries, skips unavailable entries and removes duplicate links. Some providers return temporary URLs. Select the media checkbox for a list of video pages.
- For torrents, browse to a local .torrent file or paste a magnet. Choose Files on a magnet contacts peers for metadata. An uninspected magnet downloads all files. Peers see your IP address and the client uploads while downloading. The initial upload limit is 1 MiB/s per torrent. Seeding stops at completion by default. Optional timed seeding uses a queue slot and delays moving the payload into its final location. Keep the source .torrent available for resuming.
- Expand **Transfer options** for scheduling, per-job bandwidth limits, optional SHA-256 verification of a direct file, or torrent controls. The speed cap is approximate, especially for fragmented media. Scheduled jobs need the app running and the Mac awake. Overdue scheduled jobs start when Current runs again. Interrupted active and queued jobs reopen paused unless recovery is enabled.
- Right-click a row for priority, folder and source controls. Double-click a completed download to reveal the saved file or folder in Finder. Double-click other transfers for details. **Clear All** appears when there are completed downloads. It removes every completed record across all filters and keeps the files on disk. For paused or failed direct downloads you can refresh an expired query string for the same host and path. Resuming requires matching strong ETag, size and valid byte ranges. Other servers restart from the beginning.
- Pause an active transfer first. If you already deleted the file in Finder, × removes its entry immediately. Click **×** or right-click the row. **Remove from List** keeps the file or partial folder on disk and drops the queue record. A removed partial download can no longer be resumed from the queue. **Move to Trash** asks you to confirm the path, then trashes the completed item or entire partial folder and removes the record.
- The menu bar shows transfer progress, size, speed, estimated time remaining when available and torrent status. Pause and resume individual downloads there.
- After 12 seconds without progress on a public Ubuntu desktop or live-server ISO, Current checks the corresponding torrent on releases.ubuntu.com. If the torrent hash and size match, Current adds the official HTTPS download as a web seed. Stalled transfers request fresh peers after a minute.
- Use **⌘,** for settings. Defaults include three concurrent transfers, up to four connections per direct file, optional folder sorting for new individual transfers, a menu-bar panel and opt-in notifications. Batch downloads use the folder shown in the batch dialog.
- Open **Browser Setup** from the toolbar menu or Settings. The included Chromium and Firefox extensions support a video button, context menu, link finder and per-site capture. Firefox captures file links by default. Open the extension popup to change capture across sites, choose categories or exempt a site. Shift-click bypasses capture. Capture applies to regular link clicks. Script-generated downloads and blob URLs may stay in the browser. The app includes the Send to Current Safari extension. Open Safari Extensions from Current Settings to enable it and grant access on desired sites. Reload the page, hover over a video and click the blue download icon. Option-click sends the page link. Safari may require developer approval for local builds. See Browser/Setup.html for temporary extension and bookmarklet instructions. No browser extension is installed automatically. Website permissions are required for the overlay. Current automatically inspects regular HTTPS media links from the browser. Local addresses, plain HTTP and unrecognized Facebook or Instagram routes can still require Check Link. Choose Download to save the file. The floating video button requests media options, including when the player provides a direct file. On YouTube and watch pages using `view_video.php?viewkey=…`, it sends the page URL so Current can request fresh stream links at download time. Cookies and signed-in browser sessions are not imported.

## Facebook and Instagram

Paste an individual post, video, Reel or Story link in New Download. For public posts, start with **Best available** and **MP4**. The browser button prefers a post link when possible, since the player stream alone may be missing audio. Open the post in its own tab if the feed sends the wrong link.

For a link that needs a login, choose **Open Facebook / Sign In** or **Open Instagram / Sign In**. Sign in directly on the site. Current reuses that site’s session for supported links across restarts until you clear it or the site expires it. The first launch after upgrading requires a fresh sign-in.

- Story links are checked automatically. When the floating button can identify a direct clip, it sends that clip link along with the Story URL. Otherwise Current loads the Story in its own WebKit session. Loading the Story can mark it as viewed. The signed-in browser’s cookies stay in that browser.
- Choose **Download** once the video is ready. **Manage Session**, **Use Page** and **Use Playing Video** remain available if automatic detection fails. Expired Stories, photos, protected streams and some browser-only players do not expose a usable video. Instagram can also use page-based extraction when there is no direct clip.
- Turn off **Automatically inspect pasted and browser media links** in Settings for manual inspection.
- Current checks for a video and audio track before publishing a social video. If the site supplies no audio, choose **Allow video without an audio track** to keep it anyway. A track may itself contain silence. Right-click a failed job and choose **Open in Media** to try again with different settings.
- Sign-in is optional and separate from Safari. Current uses a separate WebKit profile per service. Turn off **Remember sign-ins on this Mac** in Settings for temporary sessions. Changing this option clears existing profiles. For page requests, the selected site's session cookies go to the local downloader in memory. For a direct Story clip, only the clip link is needed. The queue saves the page URL and an opaque session reference. Use **Clear Session** in the site window or Settings to forget sign-in. Already running workers retain their session until they stop. Queued authenticated jobs can need a fresh sign-in after relaunch. Only use content you have permission to download.

## Data and limits

Pasting a URL may contact the provider after a short delay to identify the content, before you choose Download. Disable automatic checks in Settings if desired.

### Download history

In Current, **Settings → Download history → Encrypt download history** controls how Current saves the queue in `~/Library/Application Support/Current/queue.sqlite3`. On first launch, choose **Encrypt History** to authenticate or **Continue Without Encryption** to skip Keychain access and save plain text. Anyone who can read that database may see file paths and private download links. Current now retains the original download link with completed items until you remove them from history. Older entries that already discarded the link cannot recover it. Select an item and click **Download link** in General or Details to reveal the full URL. Right-click a row and choose **Copy Download Link** to copy it, including any temporary access tokens. Treat signed links as private.

Changing the switch asks for Mac authentication. Enabling it encrypts existing and future records using a key in your login Keychain. Disabling it writes the queue in plain text and leaves the key in Keychain for older backups. Current no longer requests that key on startup while encryption is off. Canceling the prompt leaves the setting unchanged.

Existing encrypted queues remain protected and may require Keychain approval to open. Keep the key to retain access. Before downgrading to 0.9.21, enable encryption, then quit Current. That version cannot read plain-text queues.

Current imports legacy `queue.json` into encrypted history and leaves the original file untouched. That copy may still contain private URLs. Once you have verified your queue in Current, you can move the old JSON file to Trash. Keep `queue.sqlite3`. Encryption does not cover existing backups, feed preferences, temporary files, exports or downloaded files.

Partial files use a hidden `.current-<job ID>` directory under the destination. Keep this directory with the job until completion or removal. The app applies macOS quarantine metadata before publishing files. Use a writable destination that supports extended attributes.

Public trackers, private sites, live streams and individual provider compatibility are not guaranteed. Use media you have permission to download. Current does not handle DRM, import browser credentials, or replace browser-generated downloads such as blob URLs automatically.

## Transfer engine

- Open transfer details for a live range map. Green ranges are complete. The engine can reassign the tail of an unfinished range and keeps server concurrency hints in memory for 30 minutes.
- File transfer options accept up to four space-separated mirrors with the expected SHA-256. Use trusted links and a checksum from the publisher. The original server must support validated ranges. A failed checksum prevents publication.
- The shared speed limit divides capacity across active jobs. It is approximate, particularly for fragmented media. Per-job limits still apply. The optional macOS HTTPS backend negotiates HTTP/2 or HTTP/3 when available. Its startup cost per range may make it slower.
- Direct jobs interrupted by a network outage or sleep are queued for recovery while Current is running. Servers without safe resume restart from byte zero. A low-space pause requires freeing space and resuming. Leave extra space for conversion and merging.

## Browser changes

Reload the extension and open tabs after updating. Use the arrow beside the download icon to request a maximum resolution or audio format. The extension popup remembers the preference and button visibility for each site. Exact available streams appear in Current after inspection. Click Review in the popup to send matching file links to Batch Download (up to 100 within the handoff size limit). Eligible buttons with a data-download-url attribute are also recognized. Custom URL handoffs always require a user decision before a download starts.

## Media

A playlist can list available resolutions even when the server refuses its video segments. For an unavailable HLS segment, reopen the original page to obtain a fresh playlist URL. Right-click the failed item, open **Transfer Details**, paste the new URL and choose **Update Link and Retry**. The scheme, server, port and path must match. If the path changed, start a new download. A server may also restrict playback to a particular session or network.

Select Apple compatible for H.264/AAC or Compact for up to 720p. Encoding uses VideoToolbox with software fallback. MP4 trim times in Transfer options are in seconds. Current downloads the full source before trimming. Select multiple subtitles for MP4 or MKV. Use the menu beside a thumbnail to save a PNG. Estimated sizes refer to the source. Cover art and metadata are optional for supported audio formats.

Choose Media for a direct, unprotected .m3u8 or .mpd stream and enable fixed-duration recording. Use Start later to schedule it. Current needs to be running and awake. FFmpeg receives the stream URL as a process argument. Timed recordings use original tracks in MKV and restart from live if resumed. Speed limits do not apply. DASH and long-running live broadcasts still need field tests.

## Torrents

Star selected files to give them higher priority. Pause and open details to revise the file selection. Active details show peers, tracker counts and piece health, plus a partial preview when supported media has a verified opening section. Extra HTTPS and UDP trackers are for public torrents. Timed seeding can also stop at a chosen upload ratio for this run.

Settings includes an optional folder watcher, a default magnet handler button and one public HTTPS RSS or Atom feed with a URL substring filter. New .torrent files and feed entries are offered for review. Existing items are skipped on initial scan. Feed checks run every 30 minutes while Current is open. Feed URLs and recent links are kept in local preferences. Keep private links out of the feed settings.

## Library

The **#** column numbers downloads by date added. The newest download has the highest number and appears first by default. Click **#** to switch between newest and oldest first. Hover over a number to see when the download was added. Filtering keeps the numbers from the full library, so you may see gaps.

The default **Table** view puts progress and errors under each filename. Size shows the total and Completed shows how much has downloaded. Narrow windows stack those values and the two transfer speeds. The first action pauses, resumes, retries or reveals a completed item in Finder. The second opens removal options. Change layouts under **… → Row style** and sorting under **… → Sort by**.

Click a data column heading to sort, then click again to reverse the order. Drag the divider at a heading’s right edge to resize it. Right-click the header to show or hide columns, or choose **Reset Columns** to restore the original widths and visibility. At least one column stays visible. Stacked columns share a divider but have individual sort and visibility controls. Scroll horizontally if the columns extend past the window. Current remembers the layout on this Mac.

Command-click or Shift-click to select items. Press Space on a selected completed row for Quick Look. Drag completed files to other apps, or use Share in a row menu. Speed in the menu bar, a Dock badge, menu-bar-only mode, completion sounds and shortcut choices are under Settings. The New Download sheet scrolls its options on small displays.

## Automation

Transfer options and Batch Download let you choose Main, Priority or Background. Priority starts first and Background runs one job at a time within the global concurrency limit. Choose Queue order and drag a queued row before another in the same queue. The Queue menu also offers one-time sleep after successful completion of the final running job.

Settings includes destination rules, custom filename templates, daily windows, opt-in clipboard review, metered-network waits, Low Power Mode limits and an optional Apple Shortcut to receive completed files. Active media and torrents continue outside the window. ZIP links have an opt-in extracted-folder-only mode that discards the archive after successful publication.

## History

Current follows Finder moves using macOS bookmarks and checks the file identity before Trash. Copy Diagnostics provides aggregate counts and system information. The optional recovery setting resumes interrupted jobs on launch. Public update delivery needs a signing identity and a release channel. This build does not install downloaded executable updates.

## iPhone handoff

See [iPhone setup](../Browser/iPhone/Setup.md). This optional workflow uses a Share Sheet Shortcut you generate and sign and a dedicated iCloud Drive folder you choose. It never starts transfers silently. URLs in that folder are plain text. On-device import and delivery depend on your iPhone and iCloud settings.

## Preference sync

Open Settings to enable opt-in features. For sync, choose the same dedicated folder on both Macs. A preexisting Current-Preferences-v1.json takes precedence. Changes are checked about every 20 seconds. Only media profile, video format, MP3 bitrate, row style, sort order, menu speed and Dock badge settings sync.
