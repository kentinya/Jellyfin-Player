"""Compare the exact old and new Windows DLLs for certified HTTPS playback."""
import ctypes as c
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import hashlib
import os
from pathlib import Path
import re
import shutil
import ssl
import subprocess
import tempfile
from threading import Thread
import time
import urllib.request
from zipfile import ZipFile

from smoke_windows_candidate import DLL, Event
from smoke_windows_network_pair import MEDIA, OLD_HASH

OLD_URL = ("https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/"
           "20261204/mpv-dev-x86_64-20261204-git-97f1d50712.7z")
OLD_ARCHIVE = "eab23d8f7ccdc68e09c12372338a23fee8e279e6f74ddccc5b449cf2919ad201"
NEW_URL = ("https://github.com/mpv-player/mpv/releases/download/v0.42.0/"
           "libmpv-v0.42.0-x86_64-w64-mingw32-lgpl.zip")
NEW_ARCHIVE = "8e5f77430efc53ef175804ba6618527e3af0448a0dcabf04d3cc72659d1a6fce"
NEW_HASH = "94fb87247732c59915cd59808bc582e843a71c22214b7b6c1e5563aa8149cef4"
PUBLIC_SAMPLE = ("https://storage.googleapis.com/exoplayer-test-media-1/mkv/"
                 "android-screens-lavf-56.36.100-aac-avc-main-1280x720.mkv")


def stage(url, archive_hash, dll_hash, root):
    root.mkdir()
    archive = root / ("runtime.zip" if url.endswith(".zip") else "runtime.7z")
    with urllib.request.urlopen(url, timeout=80) as response:
        archive.write_bytes(response.read(80 * 1024 * 1024))
    if hashlib.sha256(archive.read_bytes()).hexdigest() != archive_hash:
        raise RuntimeError("Unexpected archive SHA-256")
    if archive.suffix == ".zip":
        with ZipFile(archive) as bundle:
            data = bundle.read(DLL)
    else:
        seven = shutil.which("7z.exe") or r"C:\Program Files\7-Zip\7z.exe"
        data = subprocess.run([seven, "e", "-so", str(archive), DLL],
                          timeout=45, check=True, capture_output=True).stdout
    if hashlib.sha256(data).hexdigest() != dll_hash:
        raise RuntimeError("Unexpected DLL SHA-256")
    dll = root / DLL
    dll.write_bytes(data)
    return dll


def decode(dll, url, *, ca=None, marker=False):
    from _ctypes import FreeLibrary

    lib = c.CDLL(str(dll))
    ptr, string, integer = c.c_void_p, c.c_char_p, c.c_int

    def export(name, result, *args):
        f = getattr(lib, name)
        f.restype, f.argtypes = result, args
        return f

    create = export("mpv_create", ptr)
    set_opt = export("mpv_set_option_string", integer, ptr, string, string)
    init = export("mpv_initialize", integer, ptr)
    command = export("mpv_command", integer, ptr, c.POINTER(string))
    wait = export("mpv_wait_event", c.POINTER(Event), ptr, c.c_double)
    get = export("mpv_get_property_string", ptr, ptr, string)
    free = export("mpv_free", None, ptr)
    destroy = export("mpv_terminate_destroy", None, ptr)
    handle = create()
    if not handle:
        raise RuntimeError("mpv_create failed")
    loaded, decoded = False, False
    try:
        values = {"config":"no", "vo":"null", "ao":"null", "hwdec":"no",
                  "length":"3", "tls-verify":"yes", "network-timeout":"8"}
        if ca is not None:
            values["tls-ca-file"] = str(ca)
        if marker:
            values["http-header-fields"] = "Authorization: Cinema-Synthetic"
        for name, val in values.items():
            if set_opt(handle, name.encode(), val.encode()) < 0:
                raise RuntimeError(f"Unsupported option: {name}")
        if init(handle) < 0:
            raise RuntimeError("mpv_initialize failed")
        if command(handle, (string * 3)(b"loadfile", url.encode(), None)) < 0:
            raise RuntimeError("mpv loadfile command failed")
        deadline = time.monotonic() + 17
        while time.monotonic() < deadline:
            evt = wait(handle, .1).contents
            if evt.event_id == 8:
                loaded = True
            if evt.event_id == 7:
                break
            if not loaded:
                continue
            width = get(handle, b"video-params/w")
            position = get(handle, b"time-pos")
            try:
                decoded = bool(width and c.string_at(width).isdigit() and
                               int(c.string_at(width)) > 0 and position and
                               float(c.string_at(position)) > .2)
            finally:
                for value in (width, position):
                    if value:
                        free(value)
            if decoded:
                return
        raise RuntimeError(f"No decoded video advancing in time; file-loaded={loaded}")
    finally:
        destroy(handle)
        FreeLibrary(lib._handle)


def run(root):
    old = stage(OLD_URL, OLD_ARCHIVE, OLD_HASH, root / "old")
    new = stage(NEW_URL, NEW_ARCHIVE, NEW_HASH, root / "official")
    openssl = shutil.which("openssl.exe") or r"C:\Program Files\Git\usr\bin\openssl.exe"
    cert, key = root / "test.pem", root / "test.key"
    subprocess.run([openssl,"req","-x509","-newkey","rsa:2048","-nodes","-days","1",
                    "-subj","/CN=localhost","-addext","subjectAltName=DNS:localhost,IP:127.0.0.1",
                    "-keyout",str(key),"-out",str(cert)], check=True, capture_output=True)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(cert, key)
    seen = []
    signed_path = "/clip.y4m?sample=a%2Fb%2Bc&key=second"
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass
        def do_GET(self):
            auth = self.headers.get("Authorization") == "Cinema-Synthetic"
            seen.append((self.path, self.server.server_port, auth))
            if self.path == "/redirect":
                self.send_response(302)
                self.send_header("Location", f"https://127.0.0.1:{cdn.server_port}{signed_path}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            if self.path not in {"/clip.y4m", signed_path}:
                return self.send_error(404)
            subrange = self.headers.get("Range")
            pos = 0
            if subrange:
                match = re.fullmatch(r"bytes=(\d+)-", subrange)
                if not match:
                    return self.send_error(416)
                pos = int(match[1])
            if not 0 <= pos < len(MEDIA):
                return self.send_error(416)
            self.send_response(206 if subrange else 200)
            if subrange:
                self.send_header("Content-Range", f"bytes {pos}-{len(MEDIA)-1}/{len(MEDIA)}")
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Type","video/x-yuv4mpeg")
            self.send_header("Content-Length", str(len(MEDIA)-pos))
            self.end_headers()
            try:
                self.wfile.write(MEDIA[pos:])
            except OSError:
                pass

    failures = []
    with ThreadingHTTPServer(("127.0.0.1",0), Handler) as origin, \
         ThreadingHTTPServer(("127.0.0.1",0), Handler) as cdn:
        for server in (origin, cdn):
            server.socket = tls.wrap_socket(server.socket, server_side=True)
            Thread(target=server.serve_forever, daemon=True).start()
        try:
            for label, dll in (("v1.0.2-native", old), ("official-v0.42.0", new)):
                for target, path in (("fixture-direct", "/clip.y4m"),
                                     ("fixture-cross-origin-302", "/redirect"),
                                     ("public-https", None)):
                    seen.clear()
                    try:
                        url = PUBLIC_SAMPLE if path is None else f"https://localhost:{origin.server_port}{path}"
                        decode(dll, url, ca=cert if path else None, marker=bool(path))
                        if path == "/redirect":
                            if not any(p == signed_path and port == cdn.server_port for p, port, _ in seen):
                                raise RuntimeError("Signed query was not preserved")
                            forwarded = any(port == cdn.server_port and auth for _, port, auth in seen)
                            print(f"RESULT {label} cross-origin synthetic Authorization forwarded={forwarded}")
                        print(f"RESULT {label} {target}: PASS decoded video and advancing clock", flush=True)
                    except Exception as e:
                        msg = f"RESULT {label} {target}: FAIL {e}"
                        print(msg, flush=True)
                        failures.append(msg)
        finally:
            origin.shutdown()
            cdn.shutdown()
    if failures:
        raise RuntimeError("\n".join(failures))


if __name__ == "__main__":
    if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true":
        raise RuntimeError("Only run in isolated Windows CI")
    with tempfile.TemporaryDirectory(prefix="cinema-https-") as folder:
        run(Path(folder))
