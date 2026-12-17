"""Stage the pinned, source-backed Windows runtime before creating packages."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile
import urllib.request

from smoke_windows_candidate import ARCHIVE, ARCHIVE_HASH, BASE, DLL, DLL_HASH, verify
from validate_windows_runtime import OLD_OPTIONALS, hash_file

BASELINE_MPV = "c9df787df3da482524d5156819b5dbd348fc7daa9b93f2d35f5dad234b1eb1ea"


def prepare(release, *, archive=None):
    player = release / "jellyfin_universal_player.exe"
    if not player.is_file():
        raise ValueError("Expected compiled Windows runner")
    mpv = release / DLL
    current = hash_file(mpv)
    if current not in (BASELINE_MPV, DLL_HASH):
        raise ValueError("Unexpected libmpv in Windows build")
    for name, digest in OLD_OPTIONALS.items():
        path = release / name
        if (current == BASELINE_MPV or path.exists()) and hash_file(path) != digest:
            raise ValueError(f"Unexpected ANGLE companion: {name}")
    seven = shutil.which("7z") or shutil.which("7za")
    if not seven:
        raise ValueError("7-Zip executable is required on PATH")
    with tempfile.TemporaryDirectory(prefix="cinema-windows-runtime-") as tmp:
        folder = Path(tmp)
        if archive is None:
            archive = folder / ARCHIVE
            with urllib.request.urlopen(BASE + ARCHIVE, timeout=40) as response:
                archive.write_bytes(response.read(11_100_001))
        verify(archive.read_bytes(), ARCHIVE_HASH)
        native = subprocess.run([seven, "e", "-so", str(archive), DLL],
                                check=True, capture_output=True, timeout=30).stdout
        verify(native, DLL_HASH)
        subprocess.run([seven, "x", "-y", f"-o{folder / 'notices'}", str(archive),
                        "licenses/*", "BUILDINFO.txt"], check=True, timeout=30)
        notices = folder / "notices"
        licenses = notices / "licenses"
        if not (notices / "BUILDINFO.txt").is_file() or not (licenses / "ffmpeg" / "COPYING.LGPLv3").is_file():
            raise ValueError("Missing upstream native license texts or build information")
        dest = release / "third_party" / "windows" / "libmpv"
        shutil.copytree(notices, dest, dirs_exist_ok=True)
        mpv.write_bytes(native)
        for name in OLD_OPTIONALS:
            (release / name).unlink(missing_ok=True)
    print("Pinned libmpv and its notices staged; app-local ANGLE companions omitted.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release", type=Path)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    prepare(args.release.resolve(), archive=args.archive)
