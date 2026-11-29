# Fetches release archives for a given SteamRE/DepotDownloader tag and updates
# _VERSION and _INTEGRITY in steam/private/depotdownloader.bzl (used by Renovate).

import base64
import hashlib
import os
from pathlib import Path
import re
import sys
import urllib.request

PLATFORMS = (
    "linux-arm64",
    "linux-x64",
    "macos-arm64",
    "macos-x64",
    "windows-arm64",
    "windows-x64",
)


def fetch_sri(url: str) -> str:
    h = hashlib.sha256()
    req = urllib.request.Request(url, headers={"User-Agent": "rules_steam-updater"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        while chunk := resp.read(1024 * 1024):
            h.update(chunk)
    return "sha256-" + base64.b64encode(h.digest()).decode("ascii")


def main() -> int:
    if len(sys.argv) != 2:
        raise SystemExit("Usage: update_deps.py <tag>")
    tag = sys.argv[1]
    ws = os.environ.get("BUILD_WORKSPACE_DIRECTORY")
    root = Path(ws) if ws else Path(__file__).resolve().parent.parent
    bzl_path = root / "steam" / "private" / "depotdownloader.bzl"
    content = bzl_path.read_text(encoding="utf-8")

    entries = [
        f'    "{p}": "{fetch_sri(f"https://github.com/SteamRE/DepotDownloader/releases/download/{tag}/DepotDownloader-{p}.zip")}",'
        for p in PLATFORMS
    ]
    block = "_INTEGRITY = {\n" + "\n".join(entries) + "\n}"
    content, n1 = re.subn(r'_VERSION\s*=\s*"[^"]*"', f'_VERSION = "{tag}"', content, count=1)
    content, n2 = re.subn(r"_INTEGRITY\s*=\s*\{.*?\n\}", block, content, count=1, flags=re.DOTALL)
    if (n1, n2) != (1, 1):
        raise SystemExit("Failed to update depotdownloader.bzl")
    bzl_path.write_text(content, encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
