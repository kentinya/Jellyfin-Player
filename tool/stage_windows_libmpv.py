"""Replace Flutter's Windows libmpv with the pinned official x64 GPL build."""
from hashlib import file_digest
from pathlib import Path
from shutil import copyfileobj
from tempfile import TemporaryDirectory
from urllib.request import urlopen
from zipfile import ZipFile


ARCHIVE = "libmpv-v0.42.0-x86_64-w64-mingw32-gpl.zip"
URL = f"https://github.com/mpv-player/mpv/releases/download/v0.42.0/{ARCHIVE}"
ARCHIVE_HASH = "b99e0d183024ae479d1b36a93fa262c0297dfb025b99715b98da377ffb6c2913"
DLL = "libmpv-2.dll"
DLL_HASH = "59d68b9670699b30d2c3d47bd29b1856dbde92ade136fa57711413a5c3e07b10"


def stage(release):
    if not (release / "jellyfin_universal_player.exe").is_file():
        raise ValueError("Expected the compiled Windows runner before staging libmpv")
    with TemporaryDirectory(prefix="official-libmpv-", dir=release) as working:
        working = Path(working)
        archive = working / ARCHIVE
        with urlopen(URL, timeout=60) as response, archive.open("wb") as output:
            copyfileobj(response, output)
        with archive.open("rb") as source:
            if file_digest(source, "sha256").hexdigest() != ARCHIVE_HASH:
                raise ValueError("Official libmpv archive checksum mismatch")
        with ZipFile(archive) as bundle:
            dll = working / DLL
            with bundle.open(DLL) as source, dll.open("wb") as output:
                copyfileobj(source, output)
            license_text = bundle.read("LICENSE.GPL")
        with dll.open("rb") as source:
            if file_digest(source, "sha256").hexdigest() != DLL_HASH:
                raise ValueError("Official libmpv DLL checksum mismatch")
        notices = release / "third_party" / "windows"
        notices.mkdir(parents=True, exist_ok=True)
        (notices / "libmpv-LICENSE.GPL").write_bytes(license_text)
        dll.replace(release / DLL)
    print(f"Staged official mpv v0.42.0 x64 GPL: {DLL_HASH}  {DLL}")


if __name__ == "__main__":
    import sys

    stage(Path(sys.argv[1]))
