#!/usr/bin/env python3
"""v109 live: guard run --what "Vox language key test" --estimate 45 -- python3 tests/other_key_live.py <private scratch folder> [key|mode|wispr]
key (default): below. mode (VG2b): the language is changed once by POST /mode instead of the F2 hook. wispr (VG2b, WITHOUT guard run: it takes
its own lock with keys "pass", else Wispr's keys are swallowed): F1 the way of the real key, Wispr Flow writes English from the MacBook
speakers, F2 ends it and a Croatian take of Vox starts at once; needs a Mac nobody touches (IDLE=60).
A Croatian voice (say, Lana) goes silently into Vox through BlackHole. The take is started by the F1 hook (English), the F2 hook comes
in the middle, the F2 hook again ends it. TextEdit (a file of this test) gets the words. No key is sent; Wispr Flow is used only by wispr.
Input device, language, clipboard, front app and History come back as found."""
import subprocess, sys, time, os, json, glob, shutil, re, urllib.request
import AppKit, Quartz
D = sys.argv[1]; HOW = sys.argv[2] if len(sys.argv) > 2 else "key"; HERE = os.path.dirname(os.path.abspath(__file__)); F = os.path.join(D, "otherkey.txt"); APP = "Vox to Txt (Mantra)"; DOM = "com.mantra.voicetotext"; bad = 0
LOG = os.path.expanduser("~/Library/Logs/voice-to-text-mantra.log")
H = os.path.expanduser("~/Library/Application Support/Voice to Text (Mantra)/history")
SAID = "Danas idemo na more s prijateljima. [[slnc 900]] Ponijeli smo kruh, sir i vodu. [[slnc 900]] Sutra ujutro radimo u studiju. [[slnc 900]] Navečer sviramo koncert u gradu."
WANT = ["more", "prijateljima", "kruh", "sutra", "studiju", "koncert", "gradu"]
WS = AppKit.NSWorkspace.sharedWorkspace()
def sh(*a): return subprocess.run(a, capture_output=True, text=True, timeout=8).stdout.strip()
def spin(s): AppKit.NSRunLoop.currentRunLoop().runUntilDate_(AppKit.NSDate.dateWithTimeIntervalSinceNow_(s))
def front(): spin(.05); return WS.frontmostApplication().localizedName()
def get(p): return json.load(urllib.request.urlopen("http://127.0.0.1:8865" + p, timeout=3))
def on():      # 503 = its main thread is busy (the microphone opens for up to 2 s): asked again
    for _ in range(8):
        try: return get("/api/listening")["on"]
        except urllib.error.HTTPError as e:
            if e.code != 503: raise
            time.sleep(.3)
    raise SystemExit("STOP: Vox stays busy")
def hook(n, o=None, u=None): AppKit.NSDistributedNotificationCenter.defaultCenter().postNotificationName_object_userInfo_deliverImmediately_(f"{DOM}.{n}", o, u, True)
def post(u, d): return json.load(urllib.request.urlopen(urllib.request.Request(u, json.dumps(d).encode(), {"Content-Type": "application/json"}), timeout=5))
def wmic(): return sh("python3", os.path.join(HERE, "wispr_mic.py")) == "1"
LOCK = {"owner": f"f2-wispr-{os.getpid()}", "pid": os.getpid(), "text": "Vox F2 during Wispr test", "seconds": 80, "keys": "pass", "idle": 60, "max_hold": 120, "dim": False}
def check(n, ok, more=""):
    global bad; print("PASS" if ok else "FAIL", n, more); bad += not ok
def wait(f, s):
    t = time.time()
    while time.time() - t < s:
        r = f()
        if r: return r
        spin(.1)
def ellipse(name):
    for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, 0):
        b = w["kCGWindowBounds"]
        if w.get("kCGWindowOwnerName") == APP and (int(b["Width"]), int(b["Height"])) == (186, 40):
            sh("screencapture", "-x", "-o", f"-l{w['kCGWindowNumber']}", os.path.join(D, name)); return True
start = os.path.getsize(LOG)
def log():
    with open(LOG, "rb") as f: f.seek(start); return f.read().decode(errors="replace")
doc = lambda: sh("osascript", "-e", 'tell application "TextEdit" to get text of document "otherkey.txt"')
if get("/health")["version"] < (109 if HOW == "key" else 110): sys.exit("STOP: too old")
if HOW == "wispr":
    idle = int(re.search(r'"HIDIdleTime" = (\d+)', sh("ioreg", "-c", "IOHIDSystem"))[1]) / 1e9
    if idle < float(os.environ.get("IDLE", 60)): sys.exit(f"STOP: Marko is at the Mac ({idle:.0f} s)")
    if wmic(): sys.exit("STOP: Wispr Flow listens")
    if not get("/api/state")["english"]["wispr"]: sys.exit("STOP: Wispr Flow is not the English engine now")
if on() or get("/api/state")["live"]["state"] != "idle": sys.exit("STOP: a dictation is open")
ids = subprocess.run(["say", "-a", "?"], capture_output=True, text=True); dev = re.search(r"(\d+) BlackHole 2ch", ids.stdout + ids.stderr)[1]
lang = get("/api/state")["settings"]["language"]; old = set(os.listdir(H))
r = subprocess.run(["defaults", "read", DOM, "inputDevice"], capture_output=True, text=True); mic = r.stdout.strip() if r.returncode == 0 else None
pb = AppKit.NSPasteboard.generalPasteboard()
kept = [{t: i.dataForType_(t) for t in i.types()} for i in (pb.pasteboardItems() or [])]
his = WS.frontmostApplication(); had = any(a.localizedName() == "TextEdit" for a in WS.runningApplications()); voice = None
class Done(Exception): pass
try:
    sh("defaults", "write", DOM, "inputDevice", "BlackHole2ch_UID")
    open(F, "w").close(); sh("open", "-a", "TextEdit", F); wait(lambda: front() == "TextEdit", 5); spin(.8)
    if front() != "TextEdit": sys.exit("STOP: TextEdit is not in front")
    if HOW == "wispr":
        print("lock", str(post("http://127.0.0.1:8829/lock", LOCK))[:120]); road = {"road": "wispr"}
        hook("key", "en", road)
        if not wait(wmic, 4): sys.exit("STOP: Wispr Flow's microphone did not go on")
        check("Vox does not record while Wispr listens", not on()); spin(.4)
        subprocess.run(["ffmpeg", "-v", "error", "-i", os.path.join(HERE, "../windows/test/en-test.wav"), "-f", "audiotoolbox", "-audio_device_index", os.environ.get("DEV", "8"), "-"], timeout=20); spin(.4)
        t0 = time.time(); hook("key", "hr", road)
        check("Vox's microphone is open after F2", wait(lambda: "seq: mic open" in log(), 6), f"{time.time() - t0:.2f} s"); check("Vox records", on())
        check("Wispr's microphone is off", wait(lambda: not wmic(), 3), f"{time.time() - t0:.2f} s")
        voice = subprocess.Popen(["say", "-v", "Lana", "-a", dev, SAID]); spin(3)
        check("log: the take is HR from its start", "indicator: language HR" in log() and "indicator: language EN" not in log()); check("the ellipse stands there", ellipse("ellipse_wispr_hr.png"))
        voice.wait(timeout=40); spin(.7); check("Wispr stays off", not wmic()); before = doc()
        hook("key", "hr", road); check("F2 again ends the Croatian take", wait(lambda: not on(), 4))
        text = wait(lambda: doc() if "gradu" in doc().lower() else None, 30) or doc()
        check("Wispr's English words stand there before the Croatian ones", bool(before.strip()) and text.startswith(before.strip()), repr(before))
        check("the whole Croatian text follows", all(w in text.lower() for w in WANT), repr(text)); raise Done
    hook("key", "en")
    if not wait(lambda: "seq: mic open" in log(), 6) or not on(): sys.exit("STOP: the take did not start")
    spin(.5); voice = subprocess.Popen(["say", "-v", "Lana", "-a", dev, SAID])
    spin(6); check("the ellipse stands there in the English part", ellipse("ellipse_en.png")); check("log: EN", "indicator: language EN" in log())
    if HOW == "mode": print("POST /mode", post("http://127.0.0.1:8865/mode", {"language": "hr"})); spin(.6)
    else: hook("key", "hr"); spin(.6)
    check("F2 (or /mode) in the middle: the take still records", on()); check("log: the word is HR", "indicator: language HR" in log())
    check("the ellipse stands there after F2", ellipse("ellipse_hr.png"))
    voice.wait(timeout=40); spin(.7); check("still one take at the end of the voice", on())
    hook("key", "hr"); check("F2 again ends it", wait(lambda: not on(), 4))
    text = wait(lambda: doc(), 30) or ""; spin(1); text = doc()
    check("the text in TextEdit is the whole Croatian text", all(w in text.lower() for w in WANT), repr(text))
except Done: pass
finally:
    if voice and voice.poll() is None: voice.kill()
    if HOW == "wispr":
        if wmic(): sh("open", "-g", "wispr-flow://stop-hands-free")
    if on(): hook("escape")
    sh("defaults", "write", DOM, "inputDevice", mic) if mic else sh("defaults", "delete", DOM, "inputDevice")
    hook("mode", None, {"lang": lang}); spin(.5)
    for n in set(os.listdir(H)) - old:
        e = os.path.join(H, n, "entry.json")
        if os.path.exists(e) and "studiju" in open(e, encoding="utf8").read(): shutil.rmtree(os.path.join(H, n))
    pb.clearContents(); items = []
    for d in kept:
        i = AppKit.NSPasteboardItem.alloc().init()
        for t, v in d.items():
            if v is not None: i.setData_forType_(v, t)
        items.append(i)
    if items: pb.writeObjects_(items)
    sh("osascript", "-e", 'tell application "TextEdit" to if exists document "otherkey.txt" then close document "otherkey.txt" saving no')
    if not had: sh("osascript", "-e", 'tell application "TextEdit" to quit')
    his.activateWithOptions_(2)
    if HOW == "wispr": post("http://127.0.0.1:8829/unlock", {"owner": LOCK["owner"]})
    print("--- log"); print("\n".join(l for l in log().splitlines() if re.search(r"key:|wispr|chunks:|indicator: language|engine |heard \(", l)))
check("the language is as found", get("/api/state")["settings"]["language"] == lang, lang)
print("PASS: all" if not bad else f"FAIL: {bad}"); sys.exit(bool(bad))
