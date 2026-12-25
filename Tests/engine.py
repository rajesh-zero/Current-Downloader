"""A controlled HTTP origin with a transient error and a bandwidth limit."""
import hashlib, http.server, json, os, re, subprocess, sys, tempfile, threading, time, uuid
from pathlib import Path
worker = Path(__file__).resolve().parents[1]/'worker.py'
chunk = os.urandom(65536)
size = len(chunk)*1296 + 273
count = 0
ranges = []
tries = {}
class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def handle_one_request(self):
        try:
            super().handle_one_request()
        except ConnectionResetError:
            # A worker relinquishes the unused tail when another range takes it.
            self.close_connection = True
    def log_message(self,*args):
        pass
    def do_GET(self):
        global count
        if self.path in ('/retry', '/dropped', '/denied'):
            tries[self.path] = tries.get(self.path, 0) + 1
            first = tries[self.path] == 1
            if self.path == '/denied' or (first and self.path == '/retry'):
                self.send_error(403 if self.path == '/denied' else 503)
                return
            self.send_response(200)
            self.send_header('Content-Length',str(len(chunk)))
            self.send_header('Connection','close')
            self.end_headers()
            self.wfile.write(chunk[:1024] if first else chunk)
            return
        if self.path == '/single':
            count += 1
            self.send_response(200)
            self.send_header('Content-Length',str(len(chunk)*16))
            self.end_headers()
            self.wfile.write(chunk*16)
            return
        lo,hi = map(int,re.findall(r'\d+',self.headers['Range']))
        if hi > 0 and not ranges:
            ranges.append('retry')
            self.send_response(503)
            self.send_header('Content-Length','0')
            self.end_headers()
            return
        ranges.append((lo,hi)) if hi > 0 else None
        self.send_response(206)
        if hi == 0: self.send_header('Connection','close')
        self.send_header('Content-Length',str(hi-lo+1))
        self.send_header('Content-Range',f'bytes {lo}-{hi}/{size}')
        self.send_header('ETag','"v1"')
        self.end_headers()
        while lo <= hi:
            offset = lo % len(chunk)
            block = chunk[offset:offset+hi-lo+1]
            try:
                self.wfile.write(block)
            except (BrokenPipeError, ConnectionResetError):
                return
            lo += len(block)
            time.sleep(.006 if self.path == '/uneven.bin' and hi < size//5 else .002)

with tempfile.TemporaryDirectory() as folder:
    origin = http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
    threading.Thread(target=origin.serve_forever,daemon=True).start()
    def run(name,limit):
        job=dict(url=f'http://127.0.0.1:{origin.server_port}/{name}',folder=folder,kind='File',
                 id=str(uuid.uuid4()),limitKiB=limit,connections=4)
        result=subprocess.run([sys.executable,worker],input=json.dumps(job),capture_output=True,text=True,timeout=40)
        if name == 'denied':
            assert result.returncode != 0 and '403' in result.stdout
            return
        assert result.returncode == 0, result.stdout
        return result.stdout
    start=time.monotonic()
    single = [json.loads(line) for line in run('single',512).splitlines()]
    assert any(e.get('requestsInFlight') == [dict(index=0,slot=1,host='127.0.0.1')] for e in single)
    assert any(e.get('requestsInFlight') == [] for e in single)
    assert time.monotonic()-start >= 1.9 and count == 1
    events=run('large.bin',0)
    assert 'Server busy' in events and 'target connections' in events, events
    snapshots = []
    for event in map(json.loads, events.splitlines()):
        if 'segmentMap' in event:
            requests = event['requestsInFlight']
            snapshots.append(requests)
            assert len({r['slot'] for r in requests}) == len(requests)
            assert all(1 <= r['slot'] <= 4 and r['speed'] >= 0 for r in requests)
            assert all(0 <= r['index'] < len(event['segmentMap']) and r['host'] in ('localhost','127.0.0.1') for r in requests)
            blocks = sorted(event['segmentMap'])
            assert blocks[0][0] == 0 and blocks[-1][2] == size
            assert all(a <= b <= c for a,b,c in blocks)
            assert all(a[2] == b[0] for a,b in zip(blocks, blocks[1:]))
    assert len(snapshots) >= 2 and snapshots[-1] == []
    assert any(r['speed'] > 0 for s in snapshots for r in s)
    with open(Path(folder)/'large.bin','rb') as file:
        for _ in range(1296): assert file.read(len(chunk)) == chunk
        assert file.read() == chunk[:273]
    print('Single request, speed cap, retry, adaptive ranges and byte comparison passed')
    for name in ('retry','dropped'):
        assert 'Reconnecting' in run(name,0)
        assert tries['/'+name] == 2 and (Path(folder)/name).read_bytes() == chunk
    run('denied',0)
    assert tries['/denied'] == 2  # One range probe and one plain GET, no retry loop.
    print('Initial 503 recovery, interrupted single-stream restart and permanent error checks passed')
    assert 'Sharing an unfinished range' in run('uneven.bin',0)
    assert hashlib.file_digest((Path(folder)/'uneven.bin').open('rb'),'sha256').digest() == hashlib.file_digest((Path(folder)/'large.bin').open('rb'),'sha256').digest()
    print('Adaptive tail sharing passed')
    origin.shutdown()

sys.path.insert(0, str(worker.parent))
from worker import connection_target
slow = [.1, .1, .9, .8]
assert connection_target(3, 8, 100, 100, 0, slow) == 2
assert connection_target(3, 8, 130, 100, 0, slow) == 4
assert connection_target(3, 8, 100, 100, 100, [.1]*4) == 3
assert connection_target(1, 8, 50, 100, 0, slow) == 1
print("Response time, throughput and rate cap feedback passed")
