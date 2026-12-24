#!/bin/bash
# VB1: the blob never covers the field he types in. The self test of the placement rule, run on the INSTALLED app (or the app given as $1).
A="${1:-/Applications/Vox to Txt (Mantra).app}"
O=$("$A/Contents/MacOS/Vox to Txt (Mantra)" --selftest 2>&1)
echo "$O" | grep -E "blob place:|^FAIL|^selftest:"
[ "$(echo "$O" | grep -c '^PASS blob place:')" -ge 8 ] && echo "$O" | grep -q "^selftest: all passed" || { echo "FAIL: the placement rule is not in this app or not all passed"; exit 1; }
