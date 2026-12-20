from pathlib import Path
import http.server, functools, tempfile, subprocess, json, threading, sys, uuid
with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    subprocess.run(['ffmpeg','-loglevel','error','-f','lavfi','-i','sine=duration=1',root/'music.m4a'],check=True)
    subprocess.run(['ffmpeg','-loglevel','error','-f','lavfi','-i','color=blue:size=100x100','-frames:v','1',root/'cover.jpg'],check=True)
    (root/'test.html').write_text('<title>Fixture</title><video poster="/cover.jpg" src="/music.m4a"></video>')
    server=http.server.ThreadingHTTPServer(('127.0.0.1',0),functools.partial(http.server.SimpleHTTPRequestHandler,directory=tmp))
    threading.Thread(target=server.serve_forever,daemon=True).start()
    job=dict(kind='Media',id=str(uuid.uuid4()),url=f'http://127.0.0.1:{server.server_port}/test.html',folder=tmp,quality='MP3',audioArtwork=True)
    result=subprocess.run([sys.executable,'worker.py'],input=json.dumps(job),capture_output=True,text=True,timeout=20)
    assert result.returncode==0,result.stdout
    path=json.loads(result.stdout.splitlines()[-1])['path']
    import mutagen
    tags=mutagen.File(path).tags
    assert tags.getall('APIC') and tags.getall('TIT2'),list(tags)
    print('Embedded picture and title in MP3 passed')
    server.shutdown()
