"""Measure end-to-end process launch plus download on one controlled HTTP fixture."""
import json, http.server, os, re, statistics, subprocess, tempfile, time, uuid, threading
from pathlib import Path
block=os.urandom(65536)
size=len(block)*512
class Origin(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*args): pass
    def do_GET(self):
        interval=self.headers.get('Range')
        a,b=(0,size-1)
        if interval:
            lo,hi=re.match(r'bytes=(\d+)-(\d*)',interval).groups()
            a,b=int(lo),int(hi or size-1)
        self.send_response(206 if interval else 200)
        if interval: self.send_header('Content-Range',f'bytes {a}-{b}/{size}')
        self.send_header('Content-Type','application/octet-stream')
        self.send_header('Content-Disposition','attachment; filename="sample.bin"')
        self.send_header('Content-Length',str(b-a+1))
        self.send_header('ETag','"constant"')
        self.send_header('Accept-Ranges','bytes')
        self.end_headers()
        try:
            while a<=b:
                payload=block[a%len(block):a%len(block)+b-a+1]
                self.wfile.write(payload)
                a+=len(payload)
                time.sleep(.002)
        except OSError: pass
class Server(http.server.ThreadingHTTPServer):
    def handle_error(self,*args): pass
with tempfile.TemporaryDirectory() as temp, Server(('127.0.0.1',0),Origin) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    url=f'http://127.0.0.1:{server.server_port}/sample.bin'
    helper=Path(temp)/'WebKitDownload'
    subprocess.run(['swiftc','Tests/WebKitDownload.swift','-o',helper],check=True)
    path=Path(temp)/'sample.bin'
    app=Path('Current.app/Contents/Resources').resolve()
    timings={'Current':[],'WebKit':[]}
    for test in ('Current','WebKit','WebKit','Current','Current','WebKit'):
        cmd=[helper,url,path] if test=='WebKit' else [app/'runtime/bin/python','-IB',app/'worker.py']
        job=dict(id=str(uuid.uuid4()),folder=temp,url=url,kind='File',connections=4)
        start=time.monotonic()
        subprocess.run(cmd,input=json.dumps(job),text=True,stdout=subprocess.DEVNULL,check=True,timeout=30)
        timings[test].append(time.monotonic()-start)
        with path.open('rb') as file:
            assert all(file.read(len(block))==block for _ in range(512)) and file.read()==b''
        path.unlink()
    for name,times in timings.items():
        print(name,'median',round(statistics.median(times),3),'seconds',times)
    server.shutdown()
