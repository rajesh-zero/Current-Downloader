"""Explicitly opt-in large file test. Writes and verifies each size before unlinking."""
import argparse, hashlib, http.server, json, os, re, resource, shutil, subprocess, sys, tempfile, threading, time, uuid
from pathlib import Path

parser=argparse.ArgumentParser()
parser.add_argument('gib',type=int,nargs='+',choices=(1,10,50))
args=parser.parse_args()
block=os.urandom(1024*1024)
class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*args): pass
    def do_GET(self):
        lo,hi=map(int,re.findall(r'\d+',self.headers['Range']))
        self.send_response(206)
        self.send_header('Content-Length',str(hi-lo+1))
        self.send_header('Content-Range',f'bytes {lo}-{hi}/{size}')
        self.send_header('ETag',f'"large-{size}"')
        self.end_headers()
        try:
            while lo<=hi:
                part=block[lo%len(block):lo%len(block)+hi-lo+1]
                self.wfile.write(part)
                lo+=len(part)
        except OSError: pass
class Server(http.server.ThreadingHTTPServer):
    def handle_error(self,*args): pass
with tempfile.TemporaryDirectory() as tmp, Server(('127.0.0.1',0),Handler) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    for gib in args.gib:
        size=gib*2**30 + 37
        if shutil.disk_usage(tmp).free < size + 32*2**30:
            raise RuntimeError('Insufficient free space for this test')
        job=dict(kind='File',folder=tmp,id=str(uuid.uuid4()),url=f'http://127.0.0.1:{server.server_port}/demo.bin',connections=4)
        start=time.monotonic()
        before=resource.getrusage(resource.RUSAGE_CHILDREN)
        result=subprocess.run([sys.executable,'worker.py'],input=json.dumps(job),text=True,capture_output=True,timeout=900)
        elapsed=time.monotonic()-start
        stats=resource.getrusage(resource.RUSAGE_CHILDREN)
        assert result.returncode==0,result.stdout[-500:]
        path=Path(json.loads(result.stdout.splitlines()[-1])['path'])
        assert path.stat().st_size == size
        print(f'{gib} GiB {elapsed:.2f}s, {gib*1024/elapsed:.1f} MiB/s, worker high water {stats.ru_maxrss/2**20:.1f} MiB, CPU {stats.ru_utime+stats.ru_stime-before.ru_utime-before.ru_stime:.1f}s',flush=True)
        with path.open('rb') as stream:
            for i in range(gib*1024):
                assert stream.read(len(block))==block,i
            assert stream.read()==block[:37]
        path.unlink()
        print(f'{gib} GiB exact byte comparison passed and test output removed',flush=True)
    server.shutdown()
