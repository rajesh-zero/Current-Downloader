import http.server, threading, subprocess, sys, json, os, tempfile, pathlib, uuid, re, time
import libtorrent as lt
data = os.urandom(5*1024*1024+17)
ranges = []

class Server(http.server.SimpleHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_GET(self):
        if self.path != '/test.bin':
            return super().do_GET()
        lo,hi = map(int,re.findall(r'\d+',self.headers['Range']))
        ranges.append((lo,hi))
        self.send_response(206)
        self.send_header('ETag','"fixture"')
        self.send_header('Content-Range',f'bytes {lo}-{hi}/{len(data)}')
        self.end_headers()
        try:
            for i in range(lo,hi+1,65536):
                self.wfile.write(data[i:min(hi+1,i+65536)])
                time.sleep(.01)
        except OSError: pass

worker = pathlib.Path('worker.py').resolve()
with tempfile.TemporaryDirectory() as tmp:
    os.chdir(tmp)
    root=pathlib.Path(tmp)
    server=http.server.ThreadingHTTPServer(('127.0.0.1',0), Server)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    url=f'http://127.0.0.1:{server.server_port}/'
    def run(kind,source,quality='Best',ident=None,interrupt=False):
        p=subprocess.Popen([sys.executable,worker],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
        job=dict(id=ident or str(uuid.uuid4()),folder=tmp,kind=kind,url=source,quality=quality)
        p.stdin.write(json.dumps(job)+'\n')
        p.stdin.close()
        for line in p.stdout:
            event=json.loads(line)
            if interrupt and event.get('done'):
                p.terminate()
                p.wait()
                return
        assert p.wait()==0, event
        path=pathlib.Path(event['path'])
        assert subprocess.check_output(['xattr','-p','com.apple.quarantine',path])
        print(kind,path.name,flush=True)
        return path
    ident=str(uuid.uuid4())
    run('File',url+'test.bin',ident=ident,interrupt=True)
    ranges.clear()
    assert run('File',url+'test.bin',ident=ident).read_bytes()==data
    assert sum(b-a+1 for a,b in ranges)<len(data)
    subprocess.run(['ffmpeg','-loglevel','error','-f','lavfi','-i','sine=duration=1','tone.m4a'],check=True)
    assert run('File',url+'tone.m4a').read_bytes()==(root/'tone.m4a').read_bytes()
    run('Media',url+'tone.m4a','MP3')
    fs=lt.file_storage()
    lt.add_files(fs,'test.bin')
    t=lt.create_torrent(fs)
    t.set_priv(True)

    lt.set_piece_hashes(t,'.')
    (root/'test.torrent').write_bytes(lt.bencode(t.generate()))
    seed=lt.session({'listen_interfaces':'127.0.0.1:0','enable_dht':False,'enable_lsd':False,'enable_upnp':False,'enable_natpmp':False})
    params=lt.add_torrent_params()
    params.ti=lt.torrent_info(str(root/'test.torrent'))
    params.save_path=tmp
    handle=seed.add_torrent(params)
    sys.path.insert(0,str(worker.parent))
    from worker import torrent, publish
    stage=root/'stage'
    stage.mkdir()
    client=lt.session({'listen_interfaces':'127.0.0.1:0','enable_dht':False,'enable_lsd':False,'enable_upnp':False,'enable_natpmp':False})
    def connect():
        for _ in range(40):
            time.sleep(.5)
            handles = client.get_torrents()
            if handles:
                try:
                    if handles[0].status().num_peers:
                        return
                    handles[0].connect_peer(('127.0.0.1',seed.listen_port()))
                except RuntimeError:
                    if handles[0].is_valid():
                        raise
                    return  # The worker removed the completed transfer.
    threading.Thread(target=connect,daemon=True).start()
    import signal
    signal.alarm(25)
    file,name=torrent({'url':str(root/'test.torrent')},stage,client)
    signal.alarm(0)
    assert publish(file,root,name).read_bytes()==data
    print('Local peer transfer passed')
    server.shutdown()
