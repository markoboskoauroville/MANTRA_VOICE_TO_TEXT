#!/usr/bin/env python3
"""v107 live: guard run --what "Vox note test" --estimate 25 -- python3 tests/lost_note_live.py <scratch folder>
A text given to Vox by its own test hook (.typetext: the same road a take's words go). No key is sent, no window of Marko's is touched.
 1 TextEdit (a file of this test) in front: the text is in it, no note.
 2 the desktop (Finder) in front, TextEdit's box still the last one: the note holds the whole text, TextEdit gets nothing, Finder stays in front.
 3 a second text: the same note, new words.   4 Copy: the clipboard is the text, the note is gone.   His clipboard and app come back."""
import subprocess, sys, time, os, json, urllib.request
import AppKit, Quartz, ApplicationServices as AX
sys.path.insert(0, os.path.expanduser('~/Developer/MACRO_SKILLS/tools')); import hand
hand.check()       # no input guard = exit 3, nothing touched (1.1.2027)
D = sys.argv[1]; F = os.path.join(D, "lostnote.txt"); APP = "Vox to Txt (Mantra)"
WS = AppKit.NSWorkspace.sharedWorkspace(); bad = 0
def sh(*a): return subprocess.run(a, capture_output=True, text=True, timeout=8).stdout.strip()
def spin(s): AppKit.NSRunLoop.currentRunLoop().runUntilDate_(AppKit.NSDate.dateWithTimeIntervalSinceNow_(s))
def front(): spin(.05); return WS.frontmostApplication().localizedName()
def running(name): return next((a for a in WS.runningApplications() if a.localizedName() == name), None)
def say(t): AppKit.NSDistributedNotificationCenter.defaultCenter().postNotificationName_object_userInfo_deliverImmediately_("com.mantra.voicetotext.typetext", t, None, True)
def attr(e, n): r, v = AX.AXUIElementCopyAttributeValue(e, n, None); return v if r == 0 else None
def note():      # the note's window id and size: 440 pt wide, above the normal windows
    for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, 0):
        b = w["kCGWindowBounds"]
        if w.get("kCGWindowOwnerName") == APP and w["kCGWindowLayer"] > 0 and int(b["Width"]) == 440: return w["kCGWindowNumber"], dict(b)
def find(e, ident, d=0):
    if attr(e, "AXIdentifier") == ident: return e
    for k in (attr(e, "AXChildren") or []) if d < 7 else []:
        r = find(k, ident, d + 1)
        if r: return r
def part(ident):
    app = AX.AXUIElementCreateApplication(running(APP).processIdentifier())
    for w in attr(app, "AXWindows") or []:
        r = find(w, ident)
        if r: return r
def check(name, ok, more=""):
    global bad; print("PASS" if ok else "FAIL", name, more); bad += not ok
def wait(f, s=4):
    t = time.time()
    while time.time() - t < s:
        r = f()
        if r: return r
        spin(.1)
doc = lambda: sh("osascript", "-e", 'tell application "TextEdit" to get text of document "lostnote.txt"')
h = json.load(urllib.request.urlopen("http://127.0.0.1:8865/health", timeout=3))
if h["version"] < 107: sys.exit(f"STOP: Vox v{h['version']} is running")
if json.load(urllib.request.urlopen("http://127.0.0.1:8865/api/listening", timeout=3))["on"]: sys.exit("STOP: a dictation is open")
if note(): sys.exit("STOP: a note of Marko's is open")
A = "The note test one: this whole sentence must be in the box."; B = "The note test two: nobody took this sentence, so it stands here until it is copied, every word of it."; C = "The note test three replaces it."
pb = AppKit.NSPasteboard.generalPasteboard()
kept = [{t: i.dataForType_(t) for t in i.types()} for i in (pb.pasteboardItems() or [])]
his = WS.frontmostApplication(); had = running("TextEdit") is not None
try:
    open(F, "w").close(); sh("open", "-a", "TextEdit", F); wait(lambda: front() == "TextEdit"); spin(.8)
    if front() != "TextEdit": sys.exit("STOP: TextEdit is not in front")
    say(A); wait(lambda: A in doc()); spin(.6)
    check("TextEdit focused: the text is in it", A in doc()); check("TextEdit focused: no note", note() is None)
    running("Finder").activateWithOptions_(2); wait(lambda: front() == "Finder"); spin(.5)
    if front() != "Finder": sys.exit("STOP: Finder is not in front")
    say(B); n = wait(note); spin(.4)
    check("desktop: the note is shown", bool(n), str(n and n[1]))
    check("the app in front is the same", front() == "Finder", front())
    check("the last box of another app got nothing", "two" not in doc())
    if n:
        sh("screencapture", "-x", "-o", f"-l{n[0]}", os.path.join(D, "note.png"))
        t = part("lostNoteText"); check("the note holds the whole text", t is not None and attr(t, "AXValue") == B)
        say(C); wait(lambda: (lambda t: t and attr(t, "AXValue") == C)(part("lostNoteText")))
        check("a second text replaces the first", attr(part("lostNoteText"), "AXValue") == C)
        with hand.held("Vox note test: Copy"): AX.AXUIElementPerformAction(part("lostNoteCopy"), "AXPress")
        spin(.5)
        check("Copy: the clipboard is the text", pb.stringForType_("public.utf8-plain-text") == C)
        check("Copy: the note is gone", note() is None); check("the app in front is still the same", front() == "Finder", front())
finally:
    x = part("lostNoteClose") if note() else None
    if x:
        with hand.held("Vox note test: close the note"): AX.AXUIElementPerformAction(x, "AXPress")
    pb.clearContents(); items = []
    for d in kept:
        i = AppKit.NSPasteboardItem.alloc().init()
        for t, v in d.items():
            if v is not None: i.setData_forType_(v, t)
        items.append(i)
    if items: pb.writeObjects_(items)
    sh("osascript", "-e", 'tell application "TextEdit" to if exists document "lostnote.txt" then close document "lostnote.txt" saving no')
    if not had and running("TextEdit"): running("TextEdit").terminate()
    his.activateWithOptions_(2)
print("PASS: all" if not bad else f"FAIL: {bad}"); sys.exit(bool(bad))
