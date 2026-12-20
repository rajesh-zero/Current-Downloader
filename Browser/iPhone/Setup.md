# Send a link from an iPhone to Current

1. Create an empty **Current Inbox** folder in iCloud Drive. Use a private folder. Anyone with access can read its link files.
2. Open **Send to Current.shortcut** on the iPhone and review the actions before adding it to Shortcuts. You can also import it on the Mac from Current → Settings → iPhone handoff if Shortcuts sync is enabled.
3. In Current → Settings → iPhone handoff, choose that same folder. Leave Current running.
4. On iPhone, share one web URL to **Send to Current**. Select **Current Inbox** as the save destination. If sharing a webpage gives you text instead of a URL, share the link directly.
5. Once the file has synced, Current checks the folder about every ten seconds. Review the link and press Check Link in Current. Download settings and website logins stay on the Mac.

The Shortcut saves a timestamped text file such as `Current-20261220-101203-001.txt`. No iCloud account details or browser cookies are copied. Files remain in the folder until you delete them. Avoid sharing sensitive or short-lived URLs. Current records a local digest to suppress repeat requests for the same URL. Stop watching at any time from Settings.

If the Shortcut does not appear, check its Share Sheet setting in Shortcuts and confirm the input is a URL. To test the Mac side separately, save a single plain-text web link under a fresh timestamped name using the format above and click Check Now after a few seconds.

## Create the optional Shortcut from source

The repository includes a generator. To create an importable Shortcut, run these commands on your Mac from the project root after building Current. The signing command submits the generated generic workflow to Apple for validation. Anyone with the resulting file can import it. Skip this step if you prefer to use the folder with plain text files.

```sh
.venv/bin/python Tools/shortcut.py
shortcuts sign --mode anyone --input ".build/Send to Current.shortcut" --output "Browser/iPhone/Send to Current.shortcut"
./build.sh
```

Open the signed file from Finder or transfer it to your iPhone. Reinstall the rebuilt app if you want the import button in Settings. Keep the signed file out of commits.
