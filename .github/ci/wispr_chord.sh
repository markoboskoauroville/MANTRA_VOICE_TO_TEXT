#!/bin/bash
# v106 (Marko, 23.12.2026: "when Vox is active: F1 is pressing Control Command, so everything will work because the app is
# actually designed to work with Control Command"): the English key sends Wispr's own shortcut for start and for stop, and is
# taken by a tap ahead of Wispr's (measured: the real F1 reaches the head of the session, but not always the hot key).
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 2
bad=0
grep -q 'link("start")' EnglishRoad.swift && { echo "FAIL: Wispr is still started by its link"; bad=1; }
[ "$(grep -c 'chord()' EnglishRoad.swift)" -ge 3 ] || { echo "FAIL: start and stop do not both send Control+Command"; bad=1; }
grep -q 'TapGuard("vox talk key"' EnglishRoad.swift || { echo "FAIL: F1 is not taken ahead of Wispr's tap"; bad=1; }
grep -q 'EnglishKey.arm' main.swift || { echo "FAIL: the tap for F1 is never armed"; bad=1; }
grep -q 'EnglishKey.selfTests' main.swift || { echo "FAIL: the key's self test is not run"; bad=1; }
[ $bad = 0 ] && echo "ok: F1 = Control+Command to Wispr, start and stop, ahead of Wispr's tap"
exit $bad
