#!/usr/bin/env python3
"""VB1 live check: shows the blob by the .indicator hook (no take, nothing typed, no focus taken) over the app in front and
compares the blob's real window frame with the frame of the focused text field. Usage: blob_place_live.py [paused|transcribing|recording] [out.png]
Prints both frames (top-left points); exit 0 = they do not touch, 1 = they do, 3 = no text field is focused, 2 = no blob seen."""
import sys, time, subprocess
from AppKit import NSWorkspace
from Foundation import NSDistributedNotificationCenter
from ApplicationServices import (AXUIElementCreateSystemWide, AXUIElementCopyAttributeValue, AXUIElementGetPid, AXValueGetValue,
                                 kAXValueCGPointType, kAXValueCGSizeType)
import Quartz
state = sys.argv[1] if len(sys.argv) > 1 else "paused"

def attr(e, k):
    r, v = AXUIElementCopyAttributeValue(e, k, None); return v if r == 0 else None
def rect(e):
    p, s = attr(e, "AXPosition"), attr(e, "AXSize")
    if p is None or s is None: return None
    p = AXValueGetValue(p, kAXValueCGPointType, None)[1]; s = AXValueGetValue(s, kAXValueCGSizeType, None)[1]
    return (p.x, p.y, s.width, s.height)
def blob():
    for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, Quartz.kCGNullWindowID):
        b = w["kCGWindowBounds"]
        if "Vox to Txt" in w.get("kCGWindowOwnerName", "") and w["kCGWindowLayer"] == 27 and b["Width"] >= 186:
            return (b["X"], b["Y"], b["Width"], b["Height"])

if blob(): print("a blob is already up: he is dictating, not tested"); sys.exit(2)
f = attr(AXUIElementCreateSystemWide(), "AXFocusedUIElement")
role = attr(f, "AXRole") if f else None
field = rect(f) if role in ("AXTextArea", "AXTextField", "AXComboBox") else None
print("front:", NSWorkspace.sharedWorkspace().frontmostApplication().localizedName(), "| focused:", role, "| field:", field)
NSDistributedNotificationCenter.defaultCenter().postNotificationName_object_userInfo_deliverImmediately_(
    "com.mantra.voicetotext.indicator", None, {"seconds": "4", "state": state}, True)
b = None
for _ in range(20):
    time.sleep(0.1); b = blob()
    if b: break
print("blob:", b)
if not b: sys.exit(2)
if len(sys.argv) > 2:
    # the strip around the blob only (wincap takes the app's own window, the blob is not in it)
    subprocess.run(["screencapture", "-x", "-R%d,%d,1000,240" % (b[0] - 407, b[1] - 110), sys.argv[2]])
if not field: sys.exit(3)
hit = b[0] < field[0] + field[2] and field[0] < b[0] + b[2] and b[1] < field[1] + field[3] and field[1] < b[1] + b[3]
print("OVERLAP" if hit else "clear"); sys.exit(1 if hit else 0)
