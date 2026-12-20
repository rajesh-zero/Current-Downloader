from pathlib import Path
import tempfile, zipfile, sys, stat
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from worker import unpack_zip
with tempfile.TemporaryDirectory() as tmp:
    base=Path(tmp)
    stage=base/'stage'
    stage.mkdir()
    source=stage/'file.zip'
    with zipfile.ZipFile(source,'w') as f:
        f.writestr('folder/sample.txt',b'hello')
    assert (unpack_zip(source,stage)/'folder/sample.txt').read_bytes()==b'hello'
    link=zipfile.ZipInfo('symlink')
    link.external_attr=(stat.S_IFLNK|0o777)<<16
    for unsafe in ['../escape','/absolute','..\\path',link]:
        with zipfile.ZipFile(source,'w') as f:
            f.writestr(unsafe,b'bad')
        try:
            unpack_zip(source,stage)
            raise AssertionError('Accepted unsafe entry')
        except ValueError:
            pass
print('Archive extraction and path guard checks passed')
