#!/usr/bin/env python3
"""VX1 (Marko, 23.12.2026: "Please remove Whisper Flow from my application. Chirp is the main engine. Rename engine to models
because it's much easier to understand."). Fails the build when the removed program is back in the app, when a text he READS
says engine, or when Gemini Transcribe 1 (v122, before it Chirp 3) is not the default and the first model. Code names, ids, API paths and log lines keep "engine"."""
import pathlib, re, sys
root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2] / "mac")
bad = []
src, page = sorted((root / "Sources").glob("*.swift")), sorted((root / "Resources").rglob("*"))
page = [p for p in page if p.suffix in (".html", ".js")]
for p in src + page:
    for n, l in enumerate(p.read_text(errors="replace").splitlines(), 1):
        if re.search("wis" + "pr", l, re.I): bad.append(f"{p.name}:{n} the removed program: {l.strip()[:110]}")
WORD = re.compile(r"\bengines?\b", re.I)
def read_by_him(s):
    s = s.replace("\\n", " ")
    s = re.sub(r"\\\([^()]*(\([^()]*\)[^()]*)*\)", "", s)                         # Swift interpolation is code
    s = re.sub(r'\\"engines?\\"|/engines?\b[^ ]*|\bengine=|\bengine <id>|<engine>|Voice Engine', "", s)   # API names, an app's name
    return WORD.search(s) and (" " in s.strip() or s.strip() in ("Engine", "Engines"))
for p in src:
    for n, l in enumerate(p.read_text().splitlines(), 1):
        c = l.strip()
        if c.startswith(("//", "*")) or re.search(r"appendLog\(|out\.append\(\(|^t\(|return \[\(\"|print\(String", c): continue
        c = re.sub(r"\s//.*", "", c)
        for s in re.findall(r'"((?:[^"\\]|\\.)*)"', c):
            if read_by_him(s): bad.append(f"{p.name}:{n} he reads: {s[:110]}")
for p in page:
    t = p.read_text()
    if p.suffix == ".html":
        t = re.sub(r"<script.*?</script>|<style.*?</style>|<!--.*?-->", "", t, flags=re.S)
        tabs = [(re.search(r'data-name="([^"]*)"', m) or re.search(r'data-tab="([^"]*)"', m))[1] for m in re.findall(r'<main [^>]*>', t)]   # the word on the tab
        shown = tabs + re.findall(r">([^<]+)<", t) + re.findall(r'(?:data-title|title|aria-label|placeholder)="([^"]*)"', t)
    else:
        shown = [s for l in t.splitlines() if l.strip().startswith("s(") for s in re.findall(r'"([^"]*)"', l)[1:4]]
    bad += [f"{p.name} he reads: {s.strip()[:110]}" for s in shown if WORD.search(s)]
cat = (root / "Sources/Catalog.swift").read_text()
if 'static let main = "google_transcribe"' not in cat: bad.append("Catalog.main is not google_transcribe")       # v122
for o in ("qualityRank", "orderEN", "orderHR"):
    if not re.search(rf'static let {o} = \["google_transcribe", "google_chirp"', cat): bad.append(f"{o} does not begin with Gemini Transcribe 1, then Chirp 3")
for p in src:
    if re.search(r'\?\? "assemblyai"|id = "assemblyai"', p.read_text()): bad.append(f"{p.name}: a default is still AssemblyAI")
print("\n".join("FAIL: " + b for b in bad) or "ok: the removed program is gone, he reads model everywhere, Gemini Transcribe 1 is the main model")
sys.exit(1 if bad else 0)
