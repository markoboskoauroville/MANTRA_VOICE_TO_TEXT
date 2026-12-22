#!/usr/bin/env python3
"""v94 on the RUNNING app: a recording that plays on the dashboard stops when a dictation starts, also out of sight.
   python3 tests/playback_live.py window|browser
A quiet 40 s clip becomes a take; it plays; the page goes out of sight; a real dictation is started by the app's own hook and ended
at once (under 0.7 s = thrown away, nothing typed); then the player is looked at. Control first: out of sight without a dictation it
plays on. The take is deleted. window = the app's own window (put on the MacBook's screen), browser = Chrome off-screen, silent."""
import json, os, re, shutil, subprocess, sys, tempfile, time, urllib.request
from Foundation import NSDistributedNotificationCenter
B = "http://127.0.0.1:8865"; H = os.path.expanduser("~/Library/Application Support/Voice to Text (Mantra)/history"); fails = 0
def t(n, ok, x=""):
    global fails; fails += not ok; print("PASS" if ok else "FAIL", n, x, flush=True)
def get(p): return json.load(urllib.request.urlopen(B + p, timeout=20))
def post(p, o): return json.load(urllib.request.urlopen(urllib.request.Request(B + p, json.dumps(o).encode(), {"Content-Type": "application/json"}), timeout=20))
def state(): return get("/api/state")["live"]["state"]
def press(): NSDistributedNotificationCenter.defaultCenter().postNotificationName_object_userInfo_deliverImmediately_("com.mantra.voicetotext.press", None, None, True)
def dictation():
    assert state() == "idle", "a dictation is open: not now"
    press(); end = time.time() + 6
    while state() != "recording":
        assert time.time() < end, "the microphone did not open"
        time.sleep(.02)
    time.sleep(.2); press(); time.sleep(1.5); s = state(); t("  the test dictation was thrown away", s == "idle", s)

def clip():
    d = tempfile.mkdtemp(); a, w = d + "/a.aiff", d + "/quiet.wav"
    subprocess.run(["say", "-v", "Samantha", "-r", "150", "-o", a, "This is a test of the recording player. " * 16], check=True)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", a, "-af", "volume=-24dB", "-ar", "16000", "-ac", "1", w], check=True)
    old = set(os.listdir(H)); post("/api/do", {"action": "take_test", "value": w}); end = time.time() + 60; time.sleep(.5)
    while get("/api/state")["live"]["take"]["working"] and time.time() < end: time.sleep(.3)
    shutil.rmtree(d); i = get("/api/state")["live"]["take"]["id"]
    assert re.fullmatch(r"\d{8}-\d{6}-[0-9A-F]{4}", i) and i not in old, i
    return i

def browser():
    js = r"""const {chromium}=require('/Users/markobosko/Developer/arkod_web/node_modules/playwright');const rl=require('readline').createInterface({input:process.stdin});
    (async()=>{const b=await chromium.launch({channel:'chrome',args:['--mute-audio','--autoplay-policy=no-user-gesture-required']}),p=await b.newPage();await p.goto('http://127.0.0.1:8865/dashboard#retranscribe');
    await p.waitForFunction(()=>take);console.log('ready');for await(const l of rl){if(l==='quit')break;console.log(JSON.stringify(await p.evaluate(l)??null));}await b.close();process.exit(0)})()"""
    n = subprocess.Popen(["node", "-e", js], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    def ev(s): n.stdin.write(s + "\n"); n.stdin.flush(); return json.loads(n.stdout.readline())
    assert n.stdout.readline().strip() == "ready"
    try:
        ev("document.getElementById('play').click()"); time.sleep(1); t("browser: it plays", ev("!au.paused"))
        ev("Object.defineProperty(document,'hidden',{configurable:true,get:()=>true}),document.dispatchEvent(new Event('visibilitychange'))")
        time.sleep(3); t("browser, out of sight, no dictation: it plays on", ev("!au.paused"))
        dictation(); t("browser, out of sight: the dictation stopped it", ev("au.paused"), ev("au.currentTime"))
    finally: n.stdin.write("quit\n"); n.stdin.flush(); n.wait(10)

def window():
    from ApplicationServices import AXUIElementCreateApplication, AXUIElementCopyAttributeValue as A, AXUIElementPerformAction, AXUIElementSetAttributeValue, AXValueCreate, kAXValueCGPointType
    from AppKit import NSScreen, NSRunningApplication
    pid = NSRunningApplication.runningApplicationsWithBundleIdentifier_("com.mantra.voicetotext")[0].processIdentifier(); app = AXUIElementCreateApplication(pid)
    at = lambda e, k: A(e, k, None)[1]
    def show():
        post("/api/open", {"what": "page"}); end = time.time() + 5
        while time.time() < end:
            for w in at(app, "AXWindows") or []:
                if "Vox to Txt (Mantra) v" in (at(w, "AXTitle") or ""): return w
            time.sleep(.1)
        raise SystemExit("no dashboard window")
    def find(e, names, depth=0):
        if at(e, "AXRole") in ("AXButton", "AXLink") and (at(e, "AXTitle") or at(e, "AXDescription") or "").capitalize() in names: return e
        if depth < 40:
            for c in at(e, "AXChildren") or []:
                r = find(c, names, depth + 1)
                if r is not None: return r
    def wait(w, names):
        end = time.time() + 8
        while time.time() < end:
            e = find(w, names)
            if e is not None: return e
            time.sleep(.2)
        raise SystemExit(f"not found in the window: {names}")
    word = lambda w: (lambda e: at(e, "AXTitle") or at(e, "AXDescription"))(wait(w, ("Play", "Pause"))).capitalize()
    mac = next(s for s in NSScreen.screens() if "Built-in" in s.localizedName() or "Color LCD" in s.localizedName()); top = NSScreen.screens()[0].frame().size.height; v = mac.visibleFrame()
    w = show(); AXUIElementSetAttributeValue(w, "AXPosition", AXValueCreate(kAXValueCGPointType, (v.origin.x + 20, top - v.origin.y - v.size.height + 10)))
    close = lambda w: AXUIElementPerformAction(at(w, "AXCloseButton"), "AXPress")
    AXUIElementPerformAction(wait(w, ("Retranscribe",)), "AXPress"); time.sleep(2.5)
    AXUIElementPerformAction(wait(w, ("Play",)), "AXPress"); time.sleep(1); t("window: it plays", word(w) == "Pause", word(w))
    close(w); time.sleep(3); w = show(); t("window closed, no dictation: it plays on", word(w) == "Pause", word(w))
    close(w); time.sleep(.5); dictation(); w = show(); x = word(w); t("window closed: the dictation stopped it", x == "Play", x)
    if x == "Pause": AXUIElementPerformAction(wait(w, ("Pause",)), "AXPress")
    close(w)

print("version", get("/health")["version"]); assert state() == "idle", "a dictation is open: not now"
i = clip()
try: {"window": window, "browser": browser}[sys.argv[1]]()
finally: shutil.rmtree(f"{H}/{i}")
print(f"{fails} FAILED" if fails else "ALL PASS"); sys.exit(1 if fails else 0)
