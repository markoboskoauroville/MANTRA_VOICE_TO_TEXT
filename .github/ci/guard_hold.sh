#!/bin/bash
# v123 (Marko, 24.12.2026: "my transcription should wait in a queue until this stops and then paste it"): every place that keeps a take
# out of the window of a Macro Recorder job. The rules: --selftest "guard: ..."; live: private repo tools/vtf/guard_check.sh.
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 2
bad=0
need() { echo "$1" | grep -q "$2" || { echo "FAIL: $3"; bad=1; }; }
part() { sed -n "/$1/,/^    }/p" "$2"; }
need "$(part 'private func remember(' Target.swift)" 'GuardHold.standing' "the job's box is remembered as his"
need "$(part 'static func insert(' Hands.swift)" 'GuardHold.waitUntilFree()' "a take does not wait for the lock"
need "$(part 'static func insert(' Target.swift)" 'GuardHold.fell(on: pastedAt)' "a paste under a new lock is believed"
need "$(part 'static func insert(' Target.swift)" 'Typer.held = true' "a wait inside the paste is counted as typing time (v124)"
need "$(part 'static func paste(' Target.swift)" 'GuardHold.blocksKeysNow()' "a paste key is sent without asking whether a lock has just begun (v125)"
need "$(part 'func showListening()' main.swift)" 'GuardHold.glance()' "a lock during the recording is not seen"
need "$(part 'func sending(' main.swift)" 'GuardHold.glance()' "a lock while the take is written down is not seen"
need "$(part 'func finish()' main.swift)" 'lookForTake()' "his box is not looked at when the take is released"
need "$(cat main.swift)" 'GuardHold.selfTests()' "the self test is not run"
[ $bad = 0 ] && echo "ok: a take waits for the end of a lock and goes into his box"
exit $bad
