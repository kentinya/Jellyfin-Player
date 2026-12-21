import http.server, json, os, pathlib, re, subprocess, sys, time, urllib.parse, xml.etree.ElementTree as ET
from io import BytesIO
P = pathlib.Path(os.environ["RUNNER_TEMP"]) / "android-smoke"
P.mkdir(exist_ok=True)
TRACE = P / "fixture.jsonl"
CASE = os.environ.get("SMOKE_CASE", "h264")
MEDIA = P / ("sample.webm" if CASE == "0002" else "sample.mp4")
TYPE = "video/webm" if CASE == "0002" else "video/mp4"
APP = "app.jellyfincinema.jellyfin_cinema_mobile.surfacepreview"
NAME = "CI Original Fixture"
MID = "fixture"
UID = "smoke-user"
TRACKS = [
    dict(Type="Video", Codec="h264", Profile="High", BitDepth=8, VideoRangeType="SDR", Width=480, Height=270, Index=0),
    dict(Type="Audio", Codec="aac", Channels=1, SampleRate=48000, Index=1),
]
SOURCE = dict(Id=MID, Container="mp4", SupportsDirectPlay=True, SupportsDirectStream=False,
              Bitrate=200000, MediaStreams=TRACKS, RunTimeTicks=450000000, DirectStreamUrl=None)
if CASE != "h264":
    high = CASE in ("0001", "0002")
    width, height = (240, 240) if high else (960, 540)
    TRACKS[:] = [dict(Type="Video", Codec="av1", Profile="High" if high else "Main",
                     BitDepth=8, VideoRangeType="SDR", Width=width, Height=height, Index=0)]
    SOURCE.update(Container="webm" if CASE == "0002" else "mp4", RunTimeTicks=400000)
MOVIE = dict(Id=MID, Name=NAME, Type="Movie", RunTimeTicks=SOURCE["RunTimeTicks"], MediaSources=[SOURCE])
LIB = dict(Id="movies", Name="Test Movies", Type="CollectionFolder", CollectionType="movies", IsFolder=True)
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def reply(self, data, code=200, content_type="application/json", headers=None):
        data = json.dumps(data).encode() if not isinstance(data, bytes) else data
        self.send_response(code); self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        for k,v in (headers or {}).items(): self.send_header(k,v)
        self.end_headers()
        if self.command != "HEAD":
            try: self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError): pass
    def event(self, **v):
        with TRACE.open("a") as f: print(json.dumps(v),file=f)
    def do_POST(self):
        path=urllib.parse.urlsplit(self.path).path.lower()
        data=json.loads(self.rfile.read(int(self.headers.get("Content-Length","0"))) or b"{}")
        if path.endswith("/authenticatebyname"):
            self.reply(dict(User=dict(Id=UID,Name="smoke"),AccessToken="fixture-local-only"));return
        if path.endswith("/playbackinfo"):
            profile=data.get("DeviceProfile",{})
            self.event(type="negotiation", fixed=profile.get("Name")=="Jellyfin Cinema Android · Original",
                       transcode=data.get("EnableTranscoding"), remux=data.get("EnableDirectStream"),
                       direct=data.get("EnableDirectPlay"), codec_profiles=profile.get("CodecProfiles"))
            self.reply(dict(PlaySessionId="fixture-session",MediaSources=[SOURCE]));return
        if "/sessions/playing" in path:
            self.event(type="session", position=data.get("PositionTicks"), method=data.get("PlayMethod"))
        self.reply({})
    def do_GET(self):
        path=urllib.parse.urlsplit(self.path).path.lower()
        if path.startswith("/videos/") and "/stream" in path:
            full=MEDIA.read_bytes()
            s,e=0,len(full)-1
            match=re.fullmatch(r"bytes=(\d+)-(\d*)",self.headers.get("Range",""))
            if match:
                s=int(match[1]); e=min(e,int(match[2])) if match[2] else e
                if s>e:
                    self.reply(b"",416,TYPE,{"Content-Range":"bytes */"+str(len(full))});return
            self.event(type="media",range=bool(match),bytes=e-s+1)
            heads={"Accept-Ranges":"bytes"}
            if match: heads["Content-Range"]=f"bytes {s}-{e}/{len(full)}"
            self.reply(full[s:e+1],206 if match else 200,TYPE,heads);return
        if path.endswith("/public"):
            self.reply(dict(ServerName="Local Jellyfin fixture",Id="fixture-server",Version="10.11.0"));return
        if "/images/" in path:
            self.reply({},404);return
        if path.endswith("/views") or path.endswith("/userviews"):
            self.reply(dict(Items=[LIB],TotalRecordCount=1));return
        if path.endswith("/playbackinfo"):
            self.reply(dict(MediaSources=[SOURCE]));return
        if path.endswith("/items/"+MID):
            self.reply(MOVIE);return
        if path.endswith("/latest"):
            self.reply([MOVIE]);return
        if path.endswith("/items") or "/resume" in path:
            self.reply(dict(Items=[MOVIE],TotalRecordCount=1));return
        self.reply(dict(Items=[]))
    do_HEAD=do_GET
def adb(*args, timeout=25):
    return subprocess.check_output(["adb",*args],timeout=timeout)
def shell(*args):
    return adb("shell",*args)
def ui():
    shell("uiautomator","dump","/sdcard/cinema-smoke.xml")
    raw=shell("cat","/sdcard/cinema-smoke.xml")
    (P/"last-ui.xml").write_bytes(raw)
    return ET.fromstring(raw)
def nodes(label):
    return [n for n in ui().iter("node") if any(label in n.get(k,"") for k in ("text","content-desc","hint"))]
def tap(label, exact=False):
    until=time.monotonic()+40
    while time.monotonic()<until:
        try:
            cand=nodes(label)
            if exact: cand=[n for n in cand if any(n.get(k)==label for k in ("text","content-desc","hint"))]
            if not cand: time.sleep(0.5);continue
            n=cand[0]; x,y,z,w=map(int,re.findall(r"\d+",n.get("bounds","")))
            shell("input","tap",str((x+z)//2),str((y+w)//2));return
        except (subprocess.SubprocessError,ET.ParseError): time.sleep(0.5)
    raise AssertionError("missing UI control "+label)
def tap_login_field(index, password=False):
    deadline=time.monotonic()+35
    while time.monotonic()<deadline:
        try:
            current = list(ui().iter("node"))
            if any("Pixel Launcher isn't responding" in n.get("text","") for n in current):
                tap("Close app", exact=True)
                shell("am","start","-W","-n",APP+"/app.jellyfincinema.jellyfin_cinema_mobile.MainActivity")
                continue
            fields=[n for n in current
                    if n.get("package")==APP and
                    n.get("class")=="android.widget.EditText" and
                    n.get("enabled")=="true"]
            if len(fields)==3 and ((fields[index].get("password")=="true")==password):
                x,y,z,w=map(int,re.findall(r"\d+",fields[index].get("bounds","")))
                shell("input","tap",str((x+z)//2),str((y+w)//2));return
        except (subprocess.SubprocessError,ET.ParseError):
            pass
        time.sleep(.4)
    raise AssertionError("login fields not available")
def screenshot(name="screen"):
    data=adb("exec-out","screencap","-p")
    (P/(name+".png")).write_bytes(data)
    return data
def check():
    from PIL import Image
    shell("wm","size","1080x1920")
    shell("wm","density","400")
    shell("am","start","-W","-n",APP+"/app.jellyfincinema.jellyfin_cinema_mobile.MainActivity")
    time.sleep(2)
    tap_login_field(0)
    shell("input","text","http://10.0.2.2:8096")
    shell("input","keyevent","4")
    tap("信任并记住")
    tap_login_field(1)
    shell("input","text","smoke")
    shell("input","keyevent","4")
    tap_login_field(2, password=True)
    shell("input","text","fixture")
    shell("input","keyevent","4")
    tap("登录",exact=True)
    # A fresh emulator sometimes reports no reachable private address while
    # its Wi-Fi connection is starting. Retrying login is not a media retry.
    for _ in range(3):
        time.sleep(3)
        if not nodes("未找到可直达的私有 IPv4 服务器"):
            break
        tap("登录", exact=True)
    # Capture during navigation too: a single-frame fixture can finish before
    # uiautomator returns, and transport progress is not a first-frame signal.
    recorder = subprocess.Popen(["adb", "shell", "screenrecord", "--size", "1280x720", "--time-limit", "35",
                                 "/sdcard/cinema-original.mp4"], stdout=subprocess.DEVNULL)
    tap(NAME)
    if not any(e["type"]=="negotiation" for e in events()):
        tap("播放")
    deadline=time.monotonic()+43
    pixels_seen=False
    while time.monotonic()<deadline:
        captured=screenshot()
        rgb=Image.open(BytesIO(captured)).convert("RGB")
        thumb=rgb.resize((160,90))
        pts=[thumb.getpixel((i,j)) for i in range(25,135) for j in range(23,68)]
        pink=sum(r>100 and g<65 and b>100 for r,g,b in pts)
        green=sum(g>100 and r<65 and b<65 for r,g,b in pts)
        if pink>350 and green>350 and not pixels_seen:
            (P/"first-rendered-fixture.png").write_bytes(captured)
            pixels_seen=True
        es=events()
        if pixels_seen and any(e["type"]=="session" and (e.get("position") or 0)>10000000 for e in es): break
        if CASE != "h264" and recorder.poll() is not None:
            break
        time.sleep(.7)
    if CASE != "h264":
        recorder.wait(timeout=45)
        adb("pull","/sdcard/cinema-original.mp4",str(P/"screen-record.mp4"))
        check_recording()
        return
    es=events()
    assert any(e["type"]=="negotiation" and e["fixed"] and e["direct"] and e["transcode"] is False and e["remux"] is False and e["codec_profiles"]==[] for e in es),es
    assert any(e["type"]=="media" and e["bytes"]>0 for e in es),es
    assert pixels_seen, "fixture color bars never appeared"
    assert any(e["type"]=="session" and (e.get("position") or 0)>10000000 and e.get("method")=="DirectPlay" for e in es),es
    print("PASS: fixed original negotiation, original bytes, both fixture colors on screen, and DirectPlay playback progressed.")
def check_recording():
    from PIL import Image
    es = events()
    assert any(e["type"] == "negotiation" and e["fixed"] and e["direct"] and
               not e["transcode"] and not e["remux"] for e in es), es
    assert any(e["type"] == "media" and e["bytes"] > 0 for e in es), es
    # Analyze the exact original reference, not any generic non-black screen.
    ref = Image.open(P/"reference.png").convert("RGB").resize((10,10))
    frame_dir = P/"frames"
    frame_dir.mkdir(exist_ok=True)
    subprocess.check_call(["ffmpeg","-v","error","-i",str(P/"screen-record.mp4"),
                           "-vf","fps=30,scale=384:-2",str(frame_dir/"%05d.jpg")])
    best = float("inf")
    for p in sorted(frame_dir.glob("*.jpg")):
        frame=Image.open(p).convert("RGB")
        w,h=frame.size
        if w < h:
            # screenrecord fixes orientation at start; landscape may be letterboxed.
            continue
        for scale in (1, .9, .8, .65, .56):
            ratio = 16/9 if CASE == "0018" else 1
            bw,bh=int(scale*min(w,int(h*ratio))),int(scale*min(h,int(w/ratio)))
            crop=frame.crop(((w-bw)//2,(h-bh)//2,(w+bw)//2,(h+bh)//2)).resize((10,10))
            pts=[(x,y) for x in range(2,8) for y in range(2,8)]
            actual=[crop.getpixel(xy) for xy in pts]
            expected=[ref.getpixel(xy) for xy in pts]
            mae=sum(abs(a-b) for px,py in zip(actual,expected) for a,b in zip(px,py))/(3*len(pts))
            if max(max(px) for px in actual) < 60 or max(map(max,actual)) - min(map(min,actual)) < 50:
                continue
            if mae < best:
                best=mae
                frame.save(P/"closest-video-frame.jpg")
    for file in frame_dir.glob("*.jpg"):
        file.unlink()
    print(f"{CASE}: original bytes offered; screen reference mean error {best:.2f}", flush=True)
    assert best < 28, "no frame matching the source was captured; inspect recording and logcat"
def events():
    return [json.loads(l) for l in TRACE.read_text().splitlines()] if TRACE.exists() else []
if __name__=="__main__":
    if sys.argv[1]=="server":
        http.server.ThreadingHTTPServer(("0.0.0.0",8096),Handler).serve_forever()
    else:
        try: check()
        except BaseException:
            try: screenshot("failure")
            except BaseException: pass
            raise
