"""Bundle matching source archives for the components distributed with Current."""
import hashlib
import json
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

from version import check


def download(url, dest, digest=None):
    if not url.startswith("https://"):
        raise ValueError(url)
    subprocess.run(["curl", "--proto", "=https", "-fsSL", "--retry", "3", "--connect-timeout", "20", "--max-time", "600",
                    url, "-o", dest], check=True)
    if digest and hashlib.sha256(dest.read_bytes()).hexdigest() != digest:
        raise ValueError(f"Checksum mismatch for {dest.name}")


def bundle(tag, directory):
    check(tag)
    inventory = json.loads(Path("Current.app/Contents/Resources/ThirdParty/Inventory.json").read_text())
    if inventory["unresolved"] or any(not p["notices"] for p in inventory["python"] + inventory["native"]):
        raise ValueError("Review missing dependency notices before publishing")
    native = {p["name"]: p["version"] for p in inventory["native"]}
    python = {p["name"]: p["version"] for p in inventory["python"]}
    cellar = Path(subprocess.check_output(["brew", "--cellar"], text=True).strip())
    archives = []
    for name in ("ffmpeg", "x264", "x265", "lame", "mpg123", "xz"):
        if name not in native:
            continue
        recipe = cellar / name / native[name] / ".brew" / (name + ".rb")
        text = recipe.read_text()
        (directory / recipe.name).write_text(text)
        url = re.search(r'^  url "([^"]+)"', text, re.M)[1]
        if name == "x264" and url.endswith(".git"):
            revision = re.search(r'revision: "([a-f0-9]{40})"', text)[1]
            url = f"https://code.videolan.org/videolan/x264/-/archive/{revision}/x264-{revision}.tar.gz"
            digest = None
        else:
            digest = re.search(r'^  sha256 "([a-f0-9]{64})"', text, re.M)[1]
        archives.append((url, digest))
    for name in ("mutagen", "certifi"):
        metadata = directory / "metadata.json"
        download(f"https://pypi.org/pypi/{name}/{python[name]}/json", metadata)
        source = next(p for p in json.loads(metadata.read_text())["urls"] if p["packagetype"] == "sdist")
        archives.append((source["url"], source["digests"]["sha256"]))
        metadata.unlink()
    def fetch(entry):
        url, digest = entry
        path = directory / url.split("/")[-1]
        print("Fetching", path.name, flush=True)
        download(url, path, digest)
        with tarfile.open(path) as archive:
            if not digest and not archive.next().name.startswith("x264-" + revision):
                raise ValueError("Unexpected x264 revision")
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(fetch, archives))
    output = Path(f"Current-{tag[1:]}-dependency-sources.zip")
    with zipfile.ZipFile(output, "w") as package:
        package.writestr("README.txt", f"Current {tag} dependency sources\n"
                         "See the archives for licenses and the Homebrew recipes for build options.\n"
                         "The app includes additional notices in Contents/Resources/ThirdParty.\n"
                         f"https://github.com/rajesh-zero/Current-Downloader/tree/{tag}\n")
        package.write("requirements.txt")
        package.write("Tools/runtime.py", "runtime.py")
        for file in sorted(directory.iterdir()):
            package.write(file, file.name)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as temp:
        bundle(sys.argv[1], Path(temp))
