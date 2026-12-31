from pathlib import Path
import json, re, shutil
base = Path(__file__).resolve().parent
# Content scripts run synchronously, so no click needs to wait for an async rules fetch.
rules = json.loads((base.parent / 'media-rules.json').read_text(encoding='utf-8'))
if not isinstance(rules, list):
    raise ValueError('media-rules.json must be a list')
seen = set()
for index, rule in enumerate(rules):
    fields = ('host', 'path', 'query')
    def invalid(reason):
        raise ValueError(f'media-rules.json rule {index + 1}: {reason}')

    if not isinstance(rule, dict) or set(rule) - {*fields, 'preferDirect'}:
        invalid('expected an object with known fields')
    if not ('host' in rule or 'path' in rule):
        invalid('specify a host or path')
    if any(not isinstance(rule[k], str) or not rule[k].strip() for k in fields if k in rule):
        invalid('host, path and query must be nonempty strings')
    if 'host' in rule and not re.fullmatch(r'[a-z0-9-]+(?:\.[a-z0-9-]+)*', rule['host']):
        invalid('use a lowercase domain without a scheme, port or wildcard')
    if not rule.get('path', '/').startswith('/'):
        invalid('path must start with /')
    if not isinstance(rule.get('preferDirect', False), bool):
        invalid('preferDirect must be true or false')
    match = tuple(rule.get(k) for k in fields)
    if match in seen:
        invalid('duplicate match')
    seen.add(match)
(base / 'Extension' / 'media-rules.js').write_text(
    'const currentMediaRules = ' + json.dumps(rules) + ';\n', encoding='utf-8')

dest = base / 'Firefox'
shutil.copytree(base / 'Extension', dest, dirs_exist_ok=True)
shutil.copyfile(base / "firefox-buttons.js", dest / "firefox-buttons.js")
# Remove obsolete Chrome files left by older local builds.
for stale in ("chrome-downloads.js", "chrome-status.js"):
    (dest / stale).unlink(missing_ok=True)
manifest = dest / 'manifest.json'
m = json.loads(manifest.read_text())
m['content_scripts'][0]['js'].insert(0,'firefox-buttons.js')
m['background'] = {'scripts':['background.js']}
m['browser_specific_settings'] = {'gecko':{'id':'current@local.transfers', 'data_collection_permissions':{'required':['none']}}}
m["browser_specific_settings"]["gecko"]["update_url"] = "https://raw.githubusercontent.com/rajesh-zero/Current-Downloader/main/Browser/updates.json"
manifest.write_text(json.dumps(m, indent=2))

# Firefox and Safari expose promise-based extension APIs under browser.
def use_browser_api(folder):
    for name in ('background.js', 'popup.js', 'video.js'):
        script = folder / name
        script.write_text(script.read_text().replace('chrome.', 'browser.'))

use_browser_api(dest)

safari = base / 'Safari'
shutil.copytree(base/'Extension', safari, dirs_exist_ok=True)
manifest = safari/'manifest.json'
m = json.loads(manifest.read_text())
m['host_permissions'] = ['https://*/*','http://*/*']
m['background'] = {'scripts':['background.js'], 'persistent':False}
m['icons'] = {'48':'icon48.png', '128':'icon128.png'}
manifest.write_text(json.dumps(m,indent=2))
use_browser_api(safari)
