"""A/B the exact bundled runtimes in an isolated Windows Flutter rendering probe."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import time
import urllib.request

from smoke_windows_candidate import ARCHIVE, ARCHIVE_HASH, BASE, DLL, DLL_HASH, verify

PLAYER = "jellyfin_universal_player.exe"

def hash_file(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()

def fixture(path, depth):
    width, height = 160, 90
    if depth == 10:
        tag = "420p10"
        left, right, neutral = (struct.pack("<H", value) for value in (64, 940, 512))
    elif depth == 8:
        tag = "420jpeg"
        left, right, neutral = (bytes([value]) for value in (16, 235, 128))
    else:
        raise ValueError(f"Unknown bit depth: {depth}")
    with path.open("wb") as stream:
        stream.write(f"YUV4MPEG2 W{width} H{height} F24:1 Ip A1:1 C{tag}\n".encode())
        frame = ((left * (width // 2) + right * (width // 2)) * height +
                 neutral * (width * height // 2))
        for _ in range(72):
            stream.write(b"FRAME\n")
            stream.write(frame)

def download_candidate(folder):
    archive = folder / ARCHIVE
    with urllib.request.urlopen(BASE + ARCHIVE, timeout=40) as response:
        payload = response.read(11_100_001)
    verify(payload, ARCHIVE_HASH)
    archive.write_bytes(payload)
    seven = shutil.which("7z") or shutil.which("7za")
    if not seven:
        raise RuntimeError("7-Zip is required")
    result = subprocess.run([seven, "e", "-so", str(archive), DLL], check=True,
                            capture_output=True, timeout=25)
    verify(result.stdout, DLL_HASH)
    return result.stdout

def play(bundle, picture, out, mode):
    env = os.environ | {
        "CINEMA_CI_PROBE_DLL": str(bundle / DLL),
        "CINEMA_CI_PROBE_MEDIA": str(picture),
        "CINEMA_CI_PROBE_RESULT": str(out),
        "CINEMA_CI_PROBE_OUTPUT": mode,
    }
    with subprocess.Popen([str(bundle / PLAYER)], cwd=bundle, env=env) as process:
        try:
            until = time.monotonic() + 35
            while time.monotonic() < until:
                if out.is_file():
                    try:
                        return json.loads(out.read_text(encoding="utf-8"))
                    except (OSError, ValueError):
                        pass
                if process.poll() is not None:
                    raise RuntimeError(f"App stopped before playback report: {process.returncode}")
                time.sleep(0.20)
            raise TimeoutError("App did not produce the playback report within 35 seconds")
        finally:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=10)

def run(release):
    # Transient copies only; never swap in the published bundle or upload them.
    with tempfile.TemporaryDirectory(prefix="cinema-runtime-ab-") as temp:
        root = Path(temp)
        admitted = hash_file(release / DLL)
        if admitted != "c9df787df3da482524d5156819b5dbd348fc7daa9b93f2d35f5dad234b1eb1ea":
            raise RuntimeError("The A/B baseline is not the documented default libmpv")
        old = root / "bundled-runtime"
        alternate = root / "audited-runtime"
        shutil.copytree(release, old)
        shutil.copytree(release, alternate)
        (alternate / DLL).write_bytes(download_candidate(root))
        actual = {}
        for mode, depth in (("texture", 8), ("texture", 10), ("d3d11", 10)):
            clip = root / f"split-{depth}.y4m"
            fixture(clip, depth)
            for bundle in (old, alternate):
                label = f"{bundle.name}-{mode}-{depth}bit"
                try:
                    report = play(bundle, clip, root / f"{label}.json", mode)
                except (RuntimeError, TimeoutError, OSError) as exc:
                    report = {"ok": False, "error": str(exc)}
                print(f"{label}: {json.dumps(report)}", flush=True)
                actual[label] = report
        if hash_file(release / DLL) != admitted:
            raise RuntimeError("The default Windows bundle was modified")
        for label, recorded in actual.items():
            color_format = str(recorded.get("pixelFormat", ""))
            depth_ok = "10" in color_format if label.endswith("-10bit") else "10" not in color_format
            if not recorded.get("ok") or not depth_ok:
                raise RuntimeError(f"Candidate comparison failed at {label}: {recorded}")
        print("Both exact runtimes rendered synthetic video via Flutter texture and native D3D11/WARP.", flush=True)

if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--release", type=Path, default=Path("build/windows/x64/runner/Release"))
    options = p.parse_args()
    if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true":
        p.error("Use a disposable Windows GitHub Actions runner")
    run(options.release.resolve())
