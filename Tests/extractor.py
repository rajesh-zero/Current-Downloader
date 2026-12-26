import hashlib,sys,json,tempfile
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import worker
with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    version="2099.1.1"
    with ZipFile(root/"fixture.whl","w") as z:
        z.writestr("yt_dlp/__init__.py","")
        z.writestr("yt_dlp/version.py","__version__='2099.01.01'")
    data=(root/"fixture.whl").read_bytes()
    digest=hashlib.sha256(data).hexdigest()
    pkg=dict(filename=f"yt_dlp-{version}-py3-none-any.whl",url="https://files.pythonhosted.org/test",digests={"sha256":digest})
    with patch("requests.get") as get:
        response=get.return_value.__enter__.return_value
        response.json.return_value=dict(info=dict(version=version),urls=[pkg])
        response.iter_content.return_value=[data+b"bad"]
        try:
            worker.update_engine(root)
            raise AssertionError()
        except ValueError as e:
            assert "digest" in str(e)
        assert not (root/"active.json").exists()
        response.iter_content.return_value=[data]
        assert worker.update_engine(root)==version
    worker.use_engine(root)
    assert sys.path.pop(0)==str(root/(digest+".whl"))
    (root/(digest+".whl")).write_bytes(b"invalid")
    worker.use_engine(root)
    assert not sys.path[0].endswith(".whl")
print("Media engine staging, verification, activation and damage fallback passed")
