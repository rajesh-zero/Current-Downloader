import hashlib, http.server, threading, tempfile, subprocess, sys, json, re, uuid, os
from pathlib import Path
data = os.urandom(6*1024*1024)
hits = set()
class Site(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def do_GET(self):
        a,b = map(int,re.findall(r'\d+',self.headers['Range']))
        if b:
            hits.add(self.path)
            assert self.headers['If-Range'] == '"'+self.path+'"'
            if self.path == '/dead':
                self.send_error(503)
                return
        self.send_response(206)
        self.send_header('Content-Range', f'bytes {a}-{b}/{len(data)}')
        self.send_header('ETag','"'+self.path+'"')
        self.end_headers()
        self.wfile.write(data[a:b+1] if self.path != '/bad' else bytes(b+1-a))
with tempfile.TemporaryDirectory() as tmp:
    server=http.server.ThreadingHTTPServer(('127.0.0.1',0),Site)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    base=f'http://127.0.0.1:{server.server_port}/'
    for path in ['ok','dead','bad']:
        job=dict(url=base+'source',mirrors=[base+path],checksum=hashlib.sha256(data).hexdigest(),folder=tmp,id=str(uuid.uuid4()),kind='File')
        r=subprocess.run([sys.executable,'worker.py'],input=json.dumps(job),capture_output=True,text=True,timeout=15)
        event=json.loads(r.stdout.splitlines()[-1])
        assert '/'+path in hits
        if path == 'bad':
            assert 'mismatch' in event['error'] and 'path' not in event
        else:
            assert Path(event['path']).read_bytes()==data
    server.shutdown()
print('Mirror mixing, failure recovery and rejection of corrupt content passed')

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from worker import MirrorPool
pool = MirrorPool(2)
assert pool.acquire(set()) == 0 and pool.acquire(set()) == 1
pool.finish(0,1024,1)
pool.finish(1,8192,1)
assert pool.acquire(set()) == 1
pool.finish(1,0,0,failed=True)
assert pool.acquire(set()) == 0
print("Measured mirror preference and failed mirror isolation passed")
