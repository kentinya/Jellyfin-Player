"""Isolated Jellyfin-shaped API serving a seekable synthetic video."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import re
import sys

MOVIE_PATH = Path(sys.argv[1])
MOVIE = MOVIE_PATH.read_bytes()
MAIN10 = MOVIE_PATH.suffix == ".mkv"
TRACKS = [
    {"Type":"Video", "Index":0, "Codec":"h264", "Profile":"Main",
     "VideoRangeType":"SDR", "Width":320, "Height":180, "BitDepth":8},
    {"Type":"Audio", "Index":1, "Codec":"aac", "Channels":2, "IsDefault":True},
]
if MAIN10:
    TRACKS = [
        {"Type":"Video", "Index":0, "Codec":"hevc", "Profile":"Main 10",
         "VideoRangeType":"SDR", "Width":1920, "Height":960, "BitDepth":10,
         "AverageFrameRate":23.976, "BitRate":11000000},
        {"Type":"Audio", "Index":1, "Codec":"eac3", "Channels":6, "IsDefault":True},
        {"Type":"Subtitle", "Index":2, "Codec":"subrip", "IsDefault":True},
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
        body = {}
        if self.headers.get("Content-Length"):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path == "/jellyfin/Users/AuthenticateByName":
            print("FIXTURE: login", flush=True)
            return self.finish_json({"User":{"Id":"ci-user"},"AccessToken":"ci-token"})
        if self.path.startswith("/jellyfin/Items/movie/PlaybackInfo?"):
            if 'Token="ci-token"' not in self.headers.get("Authorization",""):
                return self.send_error(401)
            print("FIXTURE: PlaybackInfo", flush=True)
            if MAIN10:
                profiles = body.get("DeviceProfile", {}).get("DirectPlayProfiles", [])
                if not any(p.get("Container") == "mkv" and
                           "hevc" in p.get("VideoCodec", "").split(",") and
                           "eac3" in p.get("AudioCodec", "").split(",") for p in profiles):
                    return self.finish_json({"ErrorCode": "NoCompatibleStream"})
            return self.finish_json({"PlaySessionId":"session","MediaSources":[{
                "Id":"source","Container":"mkv" if MAIN10 else "mp4","Bitrate":11000000 if MAIN10 else 1000000,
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
        self.send_header("Content-Type", "video/x-matroska" if MAIN10 else "video/mp4")
        self.send_header("Content-Length", str(end - start + 1))
        if range_header:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(MOVIE)}")
        self.end_headers()
        try:
            self.wfile.write(MOVIE[start:end+1])
        except OSError:
            pass


ThreadingHTTPServer(("127.0.0.1", 18189), Handler).serve_forever()
