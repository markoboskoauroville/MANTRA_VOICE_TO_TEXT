#!/usr/bin/env python3
"""VTG1 (Marko, 24.12.2026: "Don't use chirp. Use the most more advanced model"; S2: only keys proven free tier, then his yes to the free tier's terms).
Google's gemini-transcribe-1 is in the list as its own model, with its own small ring of keys, it is the main model, and never a stand-in for another one."""
import pathlib, re, sys
S = pathlib.Path(__file__).resolve().parents[2] / "mac/Sources"
r = lambda f: (S / f).read_text()
cat, bad = r("Catalog.swift"), []
def need(ok, why):
    if not ok: bad.append(why)
spec = re.search(r'EngineSpec\(id: "google_transcribe".*', cat)
need(spec and "ring: .geminiFree" in spec[0] and "onlyPicked: true" in spec[0], "no google_transcribe entry on the geminiFree ring, onlyPicked")
need("models/gemini-transcribe-1:generateContent" in r("Adapters.swift") and "Ring.run(.geminiFree)" in r("Adapters.swift"), "no adapter for gemini-transcribe-1 on that ring")
need('case "google_transcribe"' in r("Chain.swift"), "Chain does not run it")
need("p == .geminiFree" in r("Keys.swift") and "geminiFreeKeys" in r("Keys.swift"), "the ring is not limited to the keys proven free")
need("!s.onlyPicked" in r("ModelRoad.swift"), "ModelRoad may choose it by itself")
need('"google_transcribe"' not in r("Fallback.swift").split("static let standard")[1].split("\n")[0], "it is in the automatic fallback order")
need('id != "google_transcribe"' in r("Frankfurt.swift"), "it would go to the relay, which has other keys")
need('static let main = "google_transcribe"' in cat, "it is not the main model")
print("\n".join("FAIL: " + b for b in bad) or "ok: gemini-transcribe-1 is in the list, the main model, on proven free keys only")
sys.exit(bool(bad))
