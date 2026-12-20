"""Offline social login boundaries and track validation with synthetic media."""
import tempfile, subprocess, sys
from pathlib import Path
import yt_dlp
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import worker

url = 'https://www.facebook.com/stories/111/222/'
clip = 'https://video.example.fbcdn.net/movie.mp4?temporary=1'
job = dict(url=url,siteCookies=[
    dict(name='test',value='example',domain='.facebook.com',path='/'),
    dict(name='other',value='example',domain='.instagram.com',path='/')])
with yt_dlp.YoutubeDL(worker.media_options()) as ydl:
    worker.load_session(ydl,job)
    header = ydl.cookiejar.get_cookie_header
    assert header(url)=='test=example'
    for host in ['https://www.instagram.com/','https://facebook.com.invalid/','http://www.facebook.com/',clip]:
        assert not header(host)
assert worker.social_source(dict(job, visibleVideo=clip)) == clip
for invalid in ['http://x.fbcdn.net/movie.mp4','https://video.fbcdn.net.example/movie.mp4','https://localhost/a','blob:abc']:
    try: worker.social_source(dict(job, visibleVideo=invalid))
    except ValueError: pass
    else: raise AssertionError(invalid)
assert worker.social_source(dict(url='https://www.facebook.com/reels/234/')) == 'https://www.facebook.com/reel/234'
assert worker.social_source(dict(url='https://m.instagram.com/stories/demo/123/')) == 'https://www.instagram.com/stories/demo/123/'
assert worker.social_site('https://facebook.com@invalid.example/') is None
print('Service cookie scope, Story links and media host checks passed')
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    video = root/'silent.mp4'
    subprocess.run(['ffmpeg','-loglevel','error','-f','lavfi','-i','color=size=320x180:duration=1',str(video)],check=True)
    try: worker.verify_social_video(video)
    except ValueError as e: assert 'No audio' in str(e)
    else: raise AssertionError('Silent clip was accepted')
    worker.verify_social_video(video, True)
    audio = root/'sound.m4a'
    subprocess.run(['ffmpeg','-loglevel','error','-f','lavfi','-i','sine=duration=1',str(audio)],check=True)
    import http.server, threading, functools
    server = http.server.ThreadingHTTPServer(('127.0.0.1',0),functools.partial(http.server.SimpleHTTPRequestHandler,directory=temp))
    threading.Thread(target=server.serve_forever,daemon=True).start()
    base = 'http://127.0.0.1:%d/' % server.server_port
    info = dict(id='pair',title='Pair',extractor='fixture',webpage_url=url, formats=[
        dict(url=base+video.name,format_id='video',height=180,ext='mp4',vcodec='h264',acodec='none'),
        dict(url=base+audio.name,format_id='audio',ext='m4a',vcodec='none',acodec='aac')])
    with yt_dlp.YoutubeDL(dict(**worker.media_options(),format=worker.selected_format(dict(quality='stream:video',audioStream='audio')),outtmpl=temp+'/combined.%(ext)s')) as ydl:
        ydl.process_ie_result(info,download=True)
    server.shutdown()
    worker.verify_social_video(next(root.glob('combined.*')))
    print('Separate video and audio tracks merged, silent clip opt-in passed')
