#!/bin/sh
# Exit 0 only when Vox may be quit and replaced: idle, hands off 60 s, log still 12 s, Wispr Flow not on the microphone.
# Used as: appinstall --quiet "sh ~/Developer/MANTRA_VOICE_TO_TEXT/tests/quiet.sh" OWNER/REPO "Vox to Txt (Mantra).app"
D=$(dirname "$0"); L=~/Library/Logs/voice-to-text-mantra.log
i=$(ioreg -c IOHIDSystem | awk -F'= ' '/HIDIdleTime/{print int($2/1e9); exit}')
q=$(( $(date +%s) - $(stat -f %m "$L") ))
st=$(curl -s -m 3 127.0.0.1:8865/debug/state | python3 -c 'import json,sys;print(json.load(sys.stdin).get("state"))' 2>/dev/null)
[ "${i:-0}" -ge 60 ] && [ "$q" -ge 12 ] && [ "$st" = idle ] && [ "$(python3 "$D/wispr_mic.py")" = 0 ]
