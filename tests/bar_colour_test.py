#!/usr/bin/env python3
"""The resting menu-bar word VOX is drawn in the kit orange #e9853b (Marko, 26.12.2026, v132).
Asks a built app (default: mac/build, else /Applications; or give the .app path) what colour its resting view carries. Opens no window."""
import pathlib, subprocess, sys
root = pathlib.Path(__file__).resolve().parent.parent
built = root / "mac/build/Vox to Txt (Mantra).app"        # appinstall removes this extra copy; then the installed one is asked
app = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else built if built.exists() else pathlib.Path("/Applications/Vox to Txt (Mantra).app")
r = subprocess.run([str(app / "Contents/MacOS/Vox to Txt (Mantra)"), "--bar-colour"], capture_output=True, text=True, timeout=15)
got = r.stdout.strip()
if r.returncode != 0 or got != "#e9853b":
    sys.exit(f"FAIL: resting menu-bar colour is {got or r.stderr.strip()!r} (exit {r.returncode}), wanted #e9853b")
print("PASS: resting menu-bar colour #e9853b")
