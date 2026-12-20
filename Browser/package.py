from pathlib import Path
import json, shutil
base = Path(__file__).resolve().parent
dest = base / 'Firefox'
shutil.copytree(base / 'Extension', dest, dirs_exist_ok=True)
manifest = dest / 'manifest.json'
m = json.loads(manifest.read_text())
m['background'] = {'scripts':['background.js']}
m['browser_specific_settings'] = {'gecko':{'id':'current@local.transfers', 'data_collection_permissions':{'required':['none']}}}
manifest.write_text(json.dumps(m, indent=2))

safari = base / 'Safari'
shutil.copytree(base/'Extension', safari, dirs_exist_ok=True)
manifest = safari/'manifest.json'
m = json.loads(manifest.read_text())
m['host_permissions'] = ['https://*/*','http://*/*']
m['background'] = {'scripts':['background.js'], 'persistent':False}
m['icons'] = {'48':'icon48.png', '128':'icon128.png'}
manifest.write_text(json.dumps(m,indent=2))
for script in safari.glob('*.js'):
    script.write_text(script.read_text().replace('chrome.', 'browser.'))
