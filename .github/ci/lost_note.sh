#!/bin/bash
# v107 (Marko, 23.12.2026: "When text does not land anywhere ... They open one, like a post-it, on the screen when all the text is
# written, and then down there, I can copy, and then I can paste."): the note exists, is shown when a take landed nowhere, never
# takes the keyboard, and a take is never pasted into a box of ANOTHER app than the one in front. The rules themselves: --selftest.
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 2
bad=0
need() { grep -q "$1" "$2" 2>/dev/null || { echo "FAIL: $3"; bad=1; }; }
need 'LostNote.shared.show(' main.swift "a take that landed nowhere shows no note"
need 'LostNote.selfTests()' main.swift "the note's self test is not run"
need 'TextTarget.aimTests()' main.swift "the self test of where a take goes is not run"
need 'TextTarget.shared.resolveForTyping()' Hands.swift "a take still goes to the last box of any app"
need 'nonactivatingPanel' LostNote.swift "the note can take the front"
need 'canBecomeKey: Bool { false }' LostNote.swift "the note can take the keyboard"
if grep -nE 'NSApp\.activate|makeKey' LostNote.swift 2>/dev/null; then echo "FAIL: the note takes the focus"; bad=1; fi
[ $bad = 0 ] && echo "ok: a take that lands nowhere is shown in the note, focus untouched"
exit $bad
