#!/bin/bash
# v112 (Marko, 23.12.2026: "FOR VOX TO TEXT WHILE WAITING FOR TRANSCRIPTION THE STATUS I CAN SEE ON MENU BAR SHOULD BE ALSO UNDER BLOB ...
# ALSO BUILT IN ALARM WHICH WRITES A LOG IF TRANSCRIPTION IS TAKING TOO LONG OR FAILS"): the ellipse shows the menu bar's own string, and
# every way a take can end goes past the alarm. The behaviour (late model, failing model, equal texts): --selftest.
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 2
bad=0
fail() { echo "FAIL: $1"; bad=1; }
TICK=$(sed -n '/private func tick()/,/^    }/p' RecordingIndicator.swift)
echo "$TICK" | grep -q 'statusLine' || fail "the ellipse does not read the menu bar's own line"
grep -v 'let waits = \|text: ' RecordingIndicator.swift | grep -nE '"[^"]*(writing it down|auto correct)' && fail "the ellipse has a wording of its own"
echo "$TICK" | grep -q 'takeModel' || fail "the ellipse does not name the take's model (v113)"
grep -q 'WaitAlarm.selfTests()' main.swift || fail "the alarm's self test is not run"
grep -q 'RecordingIndicator.selfTests()' main.swift || fail "the self test of the text under the ellipse is not run"
P=$(sed -n '/func process(_ taken: URL)/,/^    }/p' main.swift)
echo "$P" | grep -q 'watch.end(error: why)' || fail "a failed take writes no alarm"
echo "$P" | grep -q 'watch.end()' || fail "a slow take writes no alarm"
sed -n '/func cancelProcessing()/,/^    }/p' main.swift | grep -q 'watch?.cancel()' || fail "a take he gives up on writes no alarm"
grep -q 'WaitAlarm.file' QuickPanel.swift || fail "the settings page does not show where the alarm log is"
[ $bad = 0 ] && echo "ok: the ellipse shows the menu bar's text while he waits, slow and failed takes go to the alarm log"
exit $bad
