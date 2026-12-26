"""Point future Firefox installs at an already signed and published XPI."""
from hashlib import sha256
import json
from pathlib import Path
import re
import sys
from urllib.request import urlopen
from io import BytesIO
from zipfile import ZipFile

version, digest = sys.argv[1:]
if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+',version):
    raise ValueError("Expected a release version")
link = f"https://github.com/rajesh-zero/Current-Downloader/releases/download/firefox-v{version}/Send-to-Current-{version}.xpi"
with urlopen(link, timeout=30) as response:
    data = response.read(10*1024*1024)
if sha256(data).hexdigest() != digest:
    raise ValueError("Published XPI does not match the Mozilla download")
with ZipFile(BytesIO(data)) as package:
    manifest = json.loads(package.read("manifest.json"))
    addon = manifest["browser_specific_settings"]["gecko"]["id"]
    if (addon != "current@local.transfers" or manifest["version"] != version
            or "META-INF/mozilla.rsa" not in package.namelist()):
        raise ValueError("Unexpected Mozilla package")
feed = {"addons":{addon:{"updates":[{"version":version,"update_link":link,"update_hash":"sha256:"+digest}]}}}
Path(__file__).with_name("updates.json").write_text(json.dumps(feed,indent=2)+"\n")
