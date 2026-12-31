"""Verify reuse of the probe connection without replaying cookies from the probe."""
import http.server, json, re, subprocess, sys, tempfile, threading, uuid
from pathlib import Path

data = b"fixture" * 100000
class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self,*args):
        pass
    def do_GET(self):
        requests.append((self.client_address, self.headers.get("Cookie")))
        lo, hi = map(int,re.findall(r"\d+",self.headers["Range"]))
        self.send_response(206)
        self.send_header("Content-Range",f"bytes {lo}-{hi}/{len(data)}")
        self.send_header("Content-Length",str(hi-lo+1))
        self.send_header("ETag",'"fixture"')
        if hi == 0:
            self.send_header("Set-Cookie","probe=private; Path=/")
            if self.path == "/close":
                self.send_header("Connection","close")
        self.end_headers()
        self.wfile.write(data[lo:hi+1])

with http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    for mode in ("reuse","close"):
        with tempfile.TemporaryDirectory() as folder:
            requests = []
            job = dict(kind="File",id=str(uuid.uuid4()),folder=folder,connections=1,
                       url=f"http://127.0.0.1:{server.server_port}/{mode}")
            subprocess.run([sys.executable,"-IB","worker.py"],input=json.dumps(job),text=True,
                           stdout=subprocess.DEVNULL,check=True,timeout=15)
            assert Path(folder,mode).read_bytes() == data
            assert len(requests)==2 and all(cookie is None for _,cookie in requests)
            sockets = len(set(addr for addr,_ in requests))
            print(mode,sockets,"TCP connections")
            assert sockets == (1 if mode == "reuse" else 2)
    server.shutdown()
