#!/bin/bash
# VG1b (Marko, 23.12.2026: "when I am dictating, I need to see the overlay showing which language I am dictating in").
# Fails the build if the bottom ellipse stops naming the language, or if the word is remembered from the start of the take
# instead of being read on every tick. The word itself (en, hr, auto): --selftest.
cd "$(dirname "$0")/../../mac/Sources" || exit 1
F=RecordingIndicator.swift; bad=0
fail() { echo "FAIL: $1"; bad=1; }
grep -q 'static func word(_ lang: String) -> String' $F || fail "no RecordingIndicator.word(lang)"
TICK=$(sed -n '/private func tick()/,/^    }/p' $F)
echo "$TICK" | grep -q 'word(HearEngine.current.lang)' || fail "tick() does not read the language at the moment"
[ "$(grep -c 'HearEngine.current.lang' $F)" = 1 ] || fail "the language must be read in one place, tick()"
sed -n '/override func draw/,/^    }/p' $F | grep -q 'word' || fail "BarsView does not draw the word"
grep -q 'RecordingIndicator.word("en") == "EN"' main.swift && grep -q 'RecordingIndicator.word("hr") == "HR"' main.swift || fail "the self test of the word is gone"
[ $bad = 0 ] && echo "ok: the ellipse names the take's language, read on every tick"
exit $bad
