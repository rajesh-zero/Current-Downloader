"""Opt-in network check. Download public demo clips into a temporary directory."""
import json, os, subprocess, tempfile, uuid
from pathlib import Path
root=Path(__file__).resolve().parents[1]/'Current.app/Contents/Resources'
tools=root/'runtime/bin'
with tempfile.TemporaryDirectory() as tmp:
    for url in ['https://www.w3schools.com/html/html5_video.asp',
                'https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4']:
        job=dict(kind='Media', url=url, id=str(uuid.uuid4()), folder=tmp, quality='Best',videoFormat='mp4')
        out=subprocess.run([tools/'python','-IB',root/'worker.py'], env=dict(os.environ,PATH=str(tools)+':/usr/bin:/bin'),
                           text=True,input=json.dumps(job),capture_output=True,timeout=90)
        event=json.loads(out.stdout.splitlines()[-1])
        assert out.returncode==0, event
        path=Path(event['path'])
        meta=json.loads(subprocess.check_output([tools/'ffprobe','-v','error','-of','json','-show_format','-show_streams',path]))
        assert 'mp4' in meta['format']['format_name'] and float(meta['format']['duration']) > 0
        video=next(s for s in meta['streams'] if s['codec_type']=='video')
        print(url, path.stat().st_size, video['width'], video['height'], meta['format']['duration'], flush=True)
