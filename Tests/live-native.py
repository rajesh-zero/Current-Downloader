"""Compare negotiated macOS HTTPS with the regular worker on a public sample."""
from pathlib import Path
import subprocess, tempfile, os, json, sys, uuid
with tempfile.TemporaryDirectory() as tmp:
    bridge = Path(tmp)/'CurrentHTTP'
    subprocess.run(['swiftc','Tools/NativeHTTP.swift','-o',bridge],check=True)
    url = 'https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4'
    result = subprocess.run([bridge],input=json.dumps(dict(url=url,headers={'Range':'bytes=0-511'})).encode(),capture_output=True,check=True,timeout=40)
    head, payload = result.stdout.split(b'\n',1)
    assert json.loads(head)['status']==206 and len(payload)==512
    print('Negotiated',result.stderr.decode())
    files=[]
    for native in ('', str(bridge)):
        job=dict(url=url,id=str(uuid.uuid4()),folder=tmp,kind='File')
        r=subprocess.run([sys.executable,'worker.py'], input=json.dumps(job),text=True,capture_output=True,
                         env=dict(os.environ,CURRENT_HTTP=native),timeout=80)
        assert r.returncode==0 and 'Retrying with standard' not in r.stdout, r.stdout
        files.append(Path(json.loads(r.stdout.splitlines()[-1])['path']).read_bytes())
    assert files[0] == files[1] and files[0].startswith(payload)
    print('HTTPS downloads matched')
