"""Verify distributable files and portable contents without running the binaries."""
import argparse
import hashlib
from pathlib import Path
import re
from zipfile import ZipFile


REQUIRED = {
    "jellyfin_universal_player.exe",
    "flutter_windows.dll",
    "data/icudtl.dat",
    "data/app.so",
    "data/flutter_assets/AssetManifest.bin",
    "LICENSE",
    "LICENSING.md",
    "THIRD_PARTY_NOTICES.md",
    "third_party/windows/GPL-3.0.txt",
    "third_party/windows/ANGLE-BSD-3-Clause.txt",
    "third_party/windows/libmpv/BUILDINFO.txt",
    "third_party/windows/libmpv/licenses/ffmpeg/COPYING.LGPLv3",
    "third_party/windows/media_kit_hdr-MIT.txt",
    "third_party/windows/media_kit_hdr_libs_windows-MIT.txt",
    "third_party/windows/runtime-sha256.txt",
}


def sha256(stream):
    digest = hashlib.sha256()
    for block in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(block)
    return digest.hexdigest()


def verify(dist, release):
    listed = {}
    seen = set()
    for line in (dist / "SHA256SUMS.txt").read_text(encoding="ascii").splitlines():
        if not line.strip():
            continue
        match = re.fullmatch(r"([0-9a-fA-F]{64})  ([^/\\:]+\.(?:zip|exe))", line)
        if not match:
            raise ValueError(f"Bad checksum entry: {line}")
        digest, name = match.groups()
        if name.casefold() in seen:
            raise ValueError(f"Duplicate checksum entry: {name}")
        seen.add(name.casefold())
        listed[name] = digest.lower()

    zips = [n for n in listed if n.endswith("-portable.zip")]
    installers = [n for n in listed if n.endswith("-Setup.exe")]
    packages = {p.name for p in dist.iterdir()
                if p.is_file() and p.suffix.lower() in {".zip", ".exe"}}
    if (len(zips) != 1 or len(installers) != 1 or len(listed) != 2 or
            packages != set(listed) or
            zips[0].removesuffix("-portable.zip") != installers[0].removesuffix("-Setup.exe")):
        raise ValueError("Expected exactly one matching portable ZIP and installer EXE")
    for name in sorted(listed):
        with (dist / name).open("rb") as stream:
            if sha256(stream) != listed[name]:
                raise ValueError(f"Checksum mismatch: {name}")

    files = {path.relative_to(release).as_posix(): path
             for path in release.rglob("*") if path.is_file()}
    if not REQUIRED <= files.keys():
        raise ValueError(f"Release is missing required files: {sorted(REQUIRED - files.keys())}")
    with ZipFile(dist / zips[0]) as archive:
        members = {}
        member_keys = set()
        for entry in archive.infolist():
            name = entry.filename.replace(chr(92), "/").rstrip("/")
            parts = name.split("/")
            if any(not p or p in {".", ".."} or ":" in p for p in parts):
                raise ValueError(f"Unsafe archive entry: {entry.filename}")
            if entry.filename.endswith(("/", chr(92))):
                continue
            if name.casefold() in member_keys:
                raise ValueError(f"Duplicate archive entry: {name}")
            member_keys.add(name.casefold())
            members[name] = entry
        if members.keys() != files.keys():
            raise ValueError(f"Portable file list differs: missing={sorted(files.keys() - members.keys())}, "
                             f"extra={sorted(members.keys() - files.keys())}")
        for name, path in files.items():
            entry = members[name]
            if entry.file_size != path.stat().st_size:
                raise ValueError(f"Portable file size differs: {name}")
            with archive.open(entry) as actual, path.open("rb") as expected:
                if sha256(actual) != sha256(expected):
                    raise ValueError(f"Portable file differs: {name}")
    return len(files)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dist", type=Path, default=Path("dist"))
    parser.add_argument("--release", type=Path,
                        default=Path("build/windows/x64/runner/Release"))
    options = parser.parse_args()
    print(f"Verified installer and ZIP hashes; {verify(options.dist, options.release)} "
          "portable files match the compiled Windows bundle.")
