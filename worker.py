"""One process per transfer. Read one JSON job, emit newline-delimited events."""
import concurrent.futures as futures
from collections import deque
import ctypes
import errno
import functools
import json
import os
from pathlib import Path
import re
import subprocess
import signal
import shutil
import hashlib
import sys
import threading
import time
from urllib.parse import unquote, urlsplit, parse_qs

lock = threading.Lock()
last = 0


class SharedRate:
    """Reserve bytes on one clock across a worker's threads, refreshing live settings."""
    def __init__(self, job):
        self.file = os.environ.get('CURRENT_SHARE')
        self.ceiling = job.get('limitKiB', 0) * 1024
        self.share = 0
        self.refresh = self.deadline = 0
        self.guard = threading.Lock()

    def rate(self):
        now = time.monotonic()
        if self.file and now >= self.refresh:
            try:
                self.share = max(0, int(Path(self.file).read_text()))
            except (OSError, ValueError):
                pass
            self.refresh = now + .2
        return min(self.ceiling, self.share) if self.ceiling and self.share else self.ceiling or self.share

    def consume(self, count):
        if not self.file or count <= 0:
            return
        with self.guard:
            now = time.monotonic()
            rate = self.rate()
            if not self.share or not rate:
                self.deadline = now
                return
            self.deadline = max(now, self.deadline) + count / rate
            due = self.deadline
        while (remaining := due - time.monotonic()) > 0:
            time.sleep(min(.25, remaining))
            with self.guard:
                if self.rate() != rate:
                    self.deadline = time.monotonic()
                    break


class SpaceGuard:
    reserve = 64 * 1024**2

    def __init__(self, folder):
        self.folder = folder
        self.next_check = 0
        self.lock = threading.Lock()
        self.ledger = os.environ.get("CURRENT_RESERVATIONS")

    def reserve_space(self, needed):
        if not self.ledger:
            return self.ensure_free(needed)
        import sqlite3
        from contextlib import closing
        # One transfer per worker. SQLite serializes admission across folders on
        # the same volume. A dead process cannot retain a reservation.
        device = os.stat(self.folder).st_dev
        pid = os.getpid()
        with closing(sqlite3.connect(self.ledger, timeout=5)) as db, db:
            db.execute("BEGIN IMMEDIATE")
            db.execute("CREATE TABLE IF NOT EXISTS space(pid INTEGER PRIMARY KEY, device INTEGER, remaining INTEGER)")
            reserved = 0
            for other, amount in db.execute("SELECT pid,remaining FROM space WHERE device=? AND pid!=?",(device,pid)).fetchall():
                try:
                    os.kill(other,0)
                except ProcessLookupError:
                    db.execute("DELETE FROM space WHERE pid=?",(other,))
                except PermissionError:
                    reserved += amount
                else:
                    reserved += amount
            self.ensure_free(needed + reserved)
            db.execute("INSERT OR REPLACE INTO space VALUES(?,?,?)",(pid,device,needed))

    def ensure_free(self, needed):
        if shutil.disk_usage(self.folder).free < self.reserve + needed:
            raise OSError(errno.ENOSPC, 'Free up disk space and resume the download.')

    def check(self, needed=0, force=False):
        now = time.monotonic()
        if not force and now < self.next_check:
            return
        with self.lock:
            if force or now >= self.next_check:
                self.reserve_space(max(0,int(needed)))
                self.next_check = now + .5


def emit(**event):
    print(json.dumps(event, separators=(',', ':')), flush=True)


def progress(done, total, speed):
    global last
    with lock:
        now = time.monotonic()
        if now - last > .3:
            emit(done=int(done), total=int(total), speed=int(speed or 0))
            last = now


def is_page(response):
    mime = response.headers.get('Content-Type', '').partition(';')[0].strip().lower()
    return mime in ('text/html', 'application/xhtml+xml')


def detect_media(url):
    import requests
    parsed = urlsplit(url)
    suffix = Path(unquote(parsed.path)).suffix.lower()
    if suffix in ('.m3u8', '.mpd'):
        return True
    if suffix in ('.mp4', '.mkv', '.webm', '.mov', '.m4v', '.mp3', '.wav', '.flac',
                  '.ogg', '.m4a', '.opus', '.avi', '.aac', '.wmv', '.flv'):
        return False
    if parse_qs(parsed.query).get('response-content-disposition', [''])[0].lower().startswith('attachment'):
        return False
    try:
        # Follow redirects and check headers without buffering a large download.
        with requests.get(url, stream=True, timeout=6) as response:
            mime = response.headers.get('Content-Type', '').partition(';')[0].strip().lower()
            if response.headers.get('Content-Disposition', '').lower().startswith('attachment'):
                return False
            return response.ok and (is_page(response)
                                    or mime in ('application/vnd.apple.mpegurl',
                                                'application/x-mpegurl', 'application/dash+xml'))
    except requests.RequestException:
        return False


class MediaPage(Exception):
    pass


def file_name(value):
    cleaned = re.sub(r'[/\\:\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]', '_', value).strip('. ') or 'Download'
    if len(cleaned.encode()) <= 220:
        return cleaned
    suffix = Path(cleaned).suffix
    if len(suffix.encode()) > 32:
        suffix = ''
    stem = cleaned.removesuffix(suffix).encode()[:220-len(suffix.encode())].decode(errors='ignore')
    return (stem.rstrip('. ') or 'Download') + suffix


def output_name(job, original):
    requested = job.get('saveName')
    if job.get('kind') == 'Torrent':
        return original
    if not requested and job.get('namingPattern'):
        parts = {'name':Path(original).stem, 'date':time.strftime('%Y-%m-%d'),
                 'host':urlsplit(job.get('url','')).hostname or 'local', 'type':job.get('kind','File')}
        requested = re.sub(r'\{(name|date|host|type)\}', lambda m:parts[m[1]], job['namingPattern'][:180])
    if not requested:
        return original
    suffix = Path(original).suffix
    if suffix.lower() in ('.gz', '.xz', '.bz2', '.zst') and original.lower().endswith('.tar' + suffix.lower()):
        suffix = '.tar' + suffix
    stem = re.sub(r'[/\\:\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]', ' ', requested)
    stem = ' '.join(stem.split()).strip('. ')
    if not stem:
        return original
    if suffix and stem.lower().endswith(suffix.lower()):
        stem = stem[:-len(suffix)]
    elif job.get('kind') == 'Media':
        stem = re.sub(r'(?i)\.(mp4|mov|webm|mkv|m4v|mp3|m4a|wav|opus|flac|ogg|aac)$', '', stem)
    if not suffix:
        stem = stem.replace('.', '_')
    budget = 220 - len(suffix.encode())
    if budget < 1:
        return original
    stem = stem.encode()[:budget].decode(errors='ignore').strip('. ')
    return stem + suffix if stem else original


class NativeResponse:
    """Bridge a single HTTPS response without putting signed URLs in argv."""
    def __init__(self, executable, url, headers):
        import requests
        self.proc = subprocess.Popen([executable], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            self.proc.stdin.write(json.dumps(dict(url=url, headers=headers)).encode())
            self.proc.stdin.close()
            reply = json.loads(self.proc.stdout.readline(128 * 1024))
            self.status_code = reply['status']
            self.headers = requests.structures.CaseInsensitiveDict(reply['headers'])
            self.ok = self.status_code < 400
        except Exception:
            self.close()
            raise requests.ConnectionError('Native HTTPS connection failed') from None

    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()

    def close(self):
        if self.proc.poll() is None:
            self.proc.terminate()
        self.proc.wait()
        for pipe in (self.proc.stdin, self.proc.stdout, self.proc.stderr):
            pipe.close()

    def raise_for_status(self):
        import requests
        if not self.ok:
            raise requests.HTTPError(f'HTTP {self.status_code}', response=self)

    def iter_content(self, length):
        import requests
        # Each range writer consumes its view before requesting the next chunk.
        buffer = memoryview(bytearray(length))
        while count := self.proc.stdout.readinto(buffer):
            yield buffer[:count]
        if self.proc.wait():
            raise requests.exceptions.ChunkedEncodingError('Interrupted HTTPS response')


class MirrorPool:
    """Sample each source first, then assign ranges by measured spare throughput."""
    def __init__(self, count):
        self.rates = [None] * count
        self.busy = [0] * count
        self.failed = set()
        self.lock = threading.Lock()

    def acquire(self, excluded):
        with self.lock:
            choices = [i for i in range(len(self.busy)) if i not in excluded and i not in self.failed]
            if not choices:
                return None
            def score(i):
                if self.rates[i] is None:
                    return float("inf") if not self.busy[i] else 0
                return self.rates[i] / (1 + self.busy[i])
            index = max(choices, key=score)
            self.busy[index] += 1
            return index

    def finish(self, index, count, elapsed, failed=False):
        with self.lock:
            self.busy[index] -= 1
            if failed:
                if index:
                    self.failed.add(index)
                else:
                    self.rates[index] = 0
            elif count:
                rate = count / max(.001, elapsed)
                previous = self.rates[index]
                self.rates[index] = .6 * rate + .4 * previous if previous else rate


def restore_ranges(record, tag, size):
    if not isinstance(record, list) or len(record) not in (2, 3):
        return None
    identity, offsets = record[:2]
    if not isinstance(identity, list) or len(identity) != 3 or identity[:2] != [tag, size]:
        return None
    n = identity[2]
    if type(n) is not int or not 1 <= n <= 304 or not isinstance(offsets, list) or len(offsets) != n:
        return None
    limits = record[2] if len(record) == 3 else [size*i//n for i in range(n+1)]
    if (not isinstance(limits, list) or len(limits) != n+1 or limits[0] != 0 or limits[-1] != size
            or any(type(v) is not int for v in limits + offsets)
            or any(a >= b or not a <= pos <= b for a,pos,b in zip(limits,offsets,limits[1:]))):
        return None
    return limits, offsets


def range_budget(maximum):
    path = os.environ.get("CURRENT_CONNECTIONS")
    if path:
        try:
            return max(1, min(maximum, int(Path(path).read_text())))
        except (ValueError, OSError):
            pass
    return maximum


def connection_target(current, maximum, rate, previous, limit, response_times):
    # A persistently slow origin can still benefit from parallelism. Back off
    # when latency rises sharply without a corresponding throughput gain.
    congested = (len(response_times) >= 4 and
                 min(response_times[-2:]) > max(.4, min(response_times[:-2]) * 3))
    if previous and (rate < previous * .65 or (congested and rate <= previous * 1.05)):
        return max(1, current - 1)
    if limit and rate >= limit * .9:
        return current
    return min(maximum, current + 1)


def renewed_link(page, original):
    """Find one unambiguous replacement on a user-approved HTTPS page."""
    import requests
    from html.parser import HTMLParser
    from urllib.parse import urljoin
    old = urlsplit(original)
    source = urlsplit(page)
    if (old.scheme != "https" or not old.query or source.scheme != "https" or
            not source.hostname or source.username is not None or old.username is not None):
        return None
    choices = set()

    class Links(HTMLParser):
        def handle_starttag(self, tag, attrs):
            if tag != "a":
                return
            href = dict(attrs).get("href")
            if not href:
                return
            candidate = urlsplit(urljoin(page, href))
            if (candidate.scheme == old.scheme and candidate.netloc == old.netloc and
                    candidate.path == old.path and candidate.query and candidate.query != old.query):
                choices.add(candidate._replace(fragment="").geturl())

    with requests.get(page,timeout=10,stream=True,allow_redirects=False) as response:
        if response.status_code != 200 or not is_page(response):
            return None
        parser = Links()
        remaining = 2**20
        for chunk in response.iter_content(65536):
            remaining -= len(chunk)
            if remaining < 0:
                return None
            parser.feed(chunk.decode("utf8","replace"))
        parser.close()
    return next(iter(choices)) if len(choices)==1 else None


def direct(job, stage):
    import requests
    try:
        return direct_attempt(job, stage)
    except requests.HTTPError as error:
        if not job.get("refreshPage") or error.response is None or error.response.status_code not in (401,403,410):
            raise
        emit(detail="Checking the original page for a fresh link…")
        try:
            fresh = renewed_link(job["refreshPage"], job["url"])
        except (ValueError, requests.RequestException):
            fresh = None
        if not fresh:
            raise ValueError("No matching fresh link found. Update the download link and retry.") from None
        job["url"] = fresh
        emit(refreshedURL=fresh)
        # Reprobe all validators. The existing range checks govern resume.
        return direct_attempt(job, stage)


def direct_attempt(job, stage):
    import requests
    with requests.Session() as session:
        return download_file(job, stage, session)


def download_file(job, stage, probe_session):
    import requests
    url = job['url']
    name = unquote(urlsplit(url).path.split('/')[-1])
    name = file_name(name)
    emit(name=name)
    headers = {'Accept-Encoding': 'identity'}
    bridge = os.environ.get('CURRENT_HTTP')
    def fetch(source, *, headers, timeout, stream=True, session=requests):
        if bridge and source.startswith('https://') and os.path.isfile(bridge):
            try:
                return NativeResponse(bridge, source, headers)
            except (OSError, requests.ConnectionError):
                emit(detail='Retrying with standard HTTPS')
        return session.get(source, headers=headers, timeout=timeout, stream=stream)

    part = stage / 'data.part'
    state = stage / 'ranges.json'
    limit = job.get('limitKiB', 0) * 1024
    shared = SharedRate(job)
    sample_lock = threading.Lock()
    samples = deque()
    space = SpaceGuard(stage)
    def track(done, total, transferred):
        space.check(total - done)
        if limit:
            delay = transferred / limit - (time.monotonic() - started)
            if delay > 0:
                time.sleep(delay)
        with sample_lock:
            now = time.monotonic()
            # A fast local transfer can deliver thousands of chunks per second.
            # Keep one sample per 50 ms bucket, still publishing every 300 ms.
            if not samples:
                samples.append((started, 0))
            elif transferred < samples[-1][1]:
                return
            elif now - samples[-1][0] < .05 and now - last <= .3:
                return
            while len(samples) > 1 and now - samples[1][0] > 3:
                samples.popleft()
            rate = (transferred - samples[0][1]) / max(.05, now - samples[0][0])
            samples.append((now, transferred))
            progress(done, total, rate)

    started = time.monotonic()
    def suggested_name(response):
        nonlocal name
        from email.message import Message
        header = Message()
        header['Content-Disposition'] = response.headers.get('Content-Disposition', '')
        suggested = header.get_filename()
        if suggested:
            name = file_name(suggested)
            emit(name=name)

    def single(r):
        nonlocal started
        r.raise_for_status()
        if r.status_code != 200:
            raise ValueError('Unexpected response for full file')
        if is_page(r):
            raise MediaPage()
        suggested_name(r)
        emit(detail='Single connection • restarts on retry',
             requestsInFlight=[dict(index=0,slot=1,host=urlsplit(url).hostname or '')])
        total = int(r.headers.get('Content-Length', 0)) if not r.headers.get('Content-Encoding') else 0
        state.unlink(missing_ok=True)
        started = time.monotonic()
        with part.open('wb') as f:
            space.check(total, force=True)
            position = 0
            for chunk in r.iter_content(128 * 1024):
                shared.consume(len(chunk))
                written = f.write(chunk)
                if written != len(chunk):
                    raise IOError('Incomplete disk write')
                position += written
                track(position, total, position)
            if total and f.tell() != total:
                raise requests.exceptions.ChunkedEncodingError('Incomplete file')
        emit(requestsInFlight=[])
        return part, name

    transient = (408, 429, 500, 502, 503, 504)
    recoverable = (requests.ConnectionError, requests.Timeout,
                   requests.exceptions.ChunkedEncodingError, requests.HTTPError)

    def backoff(error, attempt):
        delay = 2 ** attempt
        if error.response is not None:
            if error.response.status_code not in transient:
                raise error
            hint = error.response.headers.get('Retry-After', '')
            if hint.isdecimal():
                delay = max(delay, int(hint))
            elif hint:
                from email.utils import parsedate_to_datetime
                try:
                    delay = max(delay, parsedate_to_datetime(hint).timestamp() - time.time())
                except (ValueError, TypeError, OverflowError):
                    pass
        if attempt >= 3 or delay > 120 or isinstance(error, requests.exceptions.SSLError):
            raise error
        return delay

    for attempt in range(4):
        try:
            probe_session.cookies.clear()
            with fetch(url, session=probe_session, headers={**headers, 'Range': 'bytes=0-0'},
                              stream=True, timeout=20) as probe:
                if probe.status_code in transient or (job.get("refreshPage") and probe.status_code in (401,403,410)):
                    probe.raise_for_status()
                if probe.ok and is_page(probe):
                    raise MediaPage()
                if probe.status_code == 200:
                    return single(probe)
                suggested_name(probe)
                match = re.fullmatch(r'bytes 0-0/(\d+)', probe.headers.get('Content-Range', ''))
                tag = probe.headers.get('ETag', '')
                split = (probe.status_code == 206 and match and tag.startswith('"')
                         and probe.headers.get('Content-Encoding', 'identity') == 'identity')
                # Reading a bounded, identity-encoded probe returns its socket
                # to the pool. Never buffer a server's full response here.
                if split and isinstance(probe, requests.Response) and probe.headers.get("Content-Length") == "1":
                    next(probe.iter_content(1), None)
            if split:
                probe_session.cookies.clear()
                break
            with fetch(url, headers=headers, timeout=30, stream=True) as response:
                return single(response)
        except recoverable as exc:
            delay = backoff(exc, attempt)
            samples.clear()
            emit(detail=f'Reconnecting in {delay:.0f}s • attempt {attempt+1} of 3', speed=0, requestsInFlight=[])
            time.sleep(delay)

    size = int(match[1])
    origins = [(url, tag)]
    if job.get('mirrors'):
        if not re.fullmatch('[0-9A-Fa-f]{64}', job.get('checksum') or ''):
            raise ValueError('Mirrors require the expected SHA-256.')
        for alternate in dict.fromkeys(job['mirrors'][:4]):
            parsed = urlsplit(alternate)
            if alternate == url or parsed.scheme not in ('http','https') or not parsed.hostname or parsed.username is not None:
                continue
            try:
                with requests.get(alternate, headers={**headers, 'Range':'bytes=0-0'},
                                  stream=True, timeout=4, allow_redirects=False) as check:
                    validator = check.headers.get('ETag', '')
                    if (check.status_code == 206 and validator.startswith('"')
                            and check.headers.get('Content-Range') == f'bytes 0-0/{size}'
                            and check.headers.get('Content-Encoding','identity') == 'identity'):
                        origins.append((alternate, validator))
            except requests.RequestException:
                continue
        emit(detail=f'{len(origins)} verified range sources • SHA-256 required')
    existing = part.stat().st_blocks * 512 if part.exists() else 0
    space.check(size - existing, force=True)
    maximum = min(max(1, min(16, job.get('connections', 4))), max(1, size // (2 ** 20)))
    count = max(maximum, min(256, (size + 16777215) // 16777216))
    if job.get('mirrors'):
        tag += ':' + job['checksum'].lower()
    limits = [size * i // count for i in range(count + 1)]
    offsets = limits[:-1]
    if state.exists() and part.exists() and part.stat().st_size == size:
        try:
            saved = restore_ranges(json.loads(state.read_text()), tag, size)
            if saved:
                limits, offsets = saved
                count = len(offsets)
        except ValueError:
            pass  # An invalid checkpoint cannot authorize a resume.
    ends = limits[1:]
    starts = limits[:-1]
    baseline = sum(offsets) - sum(limits[:-1])
    transferred = 0
    last_saved = 0
    saved_at = time.monotonic()
    emit(detail=f'Up to {maximum} connections • resumable')
    with part.open('a+b') as f:
        f.truncate(size)
    checkpoint = threading.Lock()

    def save():
        temp = stage / 'ranges.tmp'
        # Keep out-of-order tail progress by saving the actual byte boundaries.
        order = sorted(range(len(starts)), key=starts.__getitem__)
        record = [[tag, size, len(order)], [offsets[i] for i in order],
                  [starts[i] for i in order] + [size]]
        temp.write_text(json.dumps(record))
        temp.replace(state)

    save()

    started = time.monotonic()
    stopping = threading.Event()
    throttled = threading.Event()
    response_times = deque(maxlen=12)
    local = threading.local()

    last_map = 0
    active_ranges = {}
    slots = iter(range(1,maximum+1))

    def report_ranges(now, force=False):
        # Called under checkpoint. Measure only new bytes for this attempt.
        nonlocal last_map
        if not force and now - last_map < .45:
            return
        last_map = now
        requests = []
        for k,(slot,host,previous,when) in sorted(active_ranges.items()):
            rate = int((offsets[k]-previous)/max(.05,now-when))
            requests.append(dict(index=k,slot=slot,host=host,speed=rate))
            active_ranges[k] = slot,host,offsets[k],now
        emit(requestsInFlight=requests,
             segmentMap=[[start, current, end] for start, current, end in zip(starts, offsets, ends)],
             total=size)

    def segment(i, origin):
        with checkpoint:
            if not hasattr(local,'slot'):
                local.slot = next(slots)
                # Only the first worker owns the warm session. All other
                # threads keep independent sessions as before.
                if local.slot == 1:
                    local.session = probe_session
            host = urlsplit(origins[origin][0]).hostname or ''
            active_ranges[i] = local.slot,host,offsets[i],time.monotonic()
        try:
            return transfer_range(i, origin)
        finally:
            with checkpoint:
                active_ranges.pop(i, None)

    def transfer_range(i, origin):
        source, validator = origins[origin]
        nonlocal transferred, last_saved, saved_at
        lo, end = offsets[i], ends[i]
        if lo == end:
            return
        h = {**headers, 'Range': f'bytes={lo}-{end-1}', 'If-Range': validator}
        if not hasattr(local, 'session'):
            local.session = requests.Session()
        sent = time.monotonic()
        with fetch(source, session=local.session, headers=h, timeout=30, stream=True) as r, part.open('r+b', buffering=0) as f:
            if r.status_code in transient:
                throttled.set()
                r.raise_for_status()
            if (r.status_code != 206 or r.headers.get('Content-Range') != f'bytes {lo}-{end-1}/{size}'
                    or r.headers.get('ETag') != validator or r.headers.get('Content-Encoding','identity') != 'identity'):
                raise ValueError('File changed or server returned an invalid range. Retry the download.')
            with checkpoint:
                response_times.append(time.monotonic() - sent)
            f.seek(lo)
            position = lo
            for data in r.iter_content(256 * 1024):
                if stopping.is_set():
                    return
                with checkpoint:
                    boundary = ends[i]
                if position + len(data) > end:
                    raise IOError('Invalid segment length')
                if position + len(data) > boundary:
                    data = data[:boundary-position]
                shared.consume(len(data))
                if data and f.write(data) != len(data):
                    raise IOError('Incomplete disk write')
                position += len(data)
                with checkpoint:
                    offsets[i] = position
                    transferred += len(data)
                    received = transferred
                    now = time.monotonic()
                    report_ranges(now)
                    # Save the first chunk, completed ranges and bounded intermediate progress.
                    if not last_saved or offsets[i] == ends[i] or received - last_saved >= 8*1024*1024 or now-saved_at >= .4:
                        save()
                        saved_at, last_saved = now, received
                track(baseline + received, size, received)
                if position == ends[i]:
                    return
            if f.tell() != ends[i]:
                raise requests.exceptions.ChunkedEncodingError('Incomplete segment')

    pool_stats = MirrorPool(len(origins))

    def retry(i):
        for attempt in range(4):
            tried = set()
            while True:
                source = pool_stats.acquire(tried)
                if source is None:
                    break
                tried.add(source)
                before, began = offsets[i], time.monotonic()
                try:
                    segment(i, source)
                except (requests.RequestException, ValueError) as exc:
                    pool_stats.finish(source, 0, 0, failed=True)
                    if source == 0:
                        original_error = exc
                    else:
                        emit(detail='Mirror unavailable • trying another source')
                    continue
                pool_stats.finish(source, offsets[i]-before, time.monotonic()-began)
                return
            if not isinstance(original_error, recoverable):
                raise original_error
            delay = backoff(original_error, attempt)
            emit(detail=f'Reconnecting segment {i+1} • attempt {attempt+1} of 3')
            if stopping.wait(delay):
                return

    # Keep the byte boundaries stable on disk even when the worker count changes.
    pending = deque(i for i in range(count) if offsets[i] < limits[i+1])
    def divide_tail():
        # Run only once all original ranges have been assigned. Leave room
        # for an in-flight chunk at the old writer and limit extra requests.
        with checkpoint:
            if len(ends) >= min(304, count + maximum * 3):
                return None
            i = max(range(len(ends)), key=lambda j: ends[j] - offsets[j])
            remaining = ends[i] - offsets[i]
            if remaining < 4 * 1024 * 1024 or offsets[i] == starts[i]:
                return None
            mid = offsets[i] + remaining // 2
            ends.append(ends[i])
            ends[i] = mid
            starts.append(mid)
            offsets.append(mid)
            return len(ends) - 1

    capacity = min(maximum, 2 if limit else max(1, min(16, job.get("startConnections", 4))))
    emit(detail=f'{capacity} target connections • resumable')
    last_sample, last_done, previous_rate = started, baseline, 0
    with futures.ThreadPoolExecutor(maximum) as pool:
        live = set()
        try:
            refresh_budget = 0
            while pending or live:
                now = time.monotonic()
                if now >= refresh_budget:
                    budget = range_budget(maximum)
                    refresh_budget = now + .5
                target = min(capacity, budget)
                while pending and len(live) < target:
                    live.add(pool.submit(retry, pending.popleft()))
                if live and not pending and len(live) < target and not limit and not throttled.is_set():
                    extra = divide_tail()
                    if extra is not None:
                        emit(detail='Sharing an unfinished range • resumable')
                        live.add(pool.submit(retry, extra))
                completed, live = futures.wait(live, timeout=.5, return_when=futures.FIRST_COMPLETED)
                for finished in completed:
                    finished.result()
                now = time.monotonic()
                with checkpoint:
                    report_ranges(now)
                if throttled.is_set():
                    capacity = max(1, capacity // 2)
                    throttled.clear()
                    previous_rate = 0
                    emit(detail=f'Server busy • limiting new work to {capacity} connections', suggestedConnections=capacity)
                elif now - last_sample >= .75 and pending:
                    with checkpoint:
                        done = baseline + transferred
                    rate = (done - last_done) / (now - last_sample)
                    with checkpoint:
                        timings = list(response_times)
                    capacity = connection_target(capacity, maximum, rate, previous_rate, limit, timings)
                    last_sample, last_done, previous_rate = now, done, rate
                    emit(detail=f'{min(capacity,budget)} target connections • resumable', suggestedConnections=capacity if not limit and budget == maximum else None)
        finally:
            stopping.set()
    with checkpoint:
        report_ranges(time.monotonic(), force=True)
    if offsets != ends or baseline + transferred != size:
        raise IOError('Range verification failed')
    state.unlink()
    return part, name


@functools.lru_cache(maxsize=1)
def media_rules():
    return json.loads(Path(__file__).with_name('media-rules.json').read_text(encoding='utf-8'))


def media_rule(url):
    if not url:
        return {}
    page = urlsplit(url)
    host = (page.hostname or '').rstrip('.')
    query = parse_qs(page.query, keep_blank_values=True)
    for rule in media_rules():
        domain = rule.get('host')
        if domain and host != domain and not host.endswith('.' + domain):
            continue
        if 'path' in rule and page.path != rule['path']:
            continue
        if 'query' in rule and not query.get(rule['query'], [''])[0]:
            continue
        return rule
    return {}


def media_options(url=''):
    options = dict(quiet=True, noprogress=True, noplaylist=True, playlistend=1,
                js_runtimes={'node': {}, 'deno': {}}, socket_timeout=25,
                color={'stdout': 'never', 'stderr': 'never'})
    if media_rule(url).get('preferDirect'):
        # Prefer a direct HTTP file over signed segments at equal resolution.
        options['format_sort'] = ['res', 'proto']
    return options


def inspect_playlist(url):
    import yt_dlp
    options = media_options()
    options.update(noplaylist=False, playlistend=201, extract_flat='in_playlist', ignoreerrors=True)
    with yt_dlp.YoutubeDL(options) as ydl:
        data = ydl.extract_info(url, download=False)
        if not data or 'entries' not in data:
            raise ValueError('This link did not return a playlist.')
        entries = list(data['entries'])
        links = []
        titles = {}
        for entry in entries[:200]:
            if not entry:
                continue
            candidates = [entry.get(key) for key in ('webpage_url', 'url', 'original_url')]
            candidates.extend(f.get('url') for f in reversed(entry.get('formats') or []))
            for link in candidates:
                if link != url and link != data.get('webpage_url') and isinstance(link, str) and link.startswith(('https://', 'http://')):
                    links.append(link)
                    titles[link] = (entry.get("title") or urlsplit(link).path.split("/")[-1] or "Untitled")[:300]
                    break
        if not links:
            raise ValueError('No playable links found.')
        emit(links=list(dict.fromkeys(links)), titles=titles, truncated=len(entries) > 200)


def social_site(url):
    u = urlsplit(url)
    if u.scheme != 'https' or u.username is not None or u.password is not None or u.port not in (443, None):
        return None
    if u.hostname in ('facebook.com', 'www.facebook.com', 'm.facebook.com', 'web.facebook.com', 'fb.watch', 'www.fb.watch'):
        return 'facebook.com'
    if u.hostname in ('instagram.com', 'www.instagram.com', 'm.instagram.com'):
        return 'instagram.com'
    return None


def social_source(job):
    url = job['url']
    site = social_site(url)
    video = job.get('visibleVideo')
    if video:
        u = urlsplit(video)
        domains = ('.fbcdn.net', '.cdninstagram.com') if site == 'instagram.com' else ('.fbcdn.net',)
        if (not site or u.scheme != 'https' or u.username is not None or u.password is not None
                or u.port not in (443, None) or not (u.hostname or '').endswith(domains)):
            raise ValueError('Invalid player source')
        return video
    if site:
        u = urlsplit(url)
        if site == 'facebook.com' and u.path.startswith('/stories/'):
            raise ValueError('Open Facebook, play this Story and choose Use Playing Video.')
        if site == 'instagram.com' and u.hostname == 'm.instagram.com':
            url = u._replace(netloc='www.instagram.com').geturl()
        if site == 'facebook.com':
            match = re.fullmatch(r'/(?:reels?|videos)/(\d+)/?', u.path)
            if match:
                return 'https://www.facebook.com/watch/?v=' + match[1] if 'videos' in u.path else 'https://www.facebook.com/reel/' + match[1]
    return url


def load_session(ydl, job):
    # Scope to the service of this explicitly selected HTTPS page, never send a raw Cookie header.
    from http.cookiejar import Cookie
    site = social_site(job['url'])
    if not site or job.get('visibleVideo'):
        return
    for entry in job.get('siteCookies', []):
        domain = entry['domain'].lower()
        if domain not in {site, '.' + site, 'www.' + site, 'm.' + site}:
            continue
        expires = int(entry['expires']) if entry.get('expires') else None
        if expires and expires <= time.time():
            continue
        ydl.cookiejar.set_cookie(Cookie(0, entry['name'], entry['value'], None, False,
            domain, domain.startswith('.'), domain.startswith('.'), entry['path'], True,
            True, expires, True, None, None, {}))


def social_format(quality):
    if quality.startswith('height:'):
        bound = f'[height={int(quality.split(":")[1])}]'
    elif quality.isdecimal():
        bound = f'[height<={int(quality)}]'
    else:
        bound = ''
    return f'bv{bound}+ba/b{bound}/bv{bound}'


def verify_social_video(file, allow_silent=False):
    streams = json.loads(subprocess.check_output([
        'ffprobe', '-v', 'error', '-show_entries', 'stream=codec_type', '-of', 'json', str(file)]))
    types = {stream['codec_type'] for stream in streams['streams']}
    if 'video' not in types:
        raise ValueError('No video track was provided.')
    if 'audio' not in types and not allow_silent:
        raise ValueError('No audio track was supplied. Right-click → Open in Media and try Use Page or allow video without audio.')


def stream_choices(formats):
    streams = {}
    for f in reversed(formats):
        key = str(f.get('format_id') or '')
        if not re.fullmatch(r'[a-zA-Z0-9_.-]{1,120}', key) or f.get('has_drm'):
            continue
        audio = f.get('vcodec') == 'none'
        if audio and f.get('acodec') in ('none', None):
            continue
        if not audio and not f.get('height'):
            continue
        parts = []
        if audio:
            if f.get('language'):
                parts.append(f['language'])
        else:
            parts.append(f"{int(f['height'])}p")
            if f.get('fps'):
                parts.append(f"{round(f['fps'])} fps")
        codec = f.get('acodec' if audio else 'vcodec')
        if codec:
            prefix = codec.split('.')[0]
            parts.append({'avc1':'H.264','av01':'AV1','hev1':'HEVC','hvc1':'HEVC','mp4a':'AAC'}.get(prefix, prefix.upper()))
        rate = f.get('abr' if audio else 'tbr')
        if rate:
            parts.append(f'{round(rate)} kb/s')
        size = f.get('filesize') or f.get('filesize_approx')
        if size:
            parts.append(('' if f.get('filesize') else '≈') + f'{size/1e6:.1f} MB')
        combined = not audio and f.get('acodec') != 'none'
        if combined:
            parts.append('with audio' if f.get('acodec') else 'combined')
        streams[key] = dict(id=key,label=' · '.join(parts),audioOnly=audio,combined=combined)
    return list(streams.values())


def selected_format(job):
    quality = job['quality']
    audio = job.get('audioStream')
    video = quality.removeprefix('stream:') if quality.startswith('stream:') else None
    for key in (audio, video):
        if key is not None and not re.fullmatch(r'[a-zA-Z0-9_.-]{1,120}', key):
            raise ValueError('Invalid stream selection')
    sound = f'ba[format_id={audio}]' if audio else 'ba'
    if video:
        # A combined stream already carries sound. A video-only stream needs a partner.
        v = f'bv[format_id={video}]'
        if audio:
            return f'{v}+{sound}'
        return f'{v}+ba/b[format_id={video}]/{v}'
    if quality in ('Best',) or quality.startswith('height:') or quality.isdecimal():
        if not audio:
            return social_format(quality)
        bound = '' if quality == 'Best' else (f'[height={int(quality[7:])}]' if quality.startswith('height:') else f'[height<={int(quality)}]')
        return f'bv{bound}+{sound}'
    return sound if audio else 'ba/b'


def inspect_media(url, job=None):
    import yt_dlp
    with yt_dlp.YoutubeDL(media_options(url)) as ydl:
        if job:
            load_session(ydl, job)
        item = ydl.extract_info(url, download=False)
        while item and 'entries' in item:
            item = next(iter(item['entries'] or []), None)
        if not item:
            raise ValueError('No playable media found on this page.')
        formats = [f for f in item.get('formats') or [item] if not f.get('has_drm')]
        heights = {int(f['height']) for f in formats if f.get('height') and f.get('vcodec') != 'none'}
        thumb = item.get('thumbnail') or ''
        parsed = urlsplit(thumb)
        if parsed.scheme != 'https' or parsed.username is not None or not parsed.hostname:
            thumb = None
        chosen = item.get('requested_formats') or [item]
        sizes = [f.get('filesize') or f.get('filesize_approx') for f in chosen]
        estimated = int(sum(sizes)) if all(sizes) else None
        emit(thumbnail=thumb, estimatedBytes=estimated, title=item.get('title') or 'Untitled', duration=item.get('duration_string'),
             creator=item.get('uploader') or item.get('channel'), heights=sorted(heights, reverse=True),
             subtitles=sorted(k for k,tracks in (item.get('subtitles') or {}).items()
                              if tracks and re.fullmatch(r'[a-zA-Z0-9_-]{1,32}', k) and k != 'live_chat'),
             streams=stream_choices(formats), audio=any(f.get('acodec') != 'none' for f in formats))


def save_video(source, target, subtitle=None, profile=None, trim=None):
    if trim is not None:
        start, end = trim
        if not (target == 'mp4' and 0 <= start < end <= 604800):
            raise ValueError('Invalid MP4 clip interval')
        profile = 'compact' if profile == 'compact' else 'apple'
    apple = target == 'mp4' and profile in ('apple', 'compact')
    if apple:
        info = json.loads(subprocess.check_output(['ffprobe','-v','error','-show_streams','-of','json',str(source)]))
        video = next((t for t in info['streams'] if t['codec_type']=='video' and not t.get('disposition',{}).get('attached_pic')), None)
        if not video:
            if trim:
                raise ValueError('Trimming requires a video track.')
            return source
        if trim and start >= float(video.get('duration') or 1e10):
            raise ValueError('Clip starts after the end of the video.')
        convert = trim is not None or profile == 'compact' or video.get('codec_name') != 'h264' or video.get('pix_fmt') != 'yuv420p'
        audio = any(t['codec_type']=='audio' and t.get('codec_name') != 'aac' for t in info['streams'])
        if not convert and not audio and source.suffix.lower()=='.mp4' and not subtitle:
            return source
    if target not in ('mp4', 'mkv') or (not apple and not subtitle and source.suffix.lower() == '.' + target):
        return source
    probe = subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', 'V:0', '-show_entries',
        'stream=index', '-of', 'csv=p=0', str(source)])
    if not probe.strip():
        return source  # An audio page selected with Best has no video.
    output = source.with_suffix('.' + target)
    temp = source.parent / ('.converting.' + target)
    command = ['ffmpeg', '-nostdin', '-loglevel', 'error', '-y', '-i', str(source)]
    tracks = subtitle or {}
    for track in tracks.values():
        command += ['-i', str(track)]
    if trim:
        command += ['-ss', str(start), '-t', str(end-start)]
    command += ['-map', '0:V:0', '-map', '0:a?']
    for index, language in enumerate(tracks):
        command += ['-map', f'{index+1}:s:0','-metadata:s:s:'+str(index), 'title='+language]
        code = {'en':'eng','fr':'fra','es':'spa','hi':'hin','de':'deu','ja':'jpn','zh':'zho','it':'ita','pt':'por'}.get(language.split('-')[0], 'und')
        command += ['-metadata:s:s:'+str(index), 'language='+code]
    strategies = [('Packaging', ['-c', 'copy'])]
    if target == 'mp4':
        strategies += [('Converting audio', ['-c:v', 'copy', '-c:a', 'aac', '-b:a', '192k']),
                       ('Converting video', ['-c:v', 'libx264', '-preset', 'fast', '-crf', '18',
                                             '-c:a', 'aac', '-b:a', '192k'])]
    if apple:
        sound = ['-c:a','aac','-b:a','160k'] if trim or audio or profile == 'compact' else ['-c:a','copy']
        if convert:
            compact = profile == 'compact'
            scale = "scale=w='min(iw,1280)':h='min(ih,720)':force_original_aspect_ratio=decrease:force_divisible_by=2" if compact else 'pad=ceil(iw/2)*2:ceil(ih/2)*2'
            filters = ['-vf',scale,'-pix_fmt','yuv420p']
            strategies = [
                ('Hardware encoding',filters+['-c:v','h264_videotoolbox','-b:v','2500k' if compact else '8000k']+sound),
                ('Software encoding',filters+['-c:v','libx264','-crf','24' if compact else '18']+sound)]
        else:
            strategies = [('Preparing Apple MP4',['-c:v','copy']+sound)]
    for action, codecs in strategies:
        emit(detail=f'{action} • {target.upper()}', speed=0, done=0, total=0)
        if subtitle:
            codecs += ['-c:s', 'mov_text' if target == 'mp4' else 'srt']
        with subprocess.Popen(command + codecs + [str(temp)]) as child:
            def cancel(*_):
                child.kill()
                raise SystemExit(1)
            previous = signal.signal(signal.SIGTERM, cancel)
            try:
                result = child.wait()
            finally:
                signal.signal(signal.SIGTERM, previous)
        if result == 0:
            if trim and not subprocess.check_output(['ffprobe','-v','error','-select_streams','V:0','-show_entries','stream=index','-of','csv=p=0',str(temp)]).strip():
                temp.unlink(missing_ok=True)
                raise ValueError('No video in this interval. Check the clip times.')
            temp.replace(output)
            if output != source:
                source.unlink()
            for track in tracks.values():
                track.unlink(missing_ok=True)
            return output
    temp.unlink(missing_ok=True)
    raise ValueError(f'Could not create {target.upper()}. Check disk space or choose Original format.')


def record_stream(job, stage):
    link = urlsplit(job['url'])
    duration = job['recordSeconds']
    if (link.scheme not in ('https','http') or not link.hostname or link.username is not None or
            not link.path.lower().endswith(('.m3u8','.mpd')) or type(duration) is not int or not 1 <= duration <= 86400):
        raise ValueError('Choose a direct HLS or DASH stream and a duration up to 24 hours.')
    output = stage/'Recording.mkv'
    command = ['ffmpeg','-hide_banner','-nostdin','-loglevel','error','-y',
               '-protocol_whitelist','http,https,tcp,tls','-rw_timeout','20000000',
               '-i',job['url'],'-t',str(duration),'-map','0:v:0?', '-map','0:a:0?',
               '-c','copy','-progress','pipe:1',str(output)]
    space = SpaceGuard(stage)
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True) as proc:
        def stop(*_):
            proc.kill()
            raise SystemExit(1)
        previous = signal.signal(signal.SIGTERM,stop)
        try:
            for line in proc.stdout:
                if line.startswith('out_time_us='):
                    space.check()
                    value = line.strip().partition('=')[2]
                    if value.isdecimal():
                        emit(detail=f'Recording • {int(value)//1000000} of {duration} seconds',
                             done=output.stat().st_size if output.exists() else 0, speed=0)
            if proc.wait() or not output.is_file() or not output.stat().st_size:
                raise ValueError('Recording failed. Check the stream link and availability.')
        finally:
            if proc.poll() is None:
                proc.kill()
            signal.signal(signal.SIGTERM,previous)
    return output, time.strftime('Recording %Y-%m-%d %H-%M-%S.mkv')


class HLSLog:
    """Remember only the status code when yt-dlp replaces it with an empty-file error."""
    status = None

    def warning(self, message):
        match = re.search(r'HTTP Error (401|403|404|410)\b', message)
        if match:
            self.status = match.group(1)

    error = warning

    def debug(self, message):
        pass


class ExpiredMedia(Exception):
    pass


def media(job, stage):
    try:
        return media_attempt(job, stage, True)
    except ExpiredMedia:
        import tempfile
        emit(detail="Refreshing media from the original page…", speed=0)
        # Never combine partial fragments from different presentations.
        with tempfile.TemporaryDirectory(dir=stage) as fresh:
            file, name = media_attempt(job, Path(fresh), False)
            destination = stage / name
            file.replace(destination)
            return destination, name


def media_attempt(job, stage, allow_refresh):
    if job.get('recordSeconds') is not None:
        return record_stream(job, stage)
    import yt_dlp

    space = SpaceGuard(stage)
    shared = SharedRate(job)
    previous = {}
    def update(d):
        if d['status'] == 'downloading':
            space.check((d.get('total_bytes') or 0) - (d.get('downloaded_bytes') or 0))
            done = d.get('downloaded_bytes') or 0
            key = d.get('filename')
            shared.consume(done - previous.get(key, 0))
            previous[key] = done
            progress(d.get('downloaded_bytes') or 0, d.get('total_bytes') or d.get('total_bytes_estimate') or 0, d.get('speed'))
        elif d['status'] == 'finished':
            emit(detail='Processing media', done=0, total=0, speed=0)

    quality = job['quality']
    source = social_source(job)
    options = dict(**media_options(source), progress_hooks=[update],
                   outtmpl=str(stage / '%(title).120B.%(ext)s'),
                   final_ext=None, windowsfilenames=True)
    audio_formats = {'Audio': 'best', 'MP3': 'mp3', 'M4A': 'm4a', 'FLAC': 'flac', 'WAV': 'wav', 'Opus': 'opus'}
    if quality in audio_formats:
        codec = audio_formats[quality]
        post = dict(key='FFmpegExtractAudio', preferredcodec=codec)
        if quality == 'MP3' and job.get('audioKbps') in (128,192,256,320):
            post['preferredquality'] = str(job['audioKbps'])
        options.update(format=selected_format(job), postprocessors=[post])
        if job.get('audioArtwork') and quality in ('MP3','M4A','FLAC','Opus'):
            options['writethumbnail'] = True
            options['postprocessors'].extend([dict(key='FFmpegMetadata'),dict(key='EmbedThumbnail',already_have_thumbnail=False)])
    elif social_site(job['url']) or quality.startswith(('height:', 'stream:')) or job.get('audioStream'):
        options['format'] = selected_format(job)
    elif quality.isdecimal():
        options['format'] = f'bv*[height<={quality}]+ba/b[height<={quality}]'
    languages = job.get('subtitleTracks') or ([job['subtitle']] if job.get('subtitle') else [])
    if languages:
        if not all(re.fullmatch(r'[a-zA-Z0-9_-]{1,32}', language) for language in languages):
            raise ValueError('Invalid subtitle language')
        options.update(writesubtitles=True, subtitleslangs=languages,
                       subtitlesformat='vtt/srt/ass/best')
    if job.get('limitKiB'):
        options['ratelimit'] = job['limitKiB'] * 1024
    paths = []
    options['post_hooks'] = [paths.append]
    watch_page = media_rule(source).get('preferDirect', False)
    log = HLSLog()
    suffix = Path(urlsplit(source).path).suffix.lower()
    page_source = watch_page or suffix in ("", ".html", ".htm", ".php", ".aspx")
    if page_source or suffix in (".m3u8", ".mpd"):
        # Never publish a file with gaps when a signed segment becomes unavailable.
        options.update(logger=log, skip_unavailable_fragments=False, fragment_retries=2)
    with yt_dlp.YoutubeDL(options) as ydl:
        load_session(ydl, job)
        try:
            ydl.download([source])
        except yt_dlp.utils.DownloadError as error:
            if log.status:
                if allow_refresh and page_source and not job.get("visibleVideo") and log.status in ("403","410"):
                    raise ExpiredMedia() from error
                if page_source:
                    raise ValueError(f'The server refused this media (HTTP {log.status}). Retry to refresh '
                                     'the stream from the page or select another quality.') from error
                raise ValueError(f'The server refused or removed part of this stream (HTTP {log.status}). '
                                 'Reopen the original page and get a fresh link. '
                                 'Use Transfer Details to update the link and retry.') from error
            raise
    if not paths:
        raise ValueError('No downloadable media found')
    file = Path(paths[-1])
    if file.resolve().parent != stage.resolve() or not file.is_file():
        raise IOError('Missing media output')
    if quality not in audio_formats:
        subtitle = {}
        for language in languages:
            subtitle[language] = next((p for p in stage.iterdir() if p.stem.endswith('.' + language)
                             and p.suffix in ('.vtt', '.srt', '.ass', '.ssa')), None)
            if not subtitle[language]:
                raise ValueError('Selected subtitles unavailable. Retry without subtitles.')
        file = save_video(file, job.get('videoFormat'), subtitle, job.get('videoProfile'), job.get('trim'))
        if social_site(job['url']):
            emit(detail='Checking video and audio tracks…', speed=0)
            try:
                verify_social_video(file, job.get('allowSilent', False))
            except ValueError:
                # Avoid reusing the same rejected silent output on retry.
                file.unlink(missing_ok=True)
                raise
    return file, file.name


def torrent_session():
    import libtorrent as lt
    return lt.session({'enable_upnp': False, 'enable_natpmp': False, 'enable_lsd': False})


def metadata(handle):
    deadline = time.monotonic() + 90
    while not handle.status().has_metadata:
        if handle.status().errc.value():
            raise IOError(handle.status().errc.message())
        if time.monotonic() > deadline:
            raise TimeoutError('No torrent metadata after 90 seconds. Check peers and retry.')
        time.sleep(.25)
    return handle.torrent_file()


def torrent_files(info):
    fs = info.files()
    entries = []
    for i in range(fs.num_files()):
        flags = fs.file_flags(i)
        if flags & fs.flag_pad_file:
            continue
        path = Path(fs.file_path(i))
        if flags & fs.flag_symlink or path.is_absolute() or '..' in path.parts:
            raise ValueError('Unsupported torrent file path')
        entries.append(dict(id=i, name=str(path), size=fs.file_size(i)))
    if not entries:
        raise ValueError('The torrent contains no files')
    return entries


def inspect_torrent(url):
    import libtorrent as lt
    import tempfile
    if url.startswith('magnet:'):
        with tempfile.TemporaryDirectory() as tmp:
            session = torrent_session()
            params = lt.parse_magnet_uri(url)
            params.save_path = tmp
            params.flags |= lt.torrent_flags.upload_mode | lt.torrent_flags.default_dont_download
            params.flags &= ~lt.torrent_flags.auto_managed
            params.flags &= ~lt.torrent_flags.paused
            handle = session.add_torrent(params)
            info = metadata(handle)
            handle.pause()
            session.remove_torrent(handle)
    else:
        info = lt.torrent_info(url)
    emit(title=info.name(), files=torrent_files(info), fingerprint=str(info.info_hashes().get_best()))


def ubuntu_seed(info):
    """Only add the official ISO after its published torrent matches this swarm."""
    if info.priv() or info.num_files() != 1:
        return None
    match = re.fullmatch(r'ubuntu-([0-9]{2}\.[0-9]{2})(?:\.[0-9]+)?-(?:desktop|live-server)-(?:amd64|arm64)\.iso', info.name())
    if not match:
        return None
    import requests
    import libtorrent as lt
    url = f'https://releases.ubuntu.com/{match[1]}/{info.name()}'
    try:
        with requests.get(url + '.torrent', stream=True, allow_redirects=False, timeout=8) as response:
            if response.status_code != 200:
                return None
            payload = response.raw.read(4 * 1024 * 1024 + 1, decode_content=True)
            if len(payload) > 4 * 1024 * 1024:
                return None
            official = lt.torrent_info(lt.bdecode(payload))
            if official.info_hashes() == info.info_hashes() and official.total_size() == info.total_size():
                return url
    except (requests.RequestException, ValueError, RuntimeError, OSError):
        pass
    return None


def seed_complete(left, uploaded, wanted, ratio):
    return left <= 0 or (ratio > 0 and uploaded >= wanted * ratio)


def preview_ranges(info, entries):
    # File offsets and the preview prefix are fixed for this torrent session.
    files = info.files()
    length = info.piece_length()
    candidates = []
    for entry in entries:
        if Path(entry['name']).suffix.lower() not in ('.mp4','.m4v','.mov','.mp3','.m4a') or not entry['size']:
            continue
        start = files.file_offset(entry['id'])
        stop = start + min(entry['size'], 2**20)
        candidates.append((start // length, (stop-1) // length, entry['name']))
    return candidates


def playable_prefix(candidates, pieces):
    for lo, hi, name in candidates:
        if hi < len(pieces) and pieces[lo] and all(pieces[lo:hi+1]):
            return name
    return None


def connected_peers(peers):
    import libtorrent as lt
    rows = []
    for peer in peers:
        if peer.flags & (lt.peer_info.connecting | lt.peer_info.handshake):
            continue
        if peer.connection_type != lt.peer_info.standard_bittorrent:
            continue
        ip, port = peer.ip[:2]
        rows.append(dict(ip=ip, port=port, down=peer.payload_down_speed,
                         up=peer.payload_up_speed, percent=peer.progress_ppm // 10000))
    return sorted(rows, key=lambda row: row['down'] + row['up'], reverse=True)


def piece_map(owned, availability, queue=()):
    # One byte per piece, in torrent order. Local verification takes precedence.
    if len(availability) == len(owned):
        states = bytearray(2 if have else count > 0 for have, count in zip(owned, availability))
    else:
        states = bytearray(2 if have else i < len(availability) and availability[i] > 0
                           for i, have in enumerate(owned))
    for entry in queue:
        index = entry['piece_index']
        # libtorrent block state 1 is requested. Partial pieces waiting for
        # peers, disk writes or verification have no outstanding request.
        if 0 <= index < len(states) and not owned[index] and any(
                block['state'] == 1 for block in entry['blocks']):
            states[index] = 3
    return states


def piece_counts(states):
    # Flat groups of four integers, decoded by Update.resolvedSwarm in Swift.
    counts = []
    # Divide into contiguous ranges, distributing the remainder evenly.
    count = min(len(states), 1000)
    for index in range(count):
        start = index * len(states) // count
        end = (index + 1) * len(states) // count
        verified = states.count(2, start, end)
        missing = states.count(0, start, end)
        downloading = states.count(3, start, end)
        counts.extend((verified, end-start-verified-missing-downloading, missing, downloading))
    return counts


def add_trackers(handle, info, custom):
    if not custom:
        return
    if info.priv():
        raise ValueError('Extra trackers are disabled for private torrents.')
    for address in dict.fromkeys(custom[:8]):
        parsed = urlsplit(address)
        if parsed.scheme not in ('https','udp') or not parsed.hostname or parsed.username is not None:
            raise ValueError('Invalid tracker address')
        handle.add_tracker({'url':address, 'tier':1})
    handle.force_reannounce()


def torrent(job, stage, session=None):
    import libtorrent as lt
    source = job['url']
    session = session or torrent_session()
    if source.startswith('magnet:'):
        params = lt.parse_magnet_uri(source)
    else:
        params = lt.add_torrent_params()
        params.ti = lt.torrent_info(source)
    folder = stage / 'payload'
    folder.mkdir(exist_ok=True)
    params.save_path = str(folder)
    params.upload_limit = int(job.get('uploadKiB', 1024)) * 1024
    params.download_limit = int(job.get('limitKiB', 0)) * 1024 or -1
    params.flags &= ~lt.torrent_flags.auto_managed
    params.flags &= ~lt.torrent_flags.paused
    params.flags |= lt.torrent_flags.upload_mode
    if job.get('sequential'):
        params.flags |= lt.torrent_flags.sequential_download
    handle = session.add_torrent(params)
    emit(detail='Looking for peers with torrent metadata…', torrentStatus='Finding metadata')
    info = metadata(handle)
    if job.get('fingerprint') and str(info.info_hashes().get_best()) != job['fingerprint']:
        raise ValueError('Torrent metadata changed. Add the torrent again.')
    add_trackers(handle,info,job.get('extraTrackers'))
    entries = torrent_files(info)
    selected = set(job.get('selectedFiles', [entry['id'] for entry in entries]))
    wanted = [f for f in entries if f['id'] in selected]
    if not wanted or len(wanted) != len(selected):
        raise ValueError('Invalid torrent file selection')
    high = set(job.get('highPriorityFiles') or [])
    priorities = [(7 if i in high else 4) if i in selected else 0 for i in range(info.num_files())]
    handle.prioritize_files(priorities)
    handle.unset_flags(lt.torrent_flags.upload_mode)
    seed_seconds = job.get('seedMinutes', 0) * 60
    started = None
    total = sum(f['size'] for f in wanted)
    last_progress = time.monotonic()
    previous = 0
    space = SpaceGuard(stage)
    shared = SharedRate(job)
    next_report = 0
    previous_blocks = None
    previous_files = None
    previews = preview_ranges(info, wanted)
    seed_checked = using_seed = announced = False
    while True:
        if shared.file:
            handle.set_download_limit(shared.rate() or -1)
        report = time.monotonic() >= next_report
        flags = lt.torrent_handle.query_accurate_download_counters
        if report:
            flags |= lt.torrent_handle.query_pieces
        s = handle.status(flags)
        if s.errc.value():
            raise IOError(s.errc.message())
        details = f'{s.num_peers} peers • {s.num_seeds} seeds • ↑ {s.upload_rate / 1024:.0f} KB/s'
        checking = s.state in (lt.torrent_status.checking_files, lt.torrent_status.checking_resume_data)
        if not checking and not s.is_finished:
            space.check(total - s.total_wanted_done)
        if s.total_wanted_done > previous or checking:
            last_progress = time.monotonic()
            previous = s.total_wanted_done
            announced = False
        stalled = int(time.monotonic() - last_progress)
        status = f'{s.num_peers} peers · {s.num_seeds} seeds'
        if checking:
            status = 'Verifying pieces'
        elif not s.is_finished and stalled >= 12:
            if not seed_checked:
                seed_checked = True
                url = ubuntu_seed(info)
                if url:
                    handle.add_url_seed(url)
                    using_seed = True
            if stalled >= 60 and not announced:
                announced = True
                handle.force_reannounce()
                if not info.priv():
                    handle.force_dht_announce()
            status = 'Trying Ubuntu mirror' if using_seed else ('Waiting for data' if s.num_peers else 'Finding peers')
            details = f'{status} ({stalled}s) • {s.list_peers} known • ' + details
        elif using_seed:
            details += ' • Ubuntu mirror enabled'
        elif not s.num_peers:
            status = 'Finding peers'
        if s.is_finished and s.total_wanted_done >= total:
            if started is None:
                started = time.monotonic()
            left = seed_seconds - (time.monotonic() - started)
            if seed_complete(left,s.total_payload_upload,total,job.get('seedRatio',0)):
                break
            status = 'Seeding'
            details = f'Seeding • {int(left)}s left • ratio {s.total_payload_upload/max(total,1):.2f} • ' + details
        snapshot = {}
        if report:
            pieces = s.pieces
            progress_bytes = handle.file_progress()
            file_done = [min(f["size"], max(0, progress_bytes[f["id"]])) for f in wanted]
            if previous_files is None:
                snapshot["torrentEntries"] = wanted
            if file_done != previous_files:
                snapshot["fileDone"] = file_done
                previous_files = file_done
            availability = handle.piece_availability()
            next_report = time.monotonic() + (0.65 if len(pieces) <= 100000 else 2)
            blocks = piece_map(pieces, availability, handle.get_download_queue())
            trackers = handle.trackers()
            working = sum(1 for t in trackers if t.get('verified'))
            health = 'Verifying' if checking else ('Seed connected' if s.num_seeds else
                     'All pieces visible' if blocks and 0 not in blocks else
                     'Partial availability' if s.num_peers else 'Searching for peers')
            if blocks != previous_blocks:
                snapshot['pieceCounts'] = piece_counts(blocks)
                previous_blocks = blocks
            snapshot.update(peerRates=connected_peers(handle.get_peer_info()),
                 swarm=dict(peers=s.num_peers,seeds=s.num_seeds,known=s.list_peers,health=health,
                            trackers=len(trackers),verified=working,uploaded=s.total_payload_upload,
                            pieceLength=info.piece_length(), torrentBytes=info.total_size(),
                            preview=playable_prefix(previews,pieces)))
        emit(name=info.name(), torrentStatus=status, detail=details, done=s.total_wanted_done, total=total, speed=s.download_payload_rate,
             uploadSpeed=s.upload_payload_rate, uploaded=s.total_payload_upload, **snapshot)
        time.sleep(.7)
    emit(uploaded=s.total_payload_upload, uploadSpeed=0)
    handle.pause()
    session.remove_torrent(handle)
    # Only publish requested files. Libtorrent can retain a hidden partfile for shared pieces.
    export = stage / 'export'
    # A cancelled earlier export may contain files the user has since deselected.
    if export.is_symlink():
        raise ValueError('Invalid export folder')
    if export.exists():
        shutil.rmtree(export)
    export.mkdir()
    for entry in wanted:
        item = folder / entry['name']
        if not item.resolve().is_relative_to(folder.resolve()) or item.is_symlink():
            raise ValueError('Invalid output path')
        if entry['size'] == 0 and not item.exists():
            item.parent.mkdir(exist_ok=True, parents=True)
            item.touch()
        if item.stat().st_size != entry['size']:
            raise IOError('Torrent file size mismatch')
        out = export / entry['name']
        out.parent.mkdir(exist_ok=True, parents=True)
        out.unlink(missing_ok=True)
        try:
            os.link(item, out)
        except OSError:
            shutil.copyfile(item, out)
    items = list(export.iterdir())
    if len(items) == 1:
        return items[0], items[0].name
    return export, 'Torrent'


def unpack_zip(path, stage):
    import stat, zipfile, tempfile
    folder = Path(tempfile.mkdtemp(dir=stage,prefix='unpack-'))
    try:
        with zipfile.ZipFile(path) as archive:
            entries = archive.infolist()
            total = sum(i.file_size for i in entries)
            if len(entries) > 10000 or total > 10 * 1024**3 or total > path.stat().st_size * 250:
                raise ValueError('Archive exceeds automatic extraction limits')
            SpaceGuard(stage).check(total)
            for entry in entries:
                parts = Path(entry.filename)
                mode = stat.S_IFMT(entry.external_attr >> 16)
                if (parts.is_absolute() or '..' in parts.parts or not parts.parts or
                        any(c in entry.filename for c in (':',chr(92))) or
                        mode not in (0,stat.S_IFREG,stat.S_IFDIR)):
                    raise ValueError('Unsafe archive entry')
                target = folder / parts
                if entry.is_dir():
                    target.mkdir(parents=True,exist_ok=True)
                else:
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with archive.open(entry) as src, target.open('xb') as dest:
                        shutil.copyfileobj(src,dest,1024*1024)
        return folder
    except BaseException:
        shutil.rmtree(folder,ignore_errors=True)
        raise


def publish(file, destination, name):
    # macOS RENAME_EXCL prevents overwriting an existing file even across jobs.
    lib = ctypes.CDLL(None, use_errno=True)
    rename = lib.renamex_np
    import itertools
    for p in itertools.chain([file], file.rglob('*')):
        if p.is_symlink():
            raise ValueError('Symlink output is unsupported')
        if p.is_file():
            value = f'0083;{int(time.time()):x};Current;'.encode()
            if lib.setxattr(os.fsencode(p), b'com.apple.quarantine', value, ctypes.c_size_t(len(value)), 0, 1):
                raise OSError(ctypes.get_errno(), 'Could not set macOS quarantine metadata')
    target = destination / file_name(name)
    for i in range(1, 10000):
        path = target if i == 1 else target.with_stem(f'{target.stem} ({i})')
        if rename(os.fsencode(file), os.fsencode(path), 4) == 0:
            return path
        if ctypes.get_errno() != 17:
            raise OSError(os.strerror(ctypes.get_errno()))
    raise IOError('Too many duplicate filenames')


def display_error(reason):
    reason = re.sub(r'(?i)(?:https?://|magnet:\?)[^\s]+', '[link hidden]', reason)
    reason = re.sub(r'(?i)(?:url: |path=)/[^\s]+', '[path hidden]', reason)
    reason = re.sub(r'(?i)(authorization|cookie|x-amz-signature|token|signature)[=:][^\n]+',
                    '[private value hidden]', reason)
    return reason[:700]


def release_number(value):
    if not re.fullmatch(r"\d{4}\.\d{1,2}\.\d{1,2}(?:\.\d+)?", value):
        raise ValueError("Expected a stable yt-dlp release")
    return tuple(map(int, value.split(".")))


def engine_version():
    from yt_dlp.version import __version__
    return __version__


def use_engine(directory):
    pointer = directory / "active.json"
    if not pointer.is_file():
        return
    try:
        info = json.loads(pointer.read_text())
        version = info["version"]
        digest = info["sha256"]
        if not re.fullmatch("[a-f0-9]{64}", digest):
            return
        from importlib.metadata import version as package_version
        if release_number(version) <= release_number(package_version("yt-dlp")):
            return
        wheel = directory / (digest + ".whl")
        with wheel.open("rb") as stream:
            if hashlib.file_digest(stream,"sha256").hexdigest() == digest:
                sys.path.insert(0,str(wheel))
    except (OSError, ValueError, KeyError, TypeError):
        return


def update_engine(directory):
    import tempfile
    import requests
    from zipfile import ZipFile
    current = engine_version()
    with requests.get("https://pypi.org/pypi/yt-dlp/json", timeout=15, allow_redirects=False) as response:
        response.raise_for_status()
        info = response.json()
    version = info["info"]["version"]
    if release_number(version) <= release_number(current):
        return current
    artifact = next((a for a in info["urls"] if not a.get("yanked") and
                     a["filename"] == f"yt_dlp-{version}-py3-none-any.whl"), None)
    if not artifact or urlsplit(artifact["url"]).netloc != "files.pythonhosted.org" or not artifact["url"].startswith("https://"):
        raise ValueError("No compatible yt-dlp wheel")
    digest = artifact["digests"]["sha256"]
    if not re.fullmatch("[a-f0-9]{64}",digest):
        raise ValueError("Missing package digest")
    directory.mkdir(mode=0o700,parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory) as temp:
        wheel = Path(temp) / "candidate.whl"
        with requests.get(artifact["url"],stream=True,timeout=30,allow_redirects=False) as response, wheel.open("xb") as out:
            response.raise_for_status()
            for block in response.iter_content(65536):
                if out.tell()+len(block)>32*1024**2:
                    raise ValueError("Package too large")
                out.write(block)
        if hashlib.sha256(wheel.read_bytes()).hexdigest() != digest:
            raise ValueError("Package digest mismatch")
        with ZipFile(wheel) as archive:
            if not all(n.startswith(("yt_dlp/",f"yt_dlp-{version}.dist-info/")) for n in archive.namelist()):
                raise ValueError("Unexpected package contents")
        test = "import sys;sys.path.insert(0,sys.argv[1]);import yt_dlp;from yt_dlp.version import __version__;print(__version__)"
        actual = subprocess.check_output([sys.executable,"-IB","-c",test,str(wheel)],text=True,timeout=20).strip()
        if release_number(actual) != release_number(version):
            raise ValueError("Incompatible release")
        wheel.replace(directory / (digest+".whl"))
        pointer = Path(temp) / "active.json"
        pointer.write_text(json.dumps(dict(version=version,sha256=digest)))
        pointer.replace(directory/"active.json")
    return version


if __name__ == '__main__':
    os.umask(0o077)
    try:
        job = json.loads(sys.stdin.readline())
        if os.environ.get('CURRENT_EXIT_WITH_APP') == '1':
            parent = os.getppid()
            def monitor():
                while os.getppid() == parent and parent != 1:
                    time.sleep(2)
                os.kill(os.getpid(), signal.SIGTERM)
            threading.Thread(target=monitor, daemon=True).start()
        if os.environ.get("CURRENT_MEDIA_ENGINE") and (job.get("kind")=="Media" or job.get("action")):
            engine = Path(os.environ["CURRENT_MEDIA_ENGINE"])
            action = job.get("action")
            if action == "resetEngine":
                (engine/"active.json").unlink(missing_ok=True)
                emit(detail="Bundled yt-dlp " + engine_version())
                sys.exit(0)
            use_engine(engine)
            if action == "updateEngine":
                emit(detail="yt-dlp " + update_engine(engine))
                sys.exit(0)
        if job.get('action') == 'playlist':
            inspect_playlist(job['url'])
            sys.exit(0)
        if job.get('action') == 'torrent':
            inspect_torrent(job['url'])
            sys.exit(0)
        if job.get('action') == 'detect' and not social_site(job['url']) and not detect_media(job['url']):
            emit(direct=True)
            sys.exit(0)
        if job.get('action') in ('inspect', 'detect'):
            inspect_media(social_source(job),job)
            sys.exit(0)
        dest = Path(job['folder'])
        if not dest.exists() and dest.name in ("Files", "Media", "Torrents"):
            dest.mkdir(exist_ok=True)
        if not re.fullmatch(r'[a-zA-Z0-9_-]{1,100}', job['id']):
            raise ValueError('Invalid download identifier')
        stage = dest / ('.current-' + job['id'])
        SpaceGuard(dest).check()
        stage.mkdir(mode=0o700, exist_ok=True)
        if stage.is_symlink() or stage.stat().st_uid != os.getuid():
            raise ValueError('Unsafe partial download folder')
        for child in stage.rglob('*'):
            if child.is_symlink() or (child.is_file() and child.stat().st_nlink > 1 and job['kind'] != 'Torrent'):
                raise ValueError('Unexpected linked file in partial download folder')
        item, name = {'File': direct, 'Media': media, 'Torrent': torrent}[job['kind']](job, stage)
        if job.get('checksum') and job['kind'] == 'File':
            emit(detail='Verifying SHA-256…', speed=0, total=0, done=0)
            with item.open('rb') as stream:
                if hashlib.file_digest(stream, 'sha256').hexdigest() != job['checksum'].lower():
                    raise ValueError('SHA-256 mismatch. The file was not published.')
        if job.get('unpack') and job['kind']=='File' and name.lower().endswith('.zip'):
            emit(detail='Extracting ZIP…', speed=0)
            unpacked = unpack_zip(item,stage)
            folder_name = file_name(Path(output_name(job,name)).stem)
            output = publish(unpacked,dest,folder_name)
            item.unlink(missing_ok=True)
        else:
            output = publish(item, dest, output_name(job, name))
        emit(path=str(output), name=output.name, done=output.stat().st_size if output.is_file() else None)
        if job['kind'] == 'Torrent':
            shutil.rmtree(stage / 'payload', ignore_errors=True)
            try:
                (stage / 'export').rmdir()
            except OSError:
                pass
        try:
            stage.rmdir()
        except OSError:
            pass
    except MediaPage:
        emit(mediaPage=True)
        try:
            stage.rmdir()
        except OSError:
            pass
    except Exception as error:
        reason = str(error)
        if getattr(error, 'errno', None) == errno.ENOSPC or 'No space left on device' in reason:
            emit(paused=True, detail='Low disk space. Free space on the destination and resume.', speed=0)
            sys.exit(1)
        if 'job' in globals() and isinstance(job, dict) and ('siteCookies' in job or 'visibleVideo' in job):
            if not (type(error) is ValueError and reason.startswith(('No audio track', 'No video track', 'Open Facebook'))):
                reason = 'This session could not load the video. Reopen the site, check your sign-in and select the clip again.'
        elif any(term in reason.lower() for term in ('login required', 'log in', 'login is required', 'sign in')) and 'job' in globals() and isinstance(job,dict) and social_site(job.get('url','')):
            reason = 'Sign in using Open Site, open the video and choose Use Page.'
        emit(error=display_error(reason))
        sys.exit(1)
