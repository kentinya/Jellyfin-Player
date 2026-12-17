"""Attach a matched, verified pair of Windows packages without overwriting assets."""
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.parse import quote

from verify_windows_bundle import sha256 as stream_sha256
from windows_release_gate import verify_from_checkout


TAG = re.compile(r"v([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?)")
REPO = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
MANIFEST = "SHA256SUMS.txt"


def checked_files(tag, directory):
    match = TAG.fullmatch(tag)
    if not match:
        raise ValueError("Invalid Release tag")
    stem = f"Jellyfin-Cinema-{match[1]}-Windows-x64"
    expected = [f"{stem}-Setup.exe", f"{stem}-portable.zip", MANIFEST]
    paths = {p.name: p for p in directory.iterdir()}
    if set(paths) != set(expected) or any(not p.is_file() for p in paths.values()):
        raise ValueError("Expected only the tag-matched Setup EXE, portable ZIP and checksum file")
    digest = {}
    for name in expected:
        with paths[name].open("rb") as stream:
            digest[name] = stream_sha256(stream)
    manifest = {}
    for line in paths[MANIFEST].read_text(encoding="ascii").splitlines():
        if not line:
            continue
        entry = re.fullmatch(r"([0-9a-fA-F]{64})  ([^/\\]+)", line)
        if not entry or entry[2] in manifest:
            raise ValueError("Invalid or duplicate package checksum")
        manifest[entry[2]] = entry[1].lower()
    if manifest != {name: digest[name] for name in expected[:-1]}:
        raise ValueError("Package checksum does not match the files")
    return paths, digest


def missing_assets(release, tag, digests):
    if release.get("tag_name") != tag or release.get("draft") is not False:
        raise ValueError("No published Release matching the tag")
    seen = set()
    for asset in release["assets"]:
        name = asset["name"]
        if name not in digests:
            continue
        if (name in seen or asset.get("state") != "uploaded" or
                asset.get("digest") != "sha256:" + digests[name]):
            raise ValueError(f"Existing asset differs; leaving it unchanged: {name}")
        seen.add(name)
    return [name for name in digests if name not in seen]


def publish(repo, tag, directory, run=subprocess.run):
    if not REPO.fullmatch(repo):
        raise ValueError("Invalid GitHub repository")
    paths, digests = checked_files(tag, directory)

    def release_state():
        result = run(["gh", "api", f"repos/{repo}/releases/tags/{quote(tag, safe='')}"],
                     check=True, capture_output=True, text=True, timeout=30)
        return json.loads(result.stdout)

    missing = missing_assets(release_state(), tag, digests)
    if missing:
        run(["gh", "release", "upload", tag, "--repo", repo,
             *(str(paths[name]) for name in missing)], check=True, timeout=300)
        if missing_assets(release_state(), tag, digests):
            raise ValueError("GitHub did not return all of the expected Release assets")
    print(f"Verified Release {tag}: Setup EXE, portable ZIP and SHA256SUMS.txt")


if __name__ == "__main__":
    verify_from_checkout(os.environ["RELEASE_TAG"])
    publish(os.environ["RELEASE_REPO"], os.environ["RELEASE_TAG"], Path("release-assets"))
