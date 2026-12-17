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

def compatibility_modules(pid, bundle):
    # Report only DLL origin classes, not the runner's paths.
    import ctypes as c
    from ctypes import wintypes as w

    kernel = c.WinDLL("kernel32", use_last_error=True)
    psapi = c.WinDLL("psapi", use_last_error=True)
    kernel.OpenProcess.argtypes = [w.DWORD, w.BOOL, w.DWORD]
    kernel.OpenProcess.restype = w.HANDLE
    kernel.CloseHandle.argtypes = [w.HANDLE]
    psapi.EnumProcessModulesEx.argtypes = [w.HANDLE, c.POINTER(w.HANDLE), w.DWORD,
                                           c.POINTER(w.DWORD), w.DWORD]
    psapi.GetModuleFileNameExW.argtypes = [w.HANDLE, w.HMODULE, w.LPWSTR, w.DWORD]
    psapi.GetModuleFileNameExW.restype = w.DWORD
    handle = kernel.OpenProcess(0x0400 | 0x0010, False, pid)  # Query + read for module list.
    if not handle:
        return {"error": f"OpenProcess: {c.get_last_error()}"}
    try:
        table = (w.HANDLE * 1024)()
        needed = w.DWORD()
        if not psapi.EnumProcessModulesEx(handle, table, c.sizeof(table), c.byref(needed), 0x02):
            return {"error": f"EnumProcessModulesEx: {c.get_last_error()}"}
        if needed.value > c.sizeof(table):
            return {"error": "module list exceeded capture limit"}
        system32 = (Path(os.environ["SystemRoot"]) / "System32").resolve()
        expected = {"libmpv-2.dll", "libegl.dll", "libglesv2.dll", *OLD_OPTIONALS.keys()}
        selected = {}
        for module in table[:needed.value // c.sizeof(w.HANDLE)]:
            buffer = c.create_unicode_buffer(32768)
            size = psapi.GetModuleFileNameExW(handle, module, buffer, len(buffer))
            if not size or size >= len(buffer):
                continue
            path = Path(buffer.value)
            name = path.name.lower()
            if name in expected:
                folder = path.parent.resolve()
                origin = "bundle" if folder == bundle.resolve() else "Windows System32" if folder == system32 else "other"
                selected.setdefault(name, set()).add(origin)
        return {name: sorted(origins) for name, origins in selected.items()}
    finally:
        kernel.CloseHandle(handle)

def play(bundle, picture, out, mode):
    env = os.environ | {
        "CINEMA_CI_PROBE_DLL": str(bundle / DLL),
        "CINEMA_CI_PROBE_MEDIA": str(picture),
        "CINEMA_CI_PROBE_RESULT": str(out),
        "CINEMA_CI_PROBE_OUTPUT": mode,
        "CINEMA_CI_PROBE_SNAPSHOT": "1",
    }
    with subprocess.Popen([str(bundle / PLAYER)], cwd=bundle, env=env) as process:
        try:
            until = time.monotonic() + 35
            while time.monotonic() < until:
                if out.is_file():
                    try:
                        report = json.loads(out.read_text(encoding="utf-8"))
                        report["modules"] = compatibility_modules(process.pid, bundle)
                        return report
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

# Trial only: retain the two version-traced ANGLE DLLs. Let Windows provide
# D3DCompiler and require the exact old optional files before removing them
# from the disposable copy. This does not change installed app resources.
OLD_OPTIONALS = {
    "d3dcompiler_47.dll": "5653bc7b0e2701561464ef36602ff6171c96bffe96e4c3597359cd7addcba88a",
    "vk_swiftshader.dll": "4f33eea716491972cb1ad123a78acef485f852581130d3f3a98a1981009004f2",
    "vulkan-1.dll": "3be9a95dd9019aa1aca47ade26f5c1c7c0047f3cf6f633d586c9ec0d3b459566",
    "zlib.dll": "82d5bf175cf882ac9afc1558b416e674606d055966bc09529076b28a498fc0e4",
}

def trim_angle_trial(bundle):
    for name, digest in OLD_OPTIONALS.items():
        if hash_file(bundle / name) != digest:
            raise RuntimeError(f"Unexpected ANGLE companion file: {name}")
    for name in OLD_OPTIONALS:
        (bundle / name).unlink()
    system_compiler = Path(os.environ["SystemRoot"]) / "System32" / "d3dcompiler_47.dll"
    print(f"OS compiler present (no app-local copy installed): {system_compiler.is_file()}", flush=True)

def run(release, *, minimal_angle=False):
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
        variants = (old, alternate)
        if minimal_angle:
            slim = root / "audited-runtime-reduced-angle"
            shutil.copytree(alternate, slim)
            trim_angle_trial(slim)
            variants = (alternate, slim)
        actual = {}
        for mode, depth in (("texture", 8), ("texture", 10), ("d3d11", 10)):
            clip = root / f"split-{depth}.y4m"
            fixture(clip, depth)
            for bundle in variants:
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
    p.add_argument("--minimal-angle", action="store_true", help="Compare sampled full and reduced ANGLE layouts")
    options = p.parse_args()
    if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true":
        p.error("Use a disposable Windows GitHub Actions runner")
    run(options.release.resolve(), minimal_angle=options.minimal_angle)
