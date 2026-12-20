"""Opt-in Ubuntu mirror recovery check. Stop after one verified piece."""
import sys
import tempfile
import time
from pathlib import Path

import libtorrent as lt
import requests

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import worker

class PieceReceived(Exception):
    pass

class MirrorOnly:
    def __init__(self):
        self.client = lt.session(dict(enable_dht=False, enable_lsd=False,
                                      enable_upnp=False, enable_natpmp=False))

    def add_torrent(self, params):
        params.flags |= lt.torrent_flags.override_trackers | lt.torrent_flags.override_web_seeds
        self.handle = self.client.add_torrent(params)
        return self.handle

with tempfile.TemporaryDirectory() as folder:
    source = Path(folder) / 'test.torrent'
    response = requests.get('https://releases.ubuntu.com/26.04/ubuntu-26.04.1-desktop-amd64.iso.torrent', timeout=15)
    response.raise_for_status()
    source.write_bytes(response.content)
    session = MirrorOnly()
    start = time.monotonic()
    seen = set()

    def report(**event):
        status = event['torrentStatus']
        if status not in seen:
            print(status, flush=True)
            seen.add(status)
        if session.handle.status().num_pieces:
            assert 'Trying Ubuntu mirror' in seen
            raise PieceReceived
        if time.monotonic() - start > 80:
            raise TimeoutError(event)

    worker.emit = report
    try:
        worker.torrent(dict(url=str(source), limitKiB=512), Path(folder), session)
    except PieceReceived:
        print('PASS Ubuntu mirror delivered a verified piece')
    finally:
        session.client.pause()
        del session
