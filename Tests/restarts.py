"""Repeated forced worker exits, connection-count changes and a changed ETag."""
import http.server, threading, os, re, time, subprocess, tempfile, json, uuid, sys
from pathlib import Path

class Origin(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def do_GET(self):
        current=data
        lo,hi=map(int,re.findall(r'\d+',self.headers['Range']))
        self.send_response(206)
        self.send_header('ETag',tag)
        self.send_header('Content-Length',str(hi-lo+1))
        self.send_header('Content-Range',f'bytes {lo}-{hi}/{len(current)}')
        self.end_headers()
        try:
            for n in range(lo,hi+1,65536):
                self.wfile.write(current[n:min(n+65536,hi+1)])
                time.sleep(.003)
        except OSError:
            pass
with tempfile.TemporaryDirectory() as folder,http.server.ThreadingHTTPServer(('127.0.0.1',0),Origin) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    url=f'http://127.0.0.1:{server.server_port}/demo'
    data=os.urandom(32*1024*1024+219)
    tag='"original"'
    for replace in (False,True):
        job=dict(kind='File',url=url,folder=folder,id=str(uuid.uuid4()))
        stage=Path(folder)/('.current-'+job['id'])
        for connections in [4,2,6,3]:
            job['connections']=connections
            proc=subprocess.Popen([sys.executable,'worker.py'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
            proc.stdin.write(json.dumps(job)+'\n')
            proc.stdin.close()
            for line in proc.stdout:
                if json.loads(line).get('done',0)>0:
                    proc.kill()
                    break
            assert proc.wait(timeout=10)<0
            checkpoint=json.loads((stage/'ranges.json').read_text())
            assert checkpoint[0][0]==tag
        if replace:
            data=os.urandom(len(data))
            tag='"replacement"'
        result=subprocess.run([sys.executable,'worker.py'],input=json.dumps(job),capture_output=True,text=True,timeout=20)
        assert result.returncode==0,result.stdout[-400:]
        assert Path(json.loads(result.stdout.splitlines()[-1])['path']).read_bytes()==data
    server.shutdown()
print('Eight forced interruptions, range count changes and changed ETag passed')
