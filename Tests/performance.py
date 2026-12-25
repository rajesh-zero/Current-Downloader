"""Local startup and throughput benchmark. No external traffic or saved downloads."""
import hashlib
import http.server
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from pathlib import Path

block = os.urandom(65536)

class Fixture(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def handle(self):
        try:
            super().handle()
        except (ConnectionResetError, BrokenPipeError):
            pass  # Range probes may close before reading the response.

    def log_message(self, *args):
        pass

    def do_GET(self):
        size = int(self.path.split("/")[1])
        span = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        start, end = (int(span[1]), int(span[2] or size - 1)) if span else (0, size - 1)
        self.send_response(206 if span else 200)
        if span:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("ETag", '"fixture"')
        self.send_header("Content-Length", str(end-start+1))
        self.end_headers()
        while start <= end:
            offset = start % len(block)
            data = block[offset:offset+end-start+1]
            self.wfile.write(data)
            start += len(data)

with tempfile.TemporaryDirectory() as folder, http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for count in (1, 1024):
        size = count * len(block)
        expected = hashlib.sha256(block * count).digest()
        times = []
        for _ in range(5):
            job = dict(id=str(uuid.uuid4()), folder=folder, kind="File", connections=4,
                       url=f"http://127.0.0.1:{server.server_port}/{size}/test.bin")
            before = time.perf_counter()
            subprocess.run([sys.executable, "-IB", "worker.py"], input=json.dumps(job),
                           text=True, stdout=subprocess.DEVNULL, check=True, timeout=30)
            times.append(time.perf_counter() - before)
            output = Path(folder, "test.bin")
            with output.open("rb") as stream:
                assert hashlib.file_digest(stream, "sha256").digest() == expected
            output.unlink()
        print(f"{size} bytes, median {statistics.median(times)*1000:.1f} ms, five runs")
    server.shutdown()
