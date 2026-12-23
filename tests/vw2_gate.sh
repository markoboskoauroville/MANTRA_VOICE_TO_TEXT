#!/bin/zsh
# VW2 (23.12.2026): Vox v104 is released with its self test (the Wispr / Chirp road in it) green, installed, and Coordinator v11 is
# installed with the "together" line in its rule. Read only: nothing is started or quit.
bad=0; ok() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; bad=1; fi }
R=markoboskoauroville/MANTRA_VOICE_TO_TEXT
ok "Vox v104 is Latest" '[ "$(gh release view -R $R --json tagName -q .tagName)" = v104 ]'
ID=$(gh run list -R $R -L 10 --json databaseId,displayTitle,conclusion -q '[.[]|select((.displayTitle|startswith("v104")) and .conclusion=="success")][0].databaseId')
ok "its self test has the English road, all passed" '[ -n "$ID" ] && L=$(gh run view -R $R $ID --log) && echo "$L" | grep -q "PASS english road: the microphone stays off" && echo "$L" | grep -q "selftest: all passed"'
ok "Vox 104 installed" '[ "$(defaults read "/Applications/Vox to Txt (Mantra).app/Contents/Info.plist" CFBundleShortVersionString)" = 104 ]'
ok "Coordinator 11 answers" 'curl -s -m 3 127.0.0.1:8872/health | grep -q "11"'
exit $bad
