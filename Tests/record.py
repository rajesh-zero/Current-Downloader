from pathlib import Path
import http.server, functools, tempfile, subprocess, json, threading, sys, uuid
with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    subprocess.run(['ffmpeg','-loglevel','error','-f','lavfi','-i','color=size=320x180:duration=4','-f','lavfi','-i','sine=duration=4','-c:v','libx264','-g','25','-c:a','aac','-f','hls','-hls_time','1','demo.m3u8'],cwd=root,check=True)
    server=http.server.ThreadingHTTPServer(('127.0.0.1',0),functools.partial(http.server.SimpleHTTPRequestHandler,directory=tmp))
    threading.Thread(target=server.serve_forever,daemon=True).start()
    job=dict(kind='Media',id=str(uuid.uuid4()),url=f'http://127.0.0.1:{server.server_port}/demo.m3u8',folder=tmp,recordSeconds=2)
    result=subprocess.run([sys.executable,'worker.py'],input=json.dumps(job),capture_output=True,text=True,timeout=20)
    assert result.returncode==0,result.stdout
    path=json.loads(result.stdout.splitlines()[-1])['path']
    meta=json.loads(subprocess.check_output(['ffprobe','-v','error','-show_format','-show_streams','-of','json',path]))
    assert len(meta['streams'])==2 and abs(float(meta['format']['duration'])-2)<.3
    print('Timed HLS recording with audio passed')
    server.shutdown()
