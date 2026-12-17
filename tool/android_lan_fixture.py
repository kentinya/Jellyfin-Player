"""A local test-only Jellyfin-shaped API and a seekable H.264/AAC MP4."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import re
import sys

MOVIE = Path(sys.argv[1]).read_bytes()
TRACKS = [
    {"Type":"Video", "Index":0, "Codec":"h264", "Profile":"Main",
     "VideoRangeType":"SDR", "Width":320, "Height":180, "BitDepth":8},
    {"Type":"Audio", "Index":1, "Codec":"aac", "Channels":2, "IsDefault":True},
]


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def finish_json(self, payload):
        data = json.dumps(payload).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        if self.headers.get("Content-Length"):
            self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/jellyfin/Users/AuthenticateByName":
            print("FIXTURE: login", flush=True)
            return self.finish_json({"User":{"Id":"ci-user"},"AccessToken":"ci-token"})
        if self.path.startswith("/jellyfin/Items/movie/PlaybackInfo?"):
            if 'Token="ci-token"' not in self.headers.get("Authorization",""):
                return self.send_error(401)
            print("FIXTURE: PlaybackInfo", flush=True)
            return self.finish_json({"PlaySessionId":"session","MediaSources":[{
                "Id":"source","Container":"mp4","Bitrate":1000000,
                "SupportsDirectPlay":True,"SupportsDirectStream":False,
                "DefaultAudioStreamIndex":1,"MediaStreams":TRACKS,
            }]})
        self.send_error(404)

    def do_GET(self):
        if not self.path.startswith("/jellyfin/Videos/movie/stream?"):
            return self.send_error(404)
        if 'Token="ci-token"' not in self.headers.get("Authorization",""):
            return self.send_error(401)
        start, end = 0, len(MOVIE) - 1
        range_header = self.headers.get("Range")
        if range_header:
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", range_header)
            if not match:
                return self.send_error(416)
            start = int(match[1])
            end = min(end, int(match[2])) if match[2] else end
        if not 0 <= start <= end:
            return self.send_error(416)
        print(f"FIXTURE: stream {'range' if range_header else 'full'}", flush=True)
        self.send_response(206 if range_header else 200)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Length", str(end - start + 1))
        if range_header:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(MOVIE)}")
        self.end_headers()
        try:
            self.wfile.write(MOVIE[start:end+1])
        except OSError:
            pass


ThreadingHTTPServer(("127.0.0.1", 18189), Handler).serve_forever()
