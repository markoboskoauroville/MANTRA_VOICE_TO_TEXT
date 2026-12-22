#!/usr/bin/env python3
"""v93 on the RUNNING app: Retranscribe starts from the engine set for the language, and changes no setting.
   python3 tests/again_live.py /full/path/noisy.wav <tab number of History in the old window>
A clip becomes a take (nothing typed), is transcribed again once with another engine (free), the old window's controls are operated
through the app's own test hook, then every setting must be as before. The Croatian engine is changed for a moment and put back."""
import json, os, shutil, subprocess, sys, time, urllib.request
from Foundation import NSDistributedNotificationCenter
B = "http://127.0.0.1:8865"; H = os.path.expanduser("~/Library/Application Support/Voice to Text (Mantra)/history")
KEYS = [f"{k}_{l}" for k in ("engine", "style", "styleButtonOn") for l in ("en", "hr", "auto")] + ["styleLastOn", "styleButton"]
fails = 0
def t(n, ok, x=""):
    global fails; fails += not ok; print("PASS" if ok else "FAIL", n, x)
def get(p): return json.load(urllib.request.urlopen(B + p, timeout=20))
def post(p, o):
    q = urllib.request.Request(B + p, json.dumps(o).encode(), {"Content-Type": "application/json"})
    try: return json.load(urllib.request.urlopen(q, timeout=20))
    except urllib.error.HTTPError as e: return json.load(e)
def stored(): return {k: subprocess.run(["defaults", "read", "com.mantra.voicetotext", k], capture_output=True, text=True).stdout.strip() for k in KEYS}
def job(a, v):
    r = post("/api/do", {"action": a, "value": v}); assert r["ok"], r
    t0 = time.time()
    while get("/api/state")["live"]["take"]["working"] and time.time() - t0 < 50: time.sleep(.3)
    return get("/api/state")["live"]["take"]
before = stored(); other = "groq_v3" if before["engine_hr"] != "groq_v3" else "assemblyai"
i = job("take_test", sys.argv[1])["id"]
try:
    d = get("/api/take?id=" + i); want = {"en": ["hr"], "hr": ["en"]}.get(d["lang"], ["en", "hr"])
    t("a take in " + d["lang"] + " starts with the other language", d["again_lang"] in want, d["again_lang"])
    try:
        post("/api/set", {"key": "engine_hr", "value": other}); t("the engine changed in Engines is what the page reads", get("/api/state")["settings"]["engine_hr"] == other)
    finally: post("/api/set", {"key": "engine_hr", "value": before["engine_hr"]})
    j = job("take_again", f"{i} {other} en"); t("one run with another engine", bool(j.get("ok")), j["line"]); t("  changes no setting", stored() == before)
    NSDistributedNotificationCenter.defaultCenter().postNotificationName_object_userInfo_deliverImmediately_("com.mantra.voicetotext.window", None,
        {"tab": sys.argv[2], "row": "0", "engine": other, "correction": "0", "styling": "1"}, True)
    time.sleep(2); t("the old window's controls change no setting", stored() == before, {k: v for k, v in stored().items() if v != before[k]})
finally: shutil.rmtree(f"{H}/{i}")
print(f"{fails} FAILED" if fails else "ALL PASS"); sys.exit(1 if fails else 0)
