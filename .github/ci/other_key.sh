#!/bin/bash
# VG1c (Marko, 23.12.2026: "If I make a mistake, I can press F2 in the middle of dictation to change language to Croatian").
# Fails the build if the other language's key ends a take again, or if a changed take keeps the pieces already sent in the old
# language. The rule of the keys and the new cut themselves: --selftest.
cd "$(dirname "$0")/../../mac/Sources" || exit 1
bad=0
fail() { echo "FAIL: $1"; bad=1; }
KEY=$(sed -n '/private func ownKey(lang: String)/,/^    }/p' main.swift)
echo "$KEY" | grep -q 'recorder.recording, Stripe.changes(take: now, key: lang)' || fail "ownKey does not ask whether the key is the other language's"
# the branch of the other key must leave before pressed(), which ends the take (VG1 review: without this line its loss was not seen)
echo "$KEY" | sed -n '/recorder.recording, Stripe.changes/,/^        }/p' | grep -q '^            return$' || fail "the other language's key goes on to pressed() and ends the take"
echo "$KEY" | grep -q 'HearEngine.setLang(lang)' || fail "the other key does not set the language"      # setLang changes the take: one_language_road.sh
sed -n '/func change(_ engine: HearEngine)/,/^    }/p' Chunker.swift | grep -q 'taken + samples' || fail "the changed take is not cut again from its first word"
grep -q 'Stripe.changes(take: "en", key: "hr")' main.swift || fail "the self test of the keys is gone"
grep -q 'a language changed in mid take' Chunker.swift || fail "the self test of the new cut is gone"
[ $bad = 0 ] && echo "ok: the other key changes the take's language, the whole take is cut again"
exit $bad
