"""Download only one file of a private two-file torrent over loopback."""
import json, os, signal, subprocess, sys, tempfile, threading, time
from pathlib import Path
import libtorrent as lt
root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root))
from worker import connected_peers, torrent, piece_map, piece_counts, seed_complete
def piece_cells(states):
    counts = piece_counts(states)
    assert len(counts) % 4 == 0
    for i in range(0,len(counts),4):
        yield dict(zip(("verified","available","missing","downloading"), counts[i:i+4]))

assert seed_complete(1,500,1000,.5) and not seed_complete(1,499,1000,.5)
assert seed_complete(0,0,1000,.5) and not seed_complete(2,500,1000,0)
assert piece_map([True,False,False],[0,1,0]) == bytes([2,1,0])
assert list(piece_cells(b"")) == []
for count in (1, 500, 1000, 1001, 10000, 100003):
    pieces = piece_map([i % 25 == 0 for i in range(count)], [70]*count)
    cells = list(piece_cells(pieces))
    assert len(cells) == min(count, 1000)
    assert sum(c["verified"] for c in cells) == (count+24)//25
    assert sum(sum(c.values()) for c in cells) == count
    assert len({sum(c.values()) for c in cells}) <= 2
    assert len(pieces) == count
    assert pieces.count(2) == (count+24)//25
    assert all(value == (2 if i % 25 == 0 else 1) for i,value in enumerate(pieces))
assert list(piece_cells(bytes([2,1,0,1])*1000)) == [dict(verified=1,available=2,missing=1,downloading=0)]*1000
assert piece_map([False,True,False],[]) == bytes([0,2,0])

requests = [dict(piece_index=i, blocks=[dict(state=s)]) for i,s in enumerate([1,1,2,3,0,1])]
states = piece_map([True,False,False,False,False],[1,1,1,0,0],requests)
assert states == bytes([2,3,1,0,0])
assert list(piece_cells(states*1000)) == [dict(verified=1,available=1,missing=2,downloading=1)]*1000

from types import SimpleNamespace
def peer(index, flags=0):
    return SimpleNamespace(ip=("2001:db8::1", 5000+index), flags=flags,
                           connection_type=lt.peer_info.standard_bittorrent,
                           payload_down_speed=index,payload_up_speed=1,progress_ppm=750000)
rows = connected_peers([peer(i) for i in range(100)] + [peer(101,lt.peer_info.connecting),peer(102,lt.peer_info.handshake)])
assert len(rows) == 100 and rows[0] == dict(ip="2001:db8::1",port=5099,down=99,up=1,percent=75)

def session():
    return lt.session({'listen_interfaces':'127.0.0.1:0', 'enable_dht':False,
                       'enable_lsd':False,'enable_upnp':False,'enable_natpmp':False})

with tempfile.TemporaryDirectory() as tmp:
    os.chdir(tmp)
    Path('album').mkdir()
    for name in ['a', 'b']:
        Path('album',name).write_bytes(os.urandom(700001))
    fs = lt.file_storage()
    lt.add_files(fs,'album')
    spec = lt.create_torrent(fs)
    spec.set_priv(True)
    lt.set_piece_hashes(spec,'.')
    source = Path(tmp)/'album.torrent'
    source.write_bytes(lt.bencode(spec.generate()))
    reply = subprocess.check_output([sys.executable,root/'worker.py'],
        input=json.dumps(dict(action='torrent',url=str(source))),text=True)
    meta = json.loads(reply)
    print(meta)
    assert len(meta['files']) == 2
    chosen = next(e for e in meta['files'] if e['name'].endswith('/b'))
    client, seed = session(),session()
    params = lt.add_torrent_params()
    params.ti = lt.torrent_info(str(source))
    params.save_path = tmp
    seed_handle = seed.add_torrent(params)
    for _ in range(150):
        if seed_handle.status().is_seeding: break
        time.sleep(.03)
    assert seed_handle.status().is_seeding, (seed_handle.status().errc.message(),seed_handle.status().progress)
    def connect():
        for _ in range(40):
            time.sleep(.4)
            handles = client.get_torrents()
            if handles:
                try:
                    if handles[0].status().num_peers:
                        return
                    handles[0].connect_peer(('127.0.0.1',seed.listen_port()))
                except RuntimeError:
                    if handles[0].is_valid():
                        raise
                    return  # The worker removed the completed transfer.
    threading.Thread(target=connect,daemon=True).start()
    stage = Path(tmp)/'staging'
    stage.mkdir()
    (stage/'export/album').mkdir(parents=True)
    (stage/'export/album/a').write_text('stale export')
    job = dict(url=str(source), fingerprint=meta['fingerprint'], selectedFiles=[chosen['id']],
               highPriorityFiles=[chosen["id"]], sequential=True, uploadKiB=32, limitKiB=1024)
    signal.alarm(25)
    from unittest.mock import patch
    import worker
    seen = []
    grids = []
    file_bytes = []
    def observe(**event):
        seen.extend(event.get("peerRates",[]))
        if "torrentEntries" in event:
            assert event["torrentEntries"] == [chosen]
        if "fileDone" in event:
            assert len(event["fileDone"]) == 1
            file_bytes.extend(event["fileDone"])
        if "pieceCounts" in event:
            grids.append(event["pieceCounts"])
    job["limitKiB"] = 256
    with patch.object(worker,"emit",observe):
        result, name = torrent(job,stage,client)
    assert file_bytes and max(file_bytes)<=chosen["size"]
    assert grids and all(len(grid) % 4 == 0 and sum(grid) > 0 for grid in grids)
    assert any(row["ip"] == "127.0.0.1" and row["port"] == seed.listen_port() for row in seen), seen
    print("Live peer IP and port match the local seeder")
    signal.alarm(0)
    assert list(result.iterdir()) == [result/'b']
    assert (result/'b').read_bytes() == Path('album/b').read_bytes()
    print('Torrent selection passed')
from worker import add_trackers
from unittest.mock import Mock
handle, info = Mock(), Mock()
info.priv.return_value = True
try:
    add_trackers(handle,info,['https://example.org/tracker'])
    raise AssertionError('Private tracker leak')
except ValueError:
    handle.add_tracker.assert_not_called()
info.priv.return_value = False
add_trackers(handle,info,['https://example.org/tracker']*2)
handle.add_tracker.assert_called_once()
handle.force_reannounce.assert_called_once()
print('Tracker privacy and deduplication passed')
from worker import playable_prefix, preview_ranges
info = Mock()
info.files.return_value.file_offset.return_value=0
info.piece_length.return_value=524288
video = [dict(name='sample.mp4',size=3000000,id=0)]
candidates = preview_ranges(info,video)
assert playable_prefix(candidates,[]) is None
assert playable_prefix(candidates,[True,False,True]) is None
assert playable_prefix(candidates,[True,True,False]) == 'sample.mp4'
info.files.return_value.file_offset.assert_called_once()
assert preview_ranges(info,[dict(name="notes.txt",size=100,id=1)]) == []
assert playable_prefix([(1,2,"one"),(3,3,"two")], [True,False,True,True]) == "two"
