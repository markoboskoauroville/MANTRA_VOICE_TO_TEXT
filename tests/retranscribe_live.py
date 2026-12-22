#!/usr/bin/env python3
"""The Retranscribe tab's road on the RUNNING app, through its door, with a recording from a file (no voice, nothing typed).
   python3 tests/retranscribe_live.py /full/path/noisy.wav [engine engine]     default: groq_v3 assemblyai (both free)
The clip becomes a take in History; every result is stored, looked at in entry.json, and undone; then the test take is deleted.
--keep leaves the take there (for a picture of the tab)."""
import json, os, re, sys, time, urllib.request, shutil
B = "http://127.0.0.1:8865"; H = os.path.expanduser("~/Library/Application Support/Voice to Text (Mantra)/history")
args = [a for a in sys.argv[1:] if a != "--keep"]; keep = "--keep" in sys.argv; clip = args[0]; engines = args[1:3] or ["groq_v3", "assemblyai"]
fails = 0
def t(name, ok, x=""):
    global fails; fails += not ok; print("PASS" if ok else "FAIL", name, x)
def get(p):
    with urllib.request.urlopen(B + p, timeout=20) as r: return r.read() if "audio" in p else json.load(r)
def do(a, v):
    q = urllib.request.Request(B + "/api/do", json.dumps({"action": a, "value": v}).encode(), {"Content-Type": "application/json"})
    try: return json.load(urllib.request.urlopen(q, timeout=20))
    except urllib.error.HTTPError as e: return json.load(e)
def live(): return get("/api/state")["live"]["take"]
def job(a, v):
    r = do(a, v)
    if not r["ok"]: return {"ok": False, "line": r["error"]}
    t0 = time.time()
    while live()["working"] and time.time() - t0 < 120: time.sleep(.3)
    return live()
def entry(i): return json.load(open(f"{H}/{i}/entry.json"))
j = job("take_test", clip); i = j["id"]; t("the clip is a take", bool(j.get("ok")), j["line"])
assert re.fullmatch(r"\d{8}-\d{6}-[0-9A-F]{4}", i)
row = next((x for x in get("/api/takes")["takes"] if x["id"] == i), None); d = get("/api/take?id=" + i)
t("it is in the list, marked noisy", bool(row and row["noisy"]), f"room {d.get('room_db')} dB, voice {d.get('voice_db')} dB")
w = get("/api/take/audio?id=" + i); t("its recording is served", w[:4] == b"RIFF" and len(w) > 100000, f"{len(w)} bytes")
first = d["versions"][0]["text"]; print("   0", d["versions"][0]["title"], "|", first)
def step(name, a, v):
    n = len(entry(i)["versions"]); j = job(a, v); e = entry(i); d = get("/api/take?id=" + i)
    t(name, bool(j.get("ok")) and len(e["versions"]) == n + 1 and d["kept"] == 0, j["line"]); x = d["versions"][-1]; print("  ", x["n"], x["title"], "|", x["text"])
    return len(e["versions"]) - 1
for en in engines: last = step("again with " + en + ": stored, the take's text unchanged", "take_again", f"{i} {en} en")
g = step("grammar: stored", "take_grammar", f"{i} {last}"); s = step("style: stored", "take_style", f"{i} {g}")
t("keep", do("take_keep", f"{i} {s}")["ok"] and get("/api/take?id=" + i)["kept"] == s); t("keep twice is refused", not do("take_keep", f"{i} {s}")["ok"])
if keep: do("take_undo", i); print("left in History:", i); sys.exit(fails)
do("take_undo", i); t("undo: the keep", get("/api/take?id=" + i)["kept"] == 0 and len(entry(i)["versions"]) == s + 1)
for n in range(s, 0, -1): t(f"undo: version {n + 1} is gone", do("take_undo", i)["ok"] and len(entry(i)["versions"]) == n)
t("nothing left to undo, the take as it was", not do("take_undo", i)["ok"] and get("/api/take?id=" + i)["versions"][0]["text"] == first)
for a, v in [("take_again", f"{i} nonsense en"), ("take_again", f"{i} groq_v3 de"), ("take_grammar", f"{i} 9"), ("take_again", "../x groq_v3 en")]: t("refused: " + a + " " + v.replace(i, "<id>"), not do(a, v)["ok"])
shutil.rmtree(f"{H}/{i}"); print(f"{fails} FAILED" if fails else "ALL PASS"); sys.exit(1 if fails else 0)
