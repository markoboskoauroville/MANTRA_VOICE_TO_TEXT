#!/bin/bash
# v120 (Marko, 24.12.2026: "fall back to different api key from another api provider instead of being in the loops forever"; "I am missing X
# in my block in the right corner"): live takes go through Fallback, the X and the talk key stop them. The behaviour: --selftest.
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 2
bad=0
fail() { echo "FAIL: $1"; bad=1; }
grep -q 'Fallback.selfTests()' main.swift || fail "the self test of the fallback is not run"
grep -q 'if note.live { return live(' Chain.swift || fail "a live take does not go through the fallback"
P=$(sed -n '/func process(_ taken: URL)/,/^    }/p' main.swift)
echo "$P" | grep -q 'collect(stop: stop)' && echo "$P" | grep -q 'live: true, stop: stop' || fail "a take cannot be stopped while it waits for a model"
sed -n '/func send(_ idx/,/^    }/p' Chunker.swift | grep -q 'live: true' || fail "a piece of a take has no fallback"
sed -n '/func cancelProcessing()/,/^    }/p' main.swift | grep -q 'stop?.pull()' || fail "Esc and the X do not end the wait"
sed -n '/    func pressed()/,/^    }/p' main.swift | grep -q 'stopAll(' || fail "the talk key does not stop a stuck take"
grep -q 'stopAll("X of the block")' RecordingIndicator.swift || fail "the block has no X"
sed -n '/func stopAll(/,/^    }/p' main.swift | grep -q 'History.add(' || fail "the X throws the recording away"
sed -n '/func collect(/,/^    }/p' Chunker.swift | grep -q 'join(stopper)' || fail "the pieces of a take have no share in its Stop (v121)"
echo "$P" | grep -q 'pieces?.dead == true' || fail "with every model dead all of them are asked twice (v121)"
grep -q 'fallback_1' ../Resources/settings/index.html || fail "the order is not on the settings page"
[ $bad = 0 ] && echo "ok: another provider when a model does not answer, one X to stop it"
exit $bad
