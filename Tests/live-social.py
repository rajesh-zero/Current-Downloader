"""Opt-in checks of public videos via Current's packaged runtime, with no account."""
import concurrent.futures
import json
import os
from pathlib import Path
import subprocess
import tempfile
import uuid

root = Path(__file__).resolve().parents[1] / 'Current.app/Contents/Resources'
tools = root/'runtime/bin'
urls = [os.environ.get(key) for key in ('CURRENT_FACEBOOK_URL', 'CURRENT_INSTAGRAM_URL')]
if not all(urls):
    raise SystemExit("Set CURRENT_FACEBOOK_URL and CURRENT_INSTAGRAM_URL to public sample videos.")

def check(url):
    with tempfile.TemporaryDirectory() as tmp:
        job = dict(kind='Media', id=str(uuid.uuid4()), url=url, folder=tmp, quality='Best', videoFormat='mp4')
        result = subprocess.run([tools/'python','-IB',root/'worker.py'], text=True,
            input=json.dumps(job), env=dict(os.environ,PATH=str(tools)+':/usr/bin:/bin'),
            capture_output=True,timeout=75)
        event = json.loads(result.stdout.splitlines()[-1])
        if result.returncode:
            print(url, event.get('error','')[:140], flush=True)
            return False
        tracks = subprocess.check_output([tools/'ffprobe','-v','error','-show_entries',
            'stream=codec_type,height,duration','-of','csv', event['path']], text=True)
        assert 'video' in tracks and 'audio' in tracks
        print(url, tracks.strip(), flush=True)
        return True

with concurrent.futures.ThreadPoolExecutor(2) as executor:
    results = list(executor.map(check, urls))
assert all(results)
