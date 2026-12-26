import sys
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import worker,requests

page="https://site.test/source"
old="https://cdn.test/file.zip?expired"
new="https://cdn.test/file.zip?sig=1&x=2"
with patch("requests.get") as get:
    response=get.return_value.__enter__.return_value
    response.status_code=200
    response.headers={"Content-Type":"text/html"}
    def html(*links):
        response.iter_content.return_value=[(''.join(f'<a href="{a}"></a>' for a in links)).encode()]
    html(old,new,new)
    assert worker.renewed_link(page,old)==new
    html(new,new+"3")
    assert worker.renewed_link(page,old) is None
    html("https://other.test/file.zip?new","https://cdn.test/other?sig")
    assert worker.renewed_link(page,old) is None
    html(new)
    error=requests.HTTPError(response=requests.Response())
    error.response.status_code=403
    with patch("worker.direct_attempt",side_effect=[error,"saved"]) as attempt, patch("worker.emit"):
        job={"url":old,"refreshPage":page}
        assert worker.direct(job,None)=="saved" and job["url"]==new and attempt.call_count==2
print("Opt-in signed URL refresh and ambiguous source rejection passed")
