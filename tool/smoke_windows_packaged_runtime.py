"""Open the actual portable ZIP and exercise its Flutter and native output."""
import json
import os
from pathlib import Path
import tempfile
from zipfile import ZipFile

from validate_windows_runtime import DLL, DLL_HASH, OLD_OPTIONALS, fixture, hash_file, play


def main():
    if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true":
        raise RuntimeError("Use a disposable Windows GitHub Actions runner")
    archive, = Path("dist").glob("*-portable.zip")
    with tempfile.TemporaryDirectory(prefix="cinema-portable-") as temp:
        root = Path(temp)
        bundle = root / "portable"
        with ZipFile(archive) as packaged:
            packaged.extractall(bundle)
        if hash_file(bundle / DLL) != DLL_HASH:
            raise RuntimeError("Portable archive contains the wrong libmpv")
        if any((bundle / name).exists() for name in OLD_OPTIONALS):
            raise RuntimeError("Portable archive still contains old ANGLE companions")
        for output, bits in (("texture", 8), ("texture", 10), ("d3d11", 10)):
            clip = root / f"{output}-{bits}.y4m"
            fixture(clip, bits)
            report = play(bundle, clip, clip.with_suffix(".json"), output)
            print(f"packaged-{output}-{bits}bit: {json.dumps(report)}", flush=True)
            pix = report.get("pixelFormat")
            if not report.get("ok") or pix != ("yuv420p10" if bits == 10 else "yuv420p"):
                raise RuntimeError("Packaged Windows renderer did not play its fixture")
            origins = report.get("modules", {})
            if (origins.get(DLL) != ["bundle"] or
                    origins.get("d3dcompiler_47.dll") != ["Windows System32"]):
                raise RuntimeError("Unexpected loaded runtime DLL origin")


if __name__ == "__main__":
    main()
