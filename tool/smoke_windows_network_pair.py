"""Compare the original and candidate libmpv against one local HTTP video."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
from threading import Thread

from smoke_windows_candidate import DLL_HASH, smoke, verify

OLD_HASH = "c9df787df3da482524d5156819b5dbd348fc7daa9b93f2d35f5dad234b1eb1ea"
FRAME = b"FRAME\n" + (bytes([32]) * (160 * 90) + bytes([128]) * (160 * 90 // 2))
MEDIA = b"YUV4MPEG2 W160 H90 F24:1 Ip A1:1 C420jpeg\n" + FRAME * 24


def check(old, new):
    verify(old.read_bytes(), OLD_HASH)
    verify(new.read_bytes(), DLL_HASH)
    seen = []

    class Stream(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            seen.append((self.path, self.headers.get("X-Cinema-Test")))
            if self.path == "/redirect":
                self.send_response(302)
                self.send_header("Location", "/video.y4m")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            if self.path != "/video.y4m":
                return self.send_error(404)
            start = 0
            value = self.headers.get("Range")
            if value and value.startswith("bytes="):
                start = int(value[6:].split("-", 1)[0])
            if start >= len(MEDIA):
                return self.send_error(416)
            self.send_response(206 if value else 200)
            if value:
                self.send_header("Content-Range",
                                 f"bytes {start}-{len(MEDIA) - 1}/{len(MEDIA)}")
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(len(MEDIA) - start))
            self.send_header("Content-Type", "video/x-yuv4mpeg")
            self.end_headers()
            try:
                self.wfile.write(MEDIA[start:])
            except OSError:
                pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Stream) as server:
        process = Thread(target=server.serve_forever, daemon=True)
        process.start()
        try:
            failures = []
            for label, dll in (("bundled before replacement", old), ("candidate", new)):
                for path in ("/video.y4m", "/redirect"):
                    seen.clear()
                    try:
                        smoke(dll, f"http://127.0.0.1:{server.server_port}{path}", video=True)
                        required = {path, "/video.y4m"}
                        if {p for p, auth in seen if auth == "network-smoke"} != required:
                            raise RuntimeError("Expected authorized source and redirect were not observed")
                    except Exception as exc:
                        failures.append(f"{label} {path}: {exc}")
                    else:
                        print(f"PASS {label} {path}: video opened and reached EOF", flush=True)
            if failures:
                raise RuntimeError("\n".join(failures))
        finally:
            server.shutdown()
            process.join(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("old", type=Path)
    parser.add_argument("new", type=Path)
    opts = parser.parse_args()
    if os.name != "nt" or os.environ.get("GITHUB_ACTIONS") != "true":
        parser.error("Requires an isolated Windows GitHub Actions runner")
    check(opts.old, opts.new)
