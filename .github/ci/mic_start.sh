#!/bin/bash
# v119 (Marko, 24.12.2026: "My voice to text is frozen"): the microphone never starts on the main thread, a start that does not answer
# is given up and said in the ellipse. The behaviour (a start that hangs, the speakers, the next start): --selftest.
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 2
bad=0
fail() { echo "FAIL: $1"; bad=1; }
RUN=$(sed -n '/static func run(/,/^    }/p' CaptureStart.swift 2>/dev/null)
echo "$RUN" | grep -q 'queue.async(execute: start)' || fail "the start does not run on a queue of its own"
echo "$RUN" | grep -qE '(^|[;[:space:]])start\(\)' && fail "the start runs where it is called (the main thread)"
echo "$RUN" | grep -q 'startRunning on' && echo "$RUN" | grep -q 'after %.3f s' || fail "no log line before and after startRunning"
echo "$RUN" | grep -q 'asyncAfter(deadline: .now() + limit)' || fail "a start that does not answer is never given up"
grep -q 'defer { done = nil' CaptureStart.swift || fail "the timer of the limit keeps the replaced session (v126)"
[ "$(grep -c 'replaced = \[\]' Hands.swift)" = 2 ] && grep -q 'replaced.append(old)' Hands.swift || fail "a replaced session is freed inside the take (v127: silence from that moment on)"
# every startRunning in the sources: inside Recorder.build (run by CaptureStart) or sent to a queue
grep -n 'startRunning()' *.swift | grep -v '^[^:]*:[0-9]*: *//' | grep -v 'async {' | grep -v '^Hands.swift:' && fail "a startRunning on the calling thread"
[ "$(grep -c 'startRunning()' Hands.swift)" = 1 ] && sed -n '/private static func build(/,/^    }/p' Hands.swift | grep -q 's.startRunning()' || fail "the take's startRunning is not in Recorder.build"
[ "$(grep -c 'Recorder.build(' Hands.swift)" = 1 ] && grep -A1 'CaptureStart.run("\\(dev' Hands.swift | grep -q 'Recorder.build(' || fail "Recorder.build is not run by CaptureStart"
grep -q 'CaptureStart.selfTests()' main.swift || fail "the self test of a hanging start is not run"
sed -n '/func listen() {/,/^    }/p' main.swift | grep -q 'noticeUntil = Date()' || fail "the ellipse does not say that the microphone did not start"
sed -n '/private func tick()/,/^    }/p' RecordingIndicator.swift | grep -q 'noticeUntil' || fail "the ellipse does not read the notice"
[ $bad = 0 ] && echo "ok: the microphone starts beside the main thread and is given up when it does not answer"
exit $bad
