#!/bin/bash
# VG2b (Marko, 23.12.2026, chose "F2 starts Croatian"): F2 while Wispr Flow holds the English take ends Wispr's take and the same
# press starts a Croatian take of Vox. Fails the build if F2 only ends it again, or if F2 loses its place ahead of Wispr's key filter.
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 2
bad=0
fail() { echo "FAIL: $1"; bad=1; }
PRESS=$(sed -n '/static func press(english: Bool/,/^    }/p' EnglishRoad.swift)
echo "$PRESS" | grep -q 'if phase != .idle { stop(); return keyIsSpent(english: english) }' || fail "a key during Wispr's take is not asked whether it goes on to Vox"
grep -q 'static func keyIsSpent(english: Bool) -> Bool { english }' EnglishRoad.swift || fail "F2 only ends Wispr's take, no Croatian take starts"
KEY=$(sed -n '/^    func keyPressed(lang: String)/,/^    }/p' main.swift)
echo "$KEY" | grep -q '^        ownKey(lang: lang)$' || fail "a key Wispr does not keep does not reach Vox"
grep -q 'EnglishKey.arm(filtered)' main.swift && grep -q 'filtered.append((c2' main.swift || fail "F2 is not taken ahead of Wispr's key filter"
grep -q 'F2 during Wispr' EnglishRoad.swift || fail "the self test of F2 during Wispr's take is gone"
[ $bad = 0 ] && echo "ok: F2 during Wispr's take ends it and starts a Croatian take of Vox"
exit $bad
