"""Cache frequently imported modules without embedding build-machine paths."""
import concurrent.futures
import ctypes
import hashlib
import json
from pathlib import Path
import py_compile
import requests
# Cache the media engine’s shared startup path, leaving site-specific extractors lazy.
import yt_dlp
import libtorrent
import subprocess
import sys

root = Path(sys.prefix).resolve()
for module in list(sys.modules.values()):
    source = getattr(module, "__file__", None)
    if not source or not source.endswith(".py"):
        continue
    path = Path(source).resolve()
    if path.is_relative_to(root):
        py_compile.compile(str(path), dfile=str(path.relative_to(root)), doraise=True,
                           invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH)
