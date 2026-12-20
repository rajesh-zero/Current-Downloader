import json, subprocess, tempfile, sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import worker
def fixture(root):
    src = Path(root)/'clip.mkv'
    subprocess.run(['ffmpeg','-y','-loglevel','error','-f','lavfi','-i','color=size=1440x810:duration=2','-f','lavfi','-i','sine=duration=2','-c:v','mpeg4','-c:a','pcm_s16le',src],check=True)
    return src
def probe(path):
    return json.loads(subprocess.check_output(['ffprobe','-v','error','-of','json','-show_streams','-show_format',path]))
with tempfile.TemporaryDirectory() as tmp:
    for profile in ['apple','compact']:
        out = worker.save_video(fixture(tmp),'mp4',profile=profile)
        video,audio = probe(out)['streams']
        assert video['codec_name']=='h264' and audio['codec_name']=='aac'
        assert video['height']==(720 if profile=='compact' else 810)
        print(profile,'passed')
    path = worker.save_video(fixture(tmp),'mp4',trim=[0.25,1.25])
    info = probe(path)
    assert abs(float(info['format']['duration'])-1)<0.1 and len(info['streams']) == 2
    try:
        worker.save_video(path,'mp4',trim=[2,1])
        raise AssertionError('Reversed interval')
    except ValueError:
        pass
    print('Clip timing and invalid bounds passed')
