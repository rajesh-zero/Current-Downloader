import errno, sys, tempfile, subprocess, json, uuid
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from worker import SpaceGuard
with tempfile.TemporaryDirectory() as root:
    guard = SpaceGuard(root)
    with patch('shutil.disk_usage') as usage:
        usage.return_value.free = guard.reserve + 4096
        guard.check(4096)
        usage.return_value.free -= 1
        try:
            guard.check(4096, force=True)
            raise AssertionError('Should pause')
        except OSError as e:
            assert e.errno == errno.ENOSPC
    job = dict(kind='File', folder=root, id=str(uuid.uuid4()), url='https://example.invalid/a')
    script = "import shutil,runpy; shutil.disk_usage=lambda path: type('Disk',(),dict(free=0)); runpy.run_path('worker.py', run_name='__main__')"
    result = subprocess.run([sys.executable,'-c',script],input=json.dumps(job),capture_output=True,text=True)
    assert json.loads(result.stdout)['paused'] and not list(Path(root).iterdir())
print('Disk preflight and low-space pause passed')
from worker import SharedRate
import time, os
with tempfile.TemporaryDirectory() as root:
    path = Path(root) / 'rate'
    with patch.dict(os.environ,CURRENT_SHARE=str(path)):
        path.write_text('131072')
        share = SharedRate(dict(limitKiB=256))
        start = time.monotonic()
        share.consume(32768)
        assert time.monotonic()-start >= .24
        path.write_text('524288')
        time.sleep(.22)
        assert share.rate() == 262144
        path.write_text('0')
        time.sleep(.22)
        assert share.rate() == 262144 and share.share == 0
print('Shared ceiling, per-job override and live changes passed')
from worker import output_name
job=dict(kind='File',url='https://example.org/file?private=secret',namingPattern='{host} - {name}')
assert output_name(job,'Sample.zip')=='example.org - Sample.zip'
job['namingPattern']='../../{name}'
assert '/' not in output_name(job,'Sample.zip')
job['saveName']='Manual'
assert output_name(job,'Sample.zip')=='Manual.zip'
print('Name template, path safety and manual override passed')
from worker import display_error
assert 'secret' not in display_error('403 for url: https://host/file?token=secret')
assert 'secret' not in display_error('Error with url: /private?sig=secret')
assert 'secret' not in display_error('Cookie: session=secret')
assert '403' in display_error('HTTP 403')
from worker import file_name
assert file_name('..') == 'Download' and '\u202e' not in file_name('report\u202e.pdf')
with tempfile.TemporaryDirectory() as root:
    base=Path(root)
    target=base/'keep'
    target.write_bytes(b'untouched')
    stage=base/'.current-partial'
    stage.mkdir()
    (stage/'data.part').symlink_to(target)
    job=dict(kind='File',folder=root,id='partial',url='https://example.invalid/a')
    r=subprocess.run([sys.executable,'worker.py'],input=json.dumps(job),capture_output=True,text=True)
    assert 'linked file' in r.stdout and target.read_bytes()==b'untouched'
print('Unsafe names and linked staging file passed')

from io import BytesIO
from types import SimpleNamespace
from worker import NativeResponse
response = object.__new__(NativeResponse)
response.proc = SimpleNamespace(stdout=BytesIO(b"abcdefghij"), wait=lambda:0)
chunks = response.iter_content(4)
first = next(chunks)
assert bytes(first) == b"abcd"
second = next(chunks)
assert second.obj is first.obj and bytes(second) == b"efgh"
assert bytes(next(chunks)) == b"ij" and next(chunks, None) is None
print("Native HTTPS buffer reuse and final short read passed")
from worker import range_budget
with tempfile.TemporaryDirectory() as root:
    path = Path(root)/"connections"
    with patch.dict(os.environ,CURRENT_CONNECTIONS=str(path)):
        for value, expected in [("3",3),("0",1),("16",8),("invalid",8)]:
            path.write_text(value)
            assert range_budget(8) == expected
print("Live global range budget and per-file maximum passed")

with tempfile.TemporaryDirectory() as root, patch.dict(os.environ,CURRENT_RESERVATIONS=str(Path(root)/"space.sqlite")):
    worker = subprocess.Popen([sys.executable,"-c",
        'import sys,time; from worker import SpaceGuard; SpaceGuard(sys.argv[1]).check(3000); print("ready",flush=True); time.sleep(20)',root],stdout=subprocess.PIPE)
    try:
        assert worker.stdout.readline() == b"ready\n"
        with patch("shutil.disk_usage") as usage:
            usage.return_value.free = SpaceGuard.reserve + 4096
            SpaceGuard(root).check(1000)
            try:
                SpaceGuard(root).check(2000)
                raise AssertionError("oversubscribed")
            except OSError as e:
                assert e.errno == errno.ENOSPC
            worker.kill()
            worker.wait()
            SpaceGuard(root).check(4096)
    finally:
        if worker.poll() is None:
            worker.kill()
            worker.wait()
print("Concurrent volume reservations and crash cleanup passed")
