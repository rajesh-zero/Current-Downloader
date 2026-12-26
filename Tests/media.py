"""Exercise discovery and selection against local, generated HLS renditions."""
import http.server
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import uuid

worker = Path(__file__).resolve().parents[1] / 'worker.py'
requests = []


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args):
        super().__init__(*args, directory=web)

    def do_GET(self):
        requests.append(self.path)
        if self.path.endswith('.ts?token=expired'):
            self.send_error(410)
            return
        super().do_GET()

    def log_message(self, *args):
        pass


def run(**job):
    result = subprocess.run([sys.executable, '-I', worker], text=True, capture_output=True,
                            input=json.dumps(dict(url=url, **job)), timeout=30)
    assert result.returncode == 0, result.stdout + result.stderr
    return json.loads(result.stdout.splitlines()[-1])


with tempfile.TemporaryDirectory() as tmp:
    web = Path(tmp) / 'web'
    web.mkdir()
    master = '#EXTM3U\n'
    for width, height in [(320,180), (640,360)]:
        subprocess.run(['ffmpeg', '-loglevel', 'error', '-f', 'lavfi', '-i',
                        f'color=size={width}x{height}:duration=1', '-f', 'lavfi', '-i',
                        'sine=duration=1', '-c:v', 'libx264', '-c:a', 'aac', '-f', 'hls',
                        f'{height}.m3u8'], cwd=web, check=True)
        master += f'#EXT-X-STREAM-INF:BANDWIDTH={height*1000},RESOLUTION={width}x{height}\n{height}.m3u8\n'
    (web / 'master.m3u8').write_text(master)
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f'http://127.0.0.1:{server.server_port}/master.m3u8'
    info = run(action='detect')
    assert info['heights'] == [360, 180], info
    assert not any(path.endswith('.ts') for path in requests)
    chosen = next(stream for stream in info['streams'] if stream['label'].startswith('180p'))
    for quality, expected in [('stream:'+chosen['id'],'180'),('height:180', '180'), ('Audio', 'audio')]:
        path = run(kind='Media', id=str(uuid.uuid4()), folder=tmp, quality=quality, videoFormat='mp4')['path']
        streams = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-of', 'json',
                                                      '-show_streams', path]))['streams']
        if expected == 'audio':
            assert [s['codec_type'] for s in streams] == ['audio']
        else:
            assert any(s.get('height') == int(expected) for s in streams)
    for source, target, expected, container in [
        ('mkv', 'mp4', 'mp4', 'mp4'),
        ('mp4', 'mkv', 'mkv', 'matroska'),
        ('mkv', 'original', 'mkv', 'matroska')
    ]:
        fixture = web / ('movie.' + source)
        subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', str(web / '180.m3u8'),
                        '-c', 'copy', str(fixture)], check=True)
        url = f'http://127.0.0.1:{server.server_port}/{fixture.name}'
        output = run(kind='Media', id=str(uuid.uuid4()), folder=tmp, quality='Best', videoFormat=target)['path']
        meta = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-of', 'json',
                                                   '-show_streams', '-show_format', output]))
        assert Path(output).suffix == '.' + expected, output
        assert container in meta['format']['format_name'].split(',')
        assert {s['codec_name'] for s in meta['streams']} == {'h264', 'aac'}
        if target == 'original':
            assert Path(output).read_bytes() == fixture.read_bytes()
        print(source, 'to', target, 'passed')
    long_name = 'Example.' + 'Video.'*30 + '720p.mkv'
    fixture = web / long_name
    fixture.write_bytes((web / 'movie.mkv').read_bytes())
    url = f'http://127.0.0.1:{server.server_port}/{long_name}?X-Amz-Signature=abc%2B123&response-content-disposition=attachment%3Bfilename%3Dexample.mkv'
    before = len(requests)
    assert run(action='detect') == {'direct':True} and len(requests) == before
    original = Path(run(kind='File', id=str(uuid.uuid4()), folder=tmp)['path'])
    assert original.name == long_name and original.read_bytes() == fixture.read_bytes()
    assert requests[-1] == '/' + url.split('/', 3)[3]
    converted = Path(run(kind='Media', id=str(uuid.uuid4()), folder=tmp, quality='Best', videoFormat='mp4')['path'])
    assert converted.suffix == '.mp4' and len(converted.name.encode()) < 200
    for index in range(2):
        path = run(kind='Media', id=str(uuid.uuid4()), folder=tmp, quality='Best',
                   videoFormat='mp4', saveName='../Part 1: A+B & 日本語.mkv')['path']
        assert Path(path).parent == Path(tmp)
        assert Path(path).name == 'Part 1 A+B & 日本語' + (' (2)' if index else '') + '.mp4', path
    direct = Path(run(kind='File', id=str(uuid.uuid4()), folder=tmp, saveName='🎵'*200)['path'])
    assert direct.suffix == '.mkv' and len(direct.name.encode()) <= 220
    assert direct.read_bytes() == fixture.read_bytes()
    print('Tab title, duplicate names, Unicode, directory safety and converted extension passed')
    print('Long signed MKV, no automatic media extraction, preserved query and manual conversion passed')
    url = f'http://127.0.0.1:{server.server_port}/movie.mp4'
    import yt_dlp
    sys.path.insert(0, str(worker.parent))
    from worker import media_options, media_rule, selected_format
    assert media_rule('https://m.youtube.com/watch?v=fixture') == {'host':'youtube.com'}
    assert not media_rule('https://youtube.com.example.org/watch?v=fixture')
    assert not media_rule('https://sample.test/view_video.php?viewkey=')
    assert not media_rule('https://sample.test/other?viewkey=fixture')
    page = 'https://sample.test/view_video.php?viewkey=fixture'
    assert 'format_sort' not in media_options('https://sample.test/other')
    def watch_choice(quality, download=False):
        options = media_options(page)
        options.update(format=selected_format(dict(quality=quality)),outtmpl=tmp+'/watch.%(ext)s')
        with yt_dlp.YoutubeDL(options) as ydl:
            return ydl.process_ie_result(dict(id='fixture', title='Example', extractor='fixture',
                formats=[dict(url=url, height=180, format_id='direct', ext='mp4'),
                         dict(url=url.replace('movie.mp4','180.m3u8'),height=180,format_id='playlist',ext='mp4',protocol='m3u8_native'),
                         dict(url=url.replace('movie.mp4','360.m3u8'),height=360,format_id='hd',ext='mp4',protocol='m3u8_native')]),
                download=download)['format_id']
    assert watch_choice('Best') == 'hd'
    assert watch_choice('stream:playlist') == 'playlist'
    assert watch_choice('height:180',True) == 'direct'
    tracks = json.loads(subprocess.check_output(['ffprobe','-v','error','-of','json','-show_streams',tmp+'/watch.mp4']))['streams']
    assert {'video','audio'} <= {s['codec_type'] for s in tracks}
    print('Watch page quality, explicit HLS choice and direct MP4 with audio passed')
    target = run(kind='Media',id=str(uuid.uuid4()),folder=tmp,quality='MP3',audioKbps=256)['path']
    rate = subprocess.check_output(['ffprobe','-v','error','-of','csv=p=0','-show_entries','stream=bit_rate',target])
    assert int(rate) == 256000, rate
    print('Exact stream and MP3 bitrate passed')
    for quality,codec in [('MP3','mp3'),('M4A','aac'),('Opus','opus'),('WAV','pcm_s16le'),('FLAC','flac')]:
        output=run(kind='Media',id=str(uuid.uuid4()),folder=tmp,quality=quality)['path']
        stream=json.loads(subprocess.check_output(['ffprobe','-v','error','-of','json','-show_streams',output]))['streams']
        assert stream[0]['codec_name'] == codec, stream
        print(quality, 'passed')
    (web / 'sub.vtt').write_text('WEBVTT\n\n00:00:00.000 --> 00:00:00.850\nCurrent test\n')
    (web / 'caption.html').write_text('<title>Subtitle fixture</title><video controls><source src="/movie.mp4" type="video/mp4"><track kind="subtitles" srclang="en" src="/sub.vtt"><track kind="subtitles" srclang="fr" src="/sub.vtt"></video>')
    url=f'http://127.0.0.1:{server.server_port}/caption.html'
    assert 'en' in run(action='inspect')['subtitles']
    for container in ['mp4','mkv']:
        output=run(kind='Media',id=str(uuid.uuid4()),folder=tmp,quality='Best',videoFormat=container,subtitleTracks=['en','fr'])['path']
        meta=json.loads(subprocess.check_output(['ffprobe','-v','error','-of','json','-show_streams',output]))
        assert {stream['tags']['language'] for stream in meta['streams'] if stream['codec_type']=='subtitle'} == {'eng','fra'}
        print('Subtitle track in',container,'passed')
    (web / 'collection.html').write_text('<title>Fixtures</title><video src="/movie.mp4"></video><video src="/movie.mkv"></video>')
    url = f'http://127.0.0.1:{server.server_port}/collection.html'
    collection = run(action='playlist')
    assert len(collection['links']) == 2, collection
    assert set(collection['titles']) == set(collection['links'])
    print('Playlist extraction and title matching passed')
    # A valid signed playlist can point to a segment the CDN no longer serves.
    url = f'http://127.0.0.1:{server.server_port}/signed.m3u8?token=private-test'
    playlist = (web / '180.m3u8').read_text()
    (web / 'signed.m3u8').write_text(playlist.replace('.ts', '.ts?token=expired'))
    run(action='detect')
    signed = dict(kind='Media',id=str(uuid.uuid4()),folder=tmp,quality='Best',videoFormat='mp4')
    failure = subprocess.run([sys.executable, '-I', worker], text=True, capture_output=True,
                             input=json.dumps(dict(url=url, **signed)), timeout=30)
    assert failure.returncode != 0, failure.stdout
    message = json.loads(failure.stdout.splitlines()[-1])['error']
    assert '410' in message and 'fresh' in message and 'token' not in message, message
    url = url.replace('private-test','renewed')
    (web / 'signed.m3u8').write_text(playlist.replace('.ts', '.ts?token=renewed'))
    restored = run(**signed)['path']
    assert any(path.endswith('.ts?token=renewed') for path in requests)
    assert Path(restored).stat().st_size > 0
    print('Signed HLS failure and refreshed link passed')
    server.shutdown()
    server.server_close()
    print('HLS inspection, exact video height and audio-only download passed')

from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import worker
with tempfile.TemporaryDirectory() as tmp:
    calls=[]
    def attempt(job, stage, allow):
        calls.append(allow)
        if allow:
            (stage/"sample.part").write_bytes(b"old")
            raise worker.ExpiredMedia()
        assert not (stage/"sample.part").exists()
        file=stage/"sample.mp4"
        file.write_bytes(b"new")
        return file,file.name
    with patch.object(worker,"media_attempt",attempt):
        file,name=worker.media({},Path(tmp))
    assert calls==[True,False] and file.read_bytes()==b"new"
print("Single media re-extraction without mixing partial files passed")
