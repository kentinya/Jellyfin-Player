"""Opt-in ABI/decode check for a traceable Windows libmpv; never publishes or replaces production files."""
import argparse
import ctypes
import hashlib
from pathlib import Path
import platform
import shutil
import struct
import subprocess
import tempfile
import time
import urllib.request
import wave

BASE = "https://github.com/immuch360/libmpv-builds/releases/download/libmpv-windows-20261113-2/"
ARCHIVE = "mpv-dev-x86_64-20261113-git-0b7ed67.7z"
ARCHIVE_HASH = "c774ffc6b8891e3891cfc62550c9553e402881311ee44751f06691e5b869aeaf"
DLL_HASH = "899856586476c8ae8b6d5f781196458cca251f1427717742ee232a1299a948a5"
DLL = "libmpv-2.dll"

def verify(data, expected):
    if hashlib.sha256(data).hexdigest() != expected:
        raise RuntimeError("Pinned native asset hash mismatch")

class Event(ctypes.Structure):
    _fields_ = [("event_id", ctypes.c_int), ("error", ctypes.c_int),
                ("reply_userdata", ctypes.c_uint64), ("data", ctypes.c_void_p)]

class EndFile(ctypes.Structure):
    _fields_ = [("reason", ctypes.c_int), ("error", ctypes.c_int)]

def smoke(dll, audio, *, video=False):
    if platform.system() != "Windows" or ctypes.sizeof(ctypes.c_void_p) != 8:
        raise RuntimeError("The ABI/decode smoke requires 64-bit Windows Python")
    from _ctypes import FreeLibrary

    lib = ctypes.CDLL(str(dll))
    try:
        smoke_loaded(lib, audio, video=video)
    finally:
        # Windows won't let TemporaryDirectory remove a mapped DLL.
        FreeLibrary(lib._handle)

def smoke_loaded(lib, audio, *, video=False):
    ptr, string, integer = ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int

    def export(name, result, *args):
        f = getattr(lib, name)
        f.restype, f.argtypes = result, args
        return f

    api = export("mpv_client_api_version", ctypes.c_ulong)()
    if api >> 16 != 2:
        raise RuntimeError(f"Unexpected mpv client API: {api:#x}")
    create = export("mpv_create", ptr)
    set_option = export("mpv_set_option_string", integer, ptr, string, string)
    initialize = export("mpv_initialize", integer, ptr)
    command = export("mpv_command", integer, ptr, ctypes.POINTER(string))
    wait_event = export("mpv_wait_event", ctypes.POINTER(Event), ptr, ctypes.c_double)
    destroy = export("mpv_terminate_destroy", None, ptr)
    for symbol in ("mpv_get_property", "mpv_render_context_create", "mpv_render_context_free"):
        getattr(lib, symbol)
    handle = create()
    if not handle:
        raise RuntimeError("Cannot create candidate mpv context")
    try:
        for option, value in ((b"config", b"no"), (b"ao", b"null"),
                              (b"vid", b"auto" if video else b"no"),
                              (b"vo", b"null"), (b"load-scripts", b"no"),
                              (b"http-header-fields", b"X-Cinema-Test: network-smoke")):
            if set_option(handle, option, value) < 0:
                raise RuntimeError(f"Cannot set {option!r} on candidate")
        if initialize(handle) < 0:
            raise RuntimeError("Cannot initialize candidate libmpv")
        args = (string * 3)(b"loadfile", str(audio).encode("utf-8"), None)
        if command(handle, args) < 0:
            raise RuntimeError("Candidate could not open synthetic media")
        loaded = False
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            event = wait_event(handle, 0.25).contents
            if event.event_id == 8:  # MPV_EVENT_FILE_LOADED
                loaded = True
            elif event.event_id == 7:  # MPV_EVENT_END_FILE
                end = ctypes.cast(event.data, ctypes.POINTER(EndFile)).contents
                if not loaded or end.reason != 0 or end.error < 0:
                    raise RuntimeError(f"Decode did not reach clean EOF: {end.reason}/{end.error}")
                print(f"Candidate mpv client API {api >> 16}.{api & 0xFFFF}; synthetic media reached EOF.")
                return
        raise RuntimeError("Timed out waiting for candidate PCM decode")
    finally:
        destroy(handle)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--archive", type=Path, help="Local copy of the exact 7z instead of downloading")
    source.add_argument("--dll", type=Path, help="Test an already staged Windows libmpv DLL")
    parser.add_argument("--verify-only", action="store_true", help="Verify archive and DLL SHA256 without loading")
    args = parser.parse_args()
    if args.dll:
        if args.verify_only:
            parser.error("--verify-only requires the pinned candidate archive")
        with tempfile.TemporaryDirectory(prefix="cinema-mpv-smoke-") as working:
            smoke_pcm(args.dll.resolve(strict=True), Path(working))
        return
    tool = shutil.which("7z") or shutil.which("7za")
    if tool is None:
        raise RuntimeError("7-Zip executable (7z or 7za) is required")
    with tempfile.TemporaryDirectory(prefix="cinema-mpv-candidate-") as working:
        folder = Path(working)
        archive = args.archive.resolve() if args.archive else folder / ARCHIVE
        if not args.archive:
            with urllib.request.urlopen(BASE + ARCHIVE, timeout=30) as reply:
                data = reply.read(11_100_001)
            verify(data, ARCHIVE_HASH)
            archive.write_bytes(data)
        verify(archive.read_bytes(), ARCHIVE_HASH)
        result = subprocess.run([tool, "e", "-so", str(archive), DLL], check=True,
                                capture_output=True, timeout=30)
        verify(result.stdout, DLL_HASH)
        print(f"Verified pinned candidate archive and exact {DLL}.")
        if args.verify_only:
            return
        dll = folder / DLL
        dll.write_bytes(result.stdout)
        smoke_pcm(dll, folder)


def smoke_pcm(dll, folder):
    audio = folder / "synthetic.wav"
    with wave.open(str(audio), "wb") as stream:
        stream.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        stream.writeframes(struct.pack("<h", 64) * 4000)
    smoke(dll, audio)

if __name__ == "__main__":
    main()
