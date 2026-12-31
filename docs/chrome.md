# Send to Current for Chrome

Run `python3 Browser/chrome.py` on macOS. The script prints the path to the Chrome Web Store ZIP. Upload that ZIP unchanged in the developer dashboard. The store supplies its own extension ID. For local testing, unzip into a dedicated folder and choose **Load unpacked** on `chrome://extensions` with Developer mode enabled. Reload open sites.

Click the extension to enable file capture, choose categories and set exceptions per site. Hover over a player to choose a quality or audio preset. The source size estimate appears when the player declares its byte size or bitrate and duration. The popup lists distinct video URLs and supported post links. Shift-click bypasses capture.

## Optional Mac connection

The Chrome ZIP includes two optional permissions. The Mac features require a build of Current containing CurrentBrowser. The published 0.9.24 DMG supports regular link and video handoff.

1. Install the new Current app in Applications. Open the extension popup and expand **Mac connection**.
2. Copy the extension ID. Open Current → Settings → Browser integration → Connect Chrome. Paste the ID and choose **Connect**. Only pair the ID of your own trusted installation.
3. Choose **Connect to Current** in Chrome. Native messaging lets the popup show the number of active downloads and combined speed. The Mac writes these two values locally while transfers run.
4. To catch more downloads, enable file capture and **Hand off browser downloads**. This requires Chrome’s downloads permission. The add-on checks the referring site, file category and browser safety status. Chrome pauses eligible downloads and cancels its copy when Current acknowledges the review request. Choose Download in Current to start. If you dismiss the review, click the original link again to retry. If the Mac connection fails, the extension requests that Chrome resume.

Private browsing, missing referrers, browser-only blob URLs, authenticated sessions, POST requests and downloads that finish immediately may require downloading in Chrome. Links needing cookies or request bodies may fail in Current. The helper receives the download URL, which may contain a private access token, and the filename. It does not receive browser cookies.

Disconnect in both the popup and Current Settings before removing the extension or moving the app. Pair again if the ID or app location changes. Pairing registers a single allowed origin in `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.current.transfers.json`.

## Local testing

Run `node Tests/extension.js`, `node Tests/popup.js` and `node Tests/chrome-downloads.js`. For the archive smoke test, install playwright-core, point CHROME_TEST_BINARY at Google Chrome for Testing and run `node Tests/chrome.cjs path/to/package.zip`. The test uses a temporary profile and loopback page.

The 0.9.30 build includes the unpacked **Browser/Chrome** folder. Copy it to a permanent folder before loading it. Keep the folder in place. The **Browser/Extension** folder is the generic version without the Mac connection.
