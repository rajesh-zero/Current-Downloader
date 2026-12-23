"""Prepare a version change locally or validate a release tag in CI."""
import argparse
import json
import plistlib
import re
from pathlib import Path

plists = [Path("Info.plist"), Path("Safari/Info.plist")]
manifest = Path("Browser/Extension/manifest.json")


def check(tag):
    if not re.fullmatch(r"v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)", tag):
        raise SystemExit("Expected a stable tag like v0.9.24")
    data = [plistlib.loads(p.read_bytes()) for p in plists]
    if any(item["CFBundleShortVersionString"] != tag[1:] for item in data):
        raise SystemExit("Tag must match both app and Safari versions")
    if data[0]["CFBundleVersion"] != data[1]["CFBundleVersion"]:
        raise SystemExit("Build numbers disagree")
    if json.loads(manifest.read_text())["version"] != tag[1:]:
        raise SystemExit("Browser extension version disagrees")
    return int(data[0]["CFBundleVersion"])


def bump(version):
    old = json.loads(manifest.read_text())["version"]
    build = check("v" + old)
    if not re.fullmatch(r"(0|[1-9]\d*)(\.(0|[1-9]\d*)){2}", version):
        raise SystemExit("Expected a version like 0.9.24")
    if tuple(map(int, version.split("."))) <= tuple(map(int, old.split("."))):
        raise SystemExit("Choose a newer version")
    for path in [*plists, manifest, Path("docs/install.md"), Path("README.md")]:
        # Signed Firefox releases have their own tags and version cycle.
        text = "".join(
            line if "/releases/download/firefox-v" in line else line.replace(old, version)
            for line in path.read_text().splitlines(keepends=True)
        )
        if path in plists:
            text = text.replace(f"<string>{build}</string>", f"<string>{build+1}</string>")
        path.write_text(text)
    check("v" + version)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["check", "bump"])
    parser.add_argument("value")
    args = parser.parse_args()
    (check if args.action == "check" else bump)(args.value)
