#!/usr/bin/env python3
"""Speed of Vox to Txt, stage by stage (V3, 22.12.2026). Runs the INSTALLED app's own code, changes nothing in it.

  speed_bench.py clips            make the six clips (say: Samantha EN, Lana HR; 5, 20, 60 s; 48 kHz 24-bit mono AIFF as Recorder's)
  speed_bench.py engines [ids]    release-to-words stage: `--hear <engine> <clip> <lang> --only`, 3 runs, free engines only
                                  (--only: no statistics, no ratings and no fallback are touched)
  speed_bench.py correct          correction stage: `--correct grammar` on each clip's own text, 3 runs (Groq first: free)
  speed_bench.py connect          what a NEW connection costs to each engine's host (curl, no key, no audio)
  speed_bench.py wispr            Wispr Flow's OWN stored latency per take length (other clips; numbers only, no text read) and
                                  the same-clip cells marked "not run" until Marko frees the Mac
  speed_bench.py table            medians as a markdown table
  speed_bench.py assembly ...     every model and way of AssemblyAI (tests/assembly_bench.py: clips, keys, run, limits, table, check)
  speed_bench.py check            exit 0 only when every cell has 3 runs or a stated reason
Data: ~/Library/Caches/vox-speed-bench (clips, results.json). Every run is a new process = a cold connection, as after a pause
between two dictations. Paid engines (soniox, elevenlabs) are never called.
"""
import json, os, re, statistics as st, subprocess, sys, time, unicodedata
APP = "/Applications/Vox to Txt (Mantra).app/Contents/MacOS/Vox to Txt (Mantra)"
D = os.path.expanduser("~/Library/Caches/vox-speed-bench"); R = D + "/results.json"
FREE = ["parakeet", "whisper", "groq_turbo", "groq_v3", "cloudflare", "gemini", "deepgram", "assemblyai", "speechmatics", "google_v1", "google_chirp"]
RUNS = 3
EN = """Please send the new schedule to the whole team before lunch, and ask them to confirm the rehearsal on Friday.
The mixer needs a new cable, so I will stop at the shop on the way to the studio and buy two of them.
After that we can record the drums, listen to the first take together, and decide if the tempo is right.
If the weather stays dry, we will also film a short video outside, near the old bridge, with two cameras and one light.
I would like to finish the edit on Monday, because the client wants to see the first version early in the week.
Remember to copy all the recordings to the second disk, and write the names of the songs in the document.
The last thing is the poster. The letters are too small, the picture is a little dark, and the date is missing.
When everything is ready, call me, and we will go through the list one more time before we publish it on the page.
Then we can rest for a day and start with the plan for the next concert in the spring.
My sister will bring the old photographs, and we can choose three of them for the cover."""
HR = """Molim te pošalji novi raspored cijeloj ekipi prije ručka i pitaj ih mogu li potvrditi probu u petak.
Mikseta treba novi kabel, pa ću na putu do studija stati u dućanu i kupiti dva komada.
Nakon toga možemo snimiti bubnjeve, zajedno poslušati prvu snimku i odlučiti je li tempo dobar.
Ako vrijeme ostane suho, snimit ćemo i kratki video vani, blizu starog mosta, s dvije kamere i jednim svjetlom.
Volio bih završiti montažu u ponedjeljak, jer naručitelj želi vidjeti prvu verziju početkom tjedna.
Ne zaboravi kopirati sve snimke na drugi disk i napisati imena pjesama u dokument.
Zadnja stvar je plakat. Slova su premala, slika je malo tamna, a datum nedostaje.
Kad sve bude spremno, nazovi me, pa ćemo još jednom proći kroz popis prije objave na stranici.
Onda se možemo odmoriti jedan dan i početi s planom za sljedeći koncert na proljeće.
Moja sestra će donijeti stare fotografije, pa možemo izabrati tri za naslovnicu."""
KEYS = [(l, s) for l in ("en", "hr") for s in (5, 20, 60)]

def load(): return json.load(open(R)) if os.path.exists(R) else {"clips": {}, "engines": {}, "correct": {}, "connect": {}}
def save(d):
    os.makedirs(D, exist_ok=True); json.dump(d, open(R + ".new", "w"), ensure_ascii=False, indent=1); os.replace(R + ".new", R)
def clip(l, s): return f"{D}/{l}-{s:02d}.aiff"
def seconds(f): return float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", f], capture_output=True, text=True).stdout)

def clips():
    d = load(); os.makedirs(D, exist_ok=True)
    for l, s in KEYS:
        words, voice, tmp = (EN if l == "en" else HR).split(), ("Samantha" if l == "en" else "Lana"), D + "/tmp.aiff"
        def dur(n, rate=170):
            subprocess.run(["say", "-v", voice, "-r", str(rate), "-o", tmp, " ".join(words[:n])], check=True); return seconds(tmp)
        lo, hi = 3, len(words)
        while lo < hi:                                   # the most words that still fit under the length
            m = (lo + hi + 1) // 2
            if dur(m) <= s: lo = m
            else: hi = m - 1
        dur(lo)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", tmp, "-ac", "1", "-ar", "48000", "-c:a", "pcm_s24be", clip(l, s)], check=True)
        d["clips"][f"{l}-{s}"] = {"seconds": round(seconds(clip(l, s)), 1), "text": " ".join(words[:lo]), "voice": voice}
        print(l, s, d["clips"][f"{l}-{s}"]["seconds"], "s", lo, "words"); os.remove(tmp)
    save(d)

def norm(t): return re.sub(r"[^\w\s]", " ", unicodedata.normalize("NFC", t.lower())).split()
def accuracy(ref, got):
    a, b = norm(ref), norm(got); row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        prev, row[0] = row[0], i
        for j, y in enumerate(b, 1): prev, row[j] = row[j], min(row[j] + 1, row[j-1] + 1, prev + (x != y))
    return max(0, round(100 * (1 - row[-1] / max(1, len(a)))))

def engines(ids):
    assert not set(ids) - set(FREE), "free engines only"
    for run in range(RUNS):                              # round by round, so a slow minute does not hit one engine only
        for l, s in KEYS:
            for e in ids:
                d = load(); cell = d["engines"].setdefault(e, {}).setdefault(f"{l}-{s}", {"secs": [], "acc": [], "errors": []})
                if len(cell["secs"]) >= RUNS or len(cell["errors"]) >= 2: continue
                w = time.time()
                try: p = subprocess.run([APP, "--hear", e, clip(l, s), l, "--only"], capture_output=True, text=True, timeout=180).stdout
                except subprocess.TimeoutExpired: p = "FAILED: over 180 s"
                m = re.match(r"([\d.]+) s [^:]*: ?(.*)", p, re.S)
                if m:
                    said = re.split(r"\n(?:ring|route):", m[2])[0].strip()
                    cell["secs"].append(float(m[1])); cell["acc"].append(accuracy(d["clips"][f"{l}-{s}"]["text"], said))
                    if "ring:" in p: cell["ring"] = cell.get("ring", 0) + 1
                    note = f"{m[1]} s, {cell['acc'][-1]} %"
                else: cell["errors"].append(p.strip()[:160]); note = p.strip()[:120]
                save(d); print(time.strftime("%H:%M:%S"), f"run {run+1}", e, l, s, note, f"(process {time.time()-w:.1f} s)", flush=True)

def correct():
    d = load()
    for l, s in KEYS:
        c = d["correct"].setdefault(f"{l}-{s}", {"secs": [], "by": [], "errors": []})
        while len(c["secs"]) < RUNS and len(c["errors"]) < 2:
            p = subprocess.run([APP, "--correct", "grammar", d["clips"][f"{l}-{s}"]["text"]], capture_output=True, text=True, timeout=120).stdout
            m = re.search(r"^([\d.]+) s by ([^:]+):", p, re.M)
            if m: c["secs"].append(float(m[1])); c["by"].append(m[2])
            else: c["errors"].append(p.strip()[-160:])
            save(d); print(l, s, c["secs"][-1:] , c["by"][-1:], c["errors"][-1:], flush=True)

HOSTS = {"groq": "api.groq.com", "deepgram": "api.deepgram.com", "assemblyai": "api.assemblyai.com", "speechmatics": "asr.api.speechmatics.com",
         "cloudflare": "api.cloudflare.com", "gemini": "generativelanguage.googleapis.com", "google_v1": "speech.googleapis.com", "google_chirp": "us-speech.googleapis.com", "anthropic": "api.anthropic.com"}
def connect():
    d = load()
    for n, h in HOSTS.items():
        rows = []
        for _ in range(RUNS):
            o = subprocess.run(["curl", "-s", "-o", "/dev/null", "-m", "15", "-w", "%{time_namelookup} %{time_connect} %{time_appconnect} %{time_starttransfer}", f"https://{h}/"], capture_output=True, text=True).stdout.split()
            rows.append([float(x) * 1000 for x in o])
        med = [round(st.median(c)) for c in zip(*rows)]
        d["connect"][n] = {"dns": med[0], "tcp": med[1], "tls_ready": med[2], "first_byte": med[3]}; print(n, d["connect"][n])
    save(d)

WHY = "not run: needs Marko's microphone and keyboard for 4 minutes and about 500 of his Wispr words"
def wispr():
    import sqlite3
    c = sqlite3.connect("file:" + os.path.expanduser("~/Library/Application Support/Wispr Flow/flow.sqlite") + "?mode=ro", uri=True)
    rows = c.execute("select duration, e2eLatency from History where status='formatted' and e2eLatency is not null").fetchall()
    out = {}
    for lo, hi in ((0, 3), (3, 8), (8, 15), (15, 30), (30, 120)):
        v = [b / 1000 for a, b in rows if lo <= a < hi]
        if v: out[f"{lo}-{hi} s"] = {"n": len(v), "median": round(st.median(v), 2), "max": round(max(v), 2)}
    def put(d):
        d["wispr_own"] = out; w = d.setdefault("wispr", {})
        for l, s in KEYS: w.setdefault(f"{l}-{s}", {"secs": [], "errors": [WHY]})
    d = load(); put(d); save(d); print(json.dumps(out, indent=1))

def med(v): return f"{st.median(v):.2f}" if v else None
def table():
    d = load(); head = [f"{l.upper()} {s} s" for l, s in KEYS]
    print("| Engine | " + " | ".join(head) + " |\n|" + "---|" * (len(head) + 1))
    for e in FREE:
        row = []
        for l, s in KEYS:
            c = d["engines"].get(e, {}).get(f"{l}-{s}", {})
            row.append(f"{med(c['secs'])} ({round(st.median(c['acc']))} %)" if c.get("secs") else "no: " + (c.get("errors") or ["not run"])[0][:40])
        print(f"| {e} | " + " | ".join(row) + " |")
    print("| + grammar | " + " | ".join(med(d["correct"].get(f"{l}-{s}", {}).get("secs")) or "-" for l, s in KEYS) + " |")

def check():
    d, bad = load(), []
    for e in FREE:
        for l, s in KEYS:
            c = d["engines"].get(e, {}).get(f"{l}-{s}", {})
            if len(c.get("secs", [])) < RUNS and not c.get("errors"): bad.append(f"{e} {l} {s}")
    bad += [f"correct {l} {s}" for l, s in KEYS if len(d["correct"].get(f"{l}-{s}", {}).get("secs", [])) < RUNS and not d["correct"].get(f"{l}-{s}", {}).get("errors")]
    bad += [f"wispr {l} {s}" for l, s in KEYS if len(d.get("wispr", {}).get(f"{l}-{s}", {}).get("secs", [])) < RUNS and not d.get("wispr", {}).get(f"{l}-{s}", {}).get("errors")]
    print("OK: every cell measured or explained" if not bad else f"MISSING {len(bad)}: " + ", ".join(bad[:12])); sys.exit(bool(bad))

a = sys.argv[1:] or ["check"]
{"clips": clips, "engines": lambda: engines(a[1:] or FREE), "correct": correct, "connect": connect, "wispr": wispr, "table": table, "check": check,
 "assembly": lambda: __import__("assembly_bench").main(a[1:], sys.modules["__main__"])}[a[0]]()
