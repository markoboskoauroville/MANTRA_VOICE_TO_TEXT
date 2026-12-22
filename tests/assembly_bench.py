"""AssemblyAI probe for Vox to Txt (A1, 22.12.2026), called by `speed_bench.py assembly ...`. No app change, no key ever printed.

  assembly clips         two long clips more per language (150 s, 300 s; every sentence different)
  assembly keys          each key of ~/Downloads/API/AssemblyAI-api.txt by NUMBER: valid? does it take a job (credit)?
  assembly run [ways] [sizes] [once]   every way x clip, 3 runs. After-release ways run one by one, while-talking ways in real time, 10 at once
  assembly limits        parallel requests on one key, where "2 minutes" is, Croatian on the English-first models, EU address
  assembly table | check | cost
Seconds = from the end of the voice ("release") to the full text. Connections are warm. Stops itself at CAP dollars of free credit.
Data: ~/Library/Caches/vox-speed-bench/assembly.json (own test texts only).
"""
import array, http.client, io, json, os, queue, re, ssl, statistics as st, subprocess, sys, threading, time, wave
from concurrent.futures import ThreadPoolExecutor
B = None                                        # speed_bench's own functions (clip, accuracy, EN, HR), set by main()
D = os.path.expanduser("~/Library/Caches/vox-speed-bench"); R = D + "/assembly.json"
KEYFILE = os.path.expanduser("~/Downloads/API/AssemblyAI-api.txt")
TAKE = os.path.expanduser("~/Library/Application Support/Voice to Text (Mantra)/take-open")
CAP, RUNS, RATE, SIZES = 2.5, 3, 16000, (5, 20, 60, 150, 300)
HOUR = {"u2": .15, "s37": .21, "sync": .30, "live": .30, "dict": .62, "rt": .30, "agent": .45}
LOCK = threading.RLock()
# way: (price, languages, while talking?)
WAYS = {"u2.wav": ("u2", "en hr", 0), "u2.flac": ("u2", "en hr", 0), "u2.parallel": ("u2", "hr", 0), "s37.wav": ("s37", "en", 0),
        "sync.wav": ("sync", "en", 0), "sync.flac": ("sync", "en", 0), "sync.parallel": ("sync", "en", 0),
        "live.pieces": ("live", "en", 1), "dict.pieces": ("dict", "en", 1), "stream.rt": ("rt", "en", 1), "stream.agent": ("agent", "en", 1),
        "u2.talking": ("u2", "hr", 1)}

def load(): return json.load(open(R)) if os.path.exists(R) else {"clips": {}, "keys": [], "cells": {}, "limits": {}, "cost": 0.0}
def update(f):
    with LOCK:
        d = load(); f(d); json.dump(d, open(R + ".new", "w"), ensure_ascii=False, indent=1); os.replace(R + ".new", R)
def spent(kind, secs):
    def f(d): d["cost"] = round(d["cost"] + HOUR[kind] * secs / 3600, 5)
    update(f)
def keys(): return list(dict.fromkeys(re.findall(r"\b[0-9a-f]{32}\b", open(KEYFILE).read())))
def good():
    ks, rows = keys(), load()["keys"]
    return [ks[r["n"] - 1] for r in rows if r["takes_jobs"]] or ks
def clean(s): return re.sub(r"[0-9a-fA-F]{24,}", "<...>", str(s))[:220]
def quiet():                                    # never while Marko dictates
    while os.path.exists(TAKE): time.sleep(1)

# ---------- clips
def longtext(l):
    out = []
    if l == "en":
        who = "Anna,Peter,Maria,Thomas,Julia,Martin,Helen,David,Nina,Robert,Laura".split(","); day = "Monday,Tuesday,Wednesday,Thursday,Friday,Saturday,Sunday".split(",")
        did = "repaired the wooden fence,painted the kitchen wall,carried the heavy boxes,cleaned the old piano,planted a lemon tree,wrote a long letter,cooked soup for everybody,measured the empty room,sorted the winter clothes".split(",")
        why = "the guests were coming early,the rain had finally stopped,nobody else had the time,the neighbours asked for help,the shop was already closed".split(",")
        then = "Later we walked to the harbour and watched the boats,Then the electricity went off and we lit some candles,In the evening we played cards and drank tea,After that the children ran down to the beach".split(",")
        for i in range(90): out.append(f"On {day[i%7]} {who[i%11]} {did[i%9]}, because {why[i%5]}. {then[i%4]} with {who[(i*3+5)%11]}.")
    else:
        who = "Ana,Petar,Marija,Tomislav,Julija,Martin,Helena,David,Nina,Robert,Laura".split(","); day = "ponedjeljak,utorak,srijedu,četvrtak,petak,subotu,nedjelju".split(",")
        did = "popravlja drvenu ogradu,boja zid u kuhinji,nosi teške kutije,čisti stari klavir,sadi mlado stablo limuna,piše dugačko pismo,kuha juhu za sve,mjeri praznu sobu,slaže zimsku odjeću".split(",")
        why = "gosti dolaze ranije,kiša je napokon stala,nitko drugi nema vremena,susjedi su tražili pomoć,dućan je već zatvoren".split(",")
        then = "Poslije idemo do luke i gledamo brodove,Onda nestane struje pa zapalimo svijeće,Navečer kartamo i pijemo čaj,Nakon toga djeca trče prema plaži".split(",")
        for i in range(90): out.append(f"U {day[i%7]} {who[i%11]} {did[i%9]}, jer {why[i%5]}. {then[i%4]}, a dolazi i {who[(i*3+5)%11]}.")
    return " ".join(out)

def path(l, s): return f"{D}/{l}-{s:03d}.aiff" if s > 60 else B.clip(l, s)
def clips():
    for l in ("en", "hr"):
        words, tmp = longtext(l).split(), f"{D}/tmp-{l}.aiff"
        def say(n):
            subprocess.run(["say", "-v", "Samantha" if l == "en" else "Lana", "-r", "170", "-o", tmp, " ".join(words[:n])], check=True); return B.seconds(tmp)
        full = say(len(words))
        for s in (150, 300):
            n = int(len(words) * s / full)
            while not words[n-1].endswith("."): n -= 1        # ends with a whole sentence
            while say(n) > s:
                n -= 1
                while not words[n-1].endswith("."): n -= 1
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", tmp, "-ac", "1", "-ar", "48000", "-c:a", "pcm_s24be", path(l, s)], check=True)
            sec = round(B.seconds(path(l, s)), 1); update(lambda d: d["clips"].__setitem__(f"{l}-{s}", {"seconds": sec, "text": " ".join(words[:n])})); print(l, s, sec, "s", n, "words")
        os.remove(tmp)
def ref(l, s): return (load() if s > 60 else B.load())["clips"][f"{l}-{s}"]["text"]
_pcm = {}
def pcm(l, s):                                  # 16 kHz mono 16 bit, what Vox makes before an upload
    if (l, s) not in _pcm: _pcm[l, s] = subprocess.run(["ffmpeg", "-v", "error", "-i", path(l, s), "-ac", "1", "-ar", str(RATE), "-f", "s16le", "-"], capture_output=True, check=True).stdout
    return _pcm[l, s]
def wav(p):
    b = io.BytesIO(); w = wave.open(b, "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(p); w.close(); return b.getvalue()
def flac(p): return subprocess.run(["ffmpeg", "-v", "error", "-f", "s16le", "-ar", str(RATE), "-ac", "1", "-i", "-", "-sample_fmt", "s16", "-f", "flac", "-"], input=p, capture_output=True, check=True).stdout
def secs(p): return len(p) / 2 / RATE

def cuts(p, after, limit):
    """Cut in the first pause of 0.2 s or more once `after` seconds are full; no pause until `limit` = the quietest place."""
    a = array.array("h", p); f = RATE // 50; e = [max(1, sum(x * x for x in a[i:i+f:4])) for i in range(0, len(a) - f, f)]
    low = sorted(e)[int(len(e) * .9)] / 1000; out, start, run = [], 0, 0           # 30 dB under the loud frames
    for i, x in enumerate(e):
        run = run + 1 if x < low else 0; n = i - start
        if len(e) - i < 25: break
        if n >= after * 50 and run >= 10: c = i - 4
        elif n >= limit * 50: c = min(range(i - 250, i), key=lambda k: e[k])
        else: continue
        out.append(c * f * 2); start, run = c, 0
    e2 = [0] + out + [len(p)]
    return [p[x:y] for x, y in zip(e2, e2[1:])]

# ---------- the doors
class Door:
    """One warm HTTPS connection."""
    def __init__(s, host, key, warm="/"):
        s.key = key; s.c = http.client.HTTPSConnection(host, timeout=200, context=ssl.create_default_context()); s.h = {"Authorization": key}
        s.ask("GET", warm)
    def ask(s, how, url, body=None, kind=None, **more):
        h = dict(s.h, **({"Content-Type": kind} if kind else {}), **more)
        s.c.request(how, url, body, h); r = s.c.getresponse(); t = r.read()
        try: j = json.loads(t)
        except ValueError: j = {"raw": t[:200].decode("utf8", "replace")}
        return r.status, j, r.headers
class Refused(Exception): pass
def need(x):
    if x[0] != 200: raise Refused(f"HTTP {x[0]} {clean(json.dumps(x[1]))}")
    return x[1]

def job(key, data, body, host="api.assemblyai.com", door=None):          # upload, submit, poll every 0.2 s (60 polls a minute allowed)
    d = door or Door(host, key, "/v2/transcript?limit=1")
    url = need(d.ask("POST", "/v2/upload", data, "application/octet-stream"))["upload_url"]
    i = need(d.ask("POST", "/v2/transcript", json.dumps(dict(body, audio_url=url)), "application/json"))["id"]
    n, t0 = 0, time.time()
    while time.time() - t0 < 180:
        time.sleep(.2 if n < 45 else 1.1); n += 1
        x = d.ask("GET", f"/v2/transcript/{i}")
        if x[0] == 429: time.sleep(2); continue
        j = need(x)
        if j["status"] == "completed": return j["text"] or ""
        if j["status"] == "error": raise Refused("job: " + clean(j.get("error")))
    raise Refused("over 180 s")
BND = "----voxbench"
def head(cfg, kind): return (f'--{BND}\r\nContent-Disposition: form-data; name="config"\r\nContent-Type: application/json\r\n\r\n{json.dumps(cfg)}\r\n'
        f'--{BND}\r\nContent-Disposition: form-data; name="audio"; filename="audio"\r\nContent-Type: {kind}\r\n\r\n').encode()
TAIL = f"\r\n--{BND}--\r\n".encode(); FORM = f"multipart/form-data; boundary={BND}"; M = {"X-AAI-Model": "universal-3-6-pro"}
def syncdoor(key, host="sync.assemblyai.com"):
    d = Door(host, key, "/v1/warm" if host.startswith("sync") else "/warm"); d.h.update(M if host.startswith("sync") else {}); return d
def sync(door, data, kind, cfg): return need(door.ask("POST", "/v1/transcribe", head(cfg, kind) + data + TAIL, FORM))["text"]

def live(key, piece, begin, host, cfg):
    """The body goes up while he talks: frame k leaves when it has been spoken. begin = when this piece's voice starts."""
    d = syncdoor(key, host); d.c.putrequest("POST", "/v1/transcribe/live")
    for k, v in dict(d.h, **{"Content-Type": FORM, "Transfer-Encoding": "chunked"}).items(): d.c.putheader(k, v)
    d.c.endheaders(); send = lambda b: d.c.send(b"%x\r\n%s\r\n" % (len(b), b)); step = RATE // 5
    try:
        send(head(dict(cfg, sample_rate=RATE, channels=1), "audio/pcm"))
        for i in range(0, len(piece), step):
            time.sleep(max(0, begin + (i + step) / 2 / RATE - time.time())); send(piece[i:i+step])
        send(TAIL); d.c.send(b"0\r\n\r\n")
    except OSError: pass                        # refused in the middle: the answer is waiting
    r = d.c.getresponse(); t = r.read()
    return need((r.status, json.loads(t) if t[:1] == b"{" else {"raw": str(t[:200])}))["text"]

def stream(key, p, begin, model, lang):
    import websocket
    q = f"wss://streaming.assemblyai.com/v3/ws?speech_model={model}&sample_rate={RATE}&encoding=pcm_s16le" + (f'&language_codes=%5B%22{lang}%22%5D' if lang else "")
    ws = websocket.create_connection(q, header=["Authorization: " + key], timeout=60); turns, mark = {}, {}
    def hear():
        try:
            while True:
                j = json.loads(ws.recv()); t = j.get("type")
                if t == "Begin": mark["model"] = j.get("configuration", {}).get("model")
                elif t == "Turn":
                    turns[j["turn_order"]] = j["transcript"]
                    if j.get("end_of_turn"): mark["last"] = time.time()
                elif t == "Termination": mark["end"] = time.time(); return
                elif t == "Error": mark["error"] = clean(j); return
        except Exception as e: mark.setdefault("error", clean(repr(e)))
    h = threading.Thread(target=hear); h.start(); step = RATE // 5
    begin = max(begin, time.time())
    try:
        for i in range(0, len(p), step):
            time.sleep(max(0, begin + (i + step) / 2 / RATE - time.time())); ws.send_binary(p[i:i+step] if len(p[i:i+step]) >= 640 else p[i:i+step].ljust(640, b"\0"))
        ws.send(json.dumps({"type": "ForceEndpoint"})); ws.send(json.dumps({"type": "Terminate"}))
    except Exception as e: mark.setdefault("error", clean(repr(e)))
    h.join(60); ws.close(); rel = begin + secs(p)
    if "end" not in mark: raise Refused("stream: " + str(mark.get("error", "no end")))
    return " ".join(turns[k] for k in sorted(turns)), mark["end"] - rel, {"last_turn": round(mark.get("last", 0) - rel, 2), "model": mark.get("model")}

# ---------- one measurement: (text, seconds after release, notes)
def lang(l): return {"speech_models": ["universal-2"], "language_code": l}
def measure(way, l, s, ks):
    p = pcm(l, s); k = ks[0]; note = {}
    if way in ("u2.wav", "u2.flac", "s37.wav"):
        d = Door("api.assemblyai.com", k, "/v2/transcript?limit=1"); t = time.time()
        text = job(k, flac(p) if way.endswith("flac") else wav(p), lang(l) if way[0] == "u" else {"speech_models": ["assemblyai-stt-3-7"], "language_code": l}, door=d)
    elif way in ("sync.wav", "sync.flac"):
        d = syncdoor(k); t = time.time(); text = sync(d, flac(p) if way.endswith("flac") else wav(p), "audio/flac" if way.endswith("flac") else "audio/wav", {"language_codes": [l]})
    elif way.endswith(".parallel"):             # after release: pieces of about 20 s, all at once, each on its own key
        ps = cuts(p, 20, 35); doors = [syncdoor(ks[i % len(ks)]) if way[0] == "s" else Door("api.assemblyai.com", ks[i % len(ks)], "/v2/transcript?limit=1") for i in range(len(ps))]
        note["pieces"] = len(ps); t = time.time()
        with ThreadPoolExecutor(len(ps)) as x:
            text = " ".join(x.map(lambda a: sync(a[1], wav(a[0]), "audio/wav", {"language_codes": [l]}) if way[0] == "s" else job(a[1].key, wav(a[0]), lang(l), door=a[1]), zip(ps, doors)))
    elif way.startswith("stream"):
        text, sec, note = stream(k, p, time.time() + 1, "assemblyai-stt-3-7-realtime" + ("-agent" if way.endswith("agent") else ""), l); return text, sec, note
    else:                                       # while talking, cut at pauses; every piece leaves at its cut (u2) or as it is spoken (live, dict)
        ps = cuts(p, 15, 40) if way[0] == "u" else cuts(p, 60, 110); note["pieces"] = len(ps); note["last_piece"] = round(secs(ps[-1]), 1)
        begin = time.time() + 2; t = begin + secs(p); at, todo = begin, []
        for i, q in enumerate(ps): todo.append((q, at, ks[i % len(ks)])); at += secs(q)
        def go(a):
            q, b, key = a
            if way[0] == "u":
                time.sleep(max(0, b + secs(q) - 1.5 - time.time())); d = Door("api.assemblyai.com", key, "/v2/transcript?limit=1"); time.sleep(max(0, b + secs(q) - time.time())); return job(key, wav(q), lang(l), door=d)
            time.sleep(max(0, b - 1.2 - time.time()))
            return live(key, q, b, "sync.assemblyai.com", {"language_codes": [l]}) if way[0] == "l" else live(key, q, b, "dictation.assemblyai.com", {"language_codes": [l], "rewrite_mode": "fast"})
        with ThreadPoolExecutor(len(ps)) as x: text = " ".join(x.map(go, todo))
    return text, time.time() - t, note

def one(way, l, s, ks):
    quiet(); name = f"{way} {l}-{s}"
    if load()["cost"] > CAP: print("STOP: the cap is reached"); return
    spent(WAYS[way][0], secs(pcm(l, s)))
    try: text, sec, note = measure(way, l, s, ks); acc = B.accuracy(ref(l, s), text); err = None
    except Exception as e: err = clean(repr(e))
    def put(d):
        c = d["cells"].setdefault(way, {}).setdefault(f"{l}-{s}", {"secs": [], "acc": [], "errors": [], "notes": [], "texts": []})
        if err: c["errors"].append(err)
        else: c["secs"].append(round(sec, 2)); c["acc"].append(acc); c["notes"].append(note); c["texts"].append(text)
    update(put); print(time.strftime("%H:%M:%S"), name, err or f"{sec:.2f} s, {acc} % {note}", flush=True)

def run(a):
    ways = [x for x in a if x in WAYS] or list(WAYS); sizes = [int(x) for x in a if x.isdigit()] or SIZES; runs = 1 if "once" in a else RUNS
    ks = good(); assert ks; plan = {0: [], 1: []}; n = 0
    for r in range(runs):
        for s in sizes:
            for w in ways:
                for l in WAYS[w][1].split():
                    c = load()["cells"].get(w, {}).get(f"{l}-{s}", {"secs": [], "errors": []})
                    if r < len(c["secs"]) or len(c["errors"]) >= 3: continue
                    plan[WAYS[w][2]].append((w, l, s, ks[n % len(ks):] + ks[:n % len(ks)])); n += 3
    for a in plan[0]: one(*a)                                            # after release: one by one, the line is its own
    def later(a): time.sleep(a[0] * 1.5); one(*a[1])
    with ThreadPoolExecutor(10) as x: list(x.map(later, enumerate(sorted(plan[1], key=lambda a: -a[2])))) if plan[1] else None

def testkeys():
    tone = wav(array.array("h", [int(8000 * ((i // 18) % 2 * 2 - 1)) for i in range(RATE)]).tobytes())
    def f(a):
        n, k = a; row = {"n": n, "valid": False, "takes_jobs": False, "says": ""}
        try:
            d = Door("api.assemblyai.com", k); x = d.ask("GET", "/v2/transcript?limit=1"); row["valid"] = x[0] == 200
            if x[0] != 200: row["says"] = f"HTTP {x[0]} " + clean(x[1].get("error", x[1])); return row
            url = need(d.ask("POST", "/v2/upload", tone, "application/octet-stream"))["upload_url"]
            x = d.ask("POST", "/v2/transcript", json.dumps({"audio_url": url, "speech_models": ["universal-2"], "language_code": "en"}), "application/json")
            row["takes_jobs"] = x[0] == 200; row["says"] = "" if x[0] == 200 else f"HTTP {x[0]} " + clean(x[1].get("error", x[1]))
            y = syncdoor(k).ask("POST", "/v1/transcribe", head({}, "audio/wav") + tone + TAIL, FORM); row["sync"] = y[0] if y[0] == 200 else f"HTTP {y[0]} " + clean(y[1])
        except Exception as e: row["says"] = clean(repr(e))
        return row
    with ThreadPoolExecutor(5) as x: rows = list(x.map(f, enumerate(keys(), 1)))
    update(lambda d: d.__setitem__("keys", rows))
    for r in rows: print(f"key {r['n']:2}: valid {r['valid']}, takes jobs {r['takes_jobs']}, sync {r.get('sync')} {r['says']}")

def limits():
    ks = good(); k = ks[0]; out = {}
    def put(n, v): out[n] = v; update(lambda d: d["limits"].__setitem__(n, v)); print(n, v, flush=True)
    def safe(f):
        t = time.time()
        try: x = f(); return round(time.time() - t, 2), "ok", x
        except Exception as e: return round(time.time() - t, 2), clean(repr(e)), ""
    p = pcm("en", 20); h = pcm("hr", 20)
    for kind, q, f in (("sync", p, lambda: sync(syncdoor(k), wav(p), "audio/wav", {})), ("u2", h, lambda: job(k, wav(h), lang("hr")))):
        for n in (1, 2, 3, 8):
            quiet(); spent(kind, secs(q) * n)
            with ThreadPoolExecutor(n) as x: rs = [r[:2] for r in x.map(lambda _: safe(f), range(n))]
            put(f"{kind}: {n} at once on ONE key", rs)
    big = pcm("en", 300); long = big[:121 * RATE * 2]
    for n, sec in (("sync/transcribe 119 s", 119), ("sync/transcribe 121 s", 121)):
        spent("sync", sec); r = safe(lambda: sync(syncdoor(k), wav(big[:sec * RATE * 2]), "audio/wav", {})); put(n, r[:2])
    for sec in (119, 121):                      # sent at once, not in real time: only the limit is asked
        spent("live", sec); r = safe(lambda: live(k, big[:sec * RATE * 2], time.time() - 999, "sync.assemblyai.com", {})); put(f"sync/transcribe/live {sec} s", r[:2])
    for n, kind, f in (("Croatian on sync, code hr", "sync", lambda: sync(syncdoor(k), wav(h), "audio/wav", {"language_codes": ["hr"]})),
                       ("Croatian on sync, no code", "sync", lambda: sync(syncdoor(k), wav(h), "audio/wav", {})),
                       ("Croatian on stt-3-7, code hr", "s37", lambda: job(k, wav(h), {"speech_models": ["assemblyai-stt-3-7"], "language_code": "hr"})),
                       ("Croatian on stream.rt, no code", "rt", lambda: stream(k, h, time.time(), "assemblyai-stt-3-7-realtime", None)[0]),
                       ("Croatian on universal-2, EU address", "u2", lambda: job(k, wav(h), lang("hr"), host="api.eu.assemblyai.com"))):
        spent(kind, secs(h)); r = safe(f); put(n, [r[0], r[1], f"{B.accuracy(ref('hr', 20), r[2])} % right" if r[2] else "", r[2][:160]])

def cells(): return [(w, l, s) for w in WAYS for l in WAYS[w][1].split() for s in SIZES]
def table():
    d = load()
    for l in ("en", "hr"):
        print(f"\n| {l.upper()} | " + " | ".join(f"{s} s" for s in SIZES) + " |\n|" + "---|" * (len(SIZES) + 1))
        for w in WAYS:
            if l not in WAYS[w][1]: continue
            row = []
            for s in SIZES:
                c = d["cells"].get(w, {}).get(f"{l}-{s}", {}); e = len(c.get("errors", []))
                row.append((f"{st.median(c['secs']):.2f} ({min(c['secs']):.2f}-{max(c['secs']):.2f}), {round(st.median(c['acc']))} %" if c.get("secs") else "no") + (f", {e} failed" if e else ""))
            print(f"| {w} | " + " | ".join(row) + " |")
    print(f"\nfree credit used, counted: ${d['cost']:.2f}")
def check():
    d, bad = load(), []
    for w, l, s in cells():
        c = d["cells"].get(w, {}).get(f"{l}-{s}", {})
        if len(c.get("secs", [])) < RUNS and len(c.get("errors", [])) < 3: bad.append(f"{w} {l}-{s}")
    if not d["keys"]: bad.append("keys")
    if len(d["limits"]) < 15: bad.append("limits")
    print("OK: every cell measured or explained" if not bad else f"MISSING {len(bad)}: " + ", ".join(bad[:10])); sys.exit(bool(bad))
def main(a, bench):
    global B; B = bench; a = a or ["check"]
    {"clips": clips, "keys": testkeys, "run": lambda: run(a[1:]), "limits": limits, "table": table, "check": check, "cost": lambda: print(load()["cost"])}[a[0]]()
