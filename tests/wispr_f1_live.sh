#!/bin/zsh
# v106 live: F1, a fixed sentence, F1, three times: Wispr's microphone off within 2 s and the words in TextEdit.
#   wispr_f1_live.sh <scratch folder> [takes]        needs v106+, Wispr Flow running, a Mac nobody touches (IDLE=60)
# - No key unless TextEdit is the front app, checked by this script and again by the macro itself.
# - ONE Macro Recorder lock over the whole test with keys "pass": its guard otherwise swallows the keys of every other
#   program while it stands, Vox's Control+Command and Wispr's paste too (23.12.2026: Vox then recorded by itself and its
#   words landed in Marko's Claude box). The lock also keeps TextEdit in front.
# - The first failure ends the test, and a take Vox started itself is thrown away with Escape, never typed.
D=${0:A:h}; S=$1; T=${2:-3}; F=$S/vf1.txt; W=$D/../windows/test/en-test.wav; bad=0; O=vf1-live-$$; M=127.0.0.1:8829
post() { curl -s -m 5 -X POST -H 'Content-Type: application/json' -d "$2" $M/$1 }
idle() { ioreg -c IOHIDSystem | awk -F'= ' '/HIDIdleTime/{print int($2/1e9); exit}' }
front() { osascript -e 'tell application "System Events" to get name of first process whose frontmost is true' }
now() { python3 -c 'import time;print(time.time())' }
mic() { python3 $D/wispr_mic.py }
key() { [ "$(front)" = TextEdit ] || { echo "STOP: $(front) is in front, no $1 sent"; return 1 }
        post ping "{\"owner\":\"$O\"}" >/dev/null
        post run "{\"name\":\"VF1 test\",\"script\":\"if WinActive(\\\"TextEdit\\\")\\n    Send \\\"{$1}\\\"\"}" | grep -q '"ok" *: *true' || { echo "STOP: the macro did not run"; return 1 } }
vox() { curl -s -m 2 127.0.0.1:8865/api/listening | grep -q '"on" *: *true' }
clean() { if vox; then echo "Vox records by itself: thrown away"; post run '{"name":"VF1 cancel","script":"Send \"{Esc}\""}' >/dev/null; sleep 1; vox && echo "WARNING: Vox STILL RECORDS"; fi
          [ "$(mic)" = 1 ] && open -g "wispr-flow://stop-hands-free"
          post unlock "{\"owner\":\"$O\"}" >/dev/null
          osascript -e 'tell application "TextEdit" to if exists document "vf1.txt" then close document "vf1.txt" saving no' >/dev/null 2>&1 }
[ "$(idle)" -ge ${IDLE:-60} ] || { echo "STOP: Marko is at the Mac ($(idle) s)"; exit 4 }
[ "$(mic)" = 0 ] && ! vox || { echo "STOP: a dictation is open"; exit 4 }
trap clean EXIT
post lock "{\"owner\":\"$O\",\"pid\":$$,\"text\":\"Vox F1 test\",\"seconds\":70,\"keys\":\"pass\",\"idle\":40,\"max_hold\":150,\"dim\":false}" | cut -c1-160; echo
: > $F; open -a TextEdit $F; sleep 1.5
for i in $(seq $T); do
  osascript -e 'tell application "TextEdit" to set text of document "vf1.txt" to ""'
  key F1 || exit 3
  on=0; for k in {1..15}; do [ "$(mic)" = 1 ] && { on=1; break }; sleep .1; done
  [ $on = 1 ] || { echo "take $i: Wispr's microphone did not go on"; exit 1 }
  sleep .4; ffmpeg -v error -i $W -f audiotoolbox -audio_device_index ${DEV:-8} - ; sleep .4
  key F1 || exit 3
  t0=$(now); off=no
  for k in {1..25}; do [ "$(mic)" = 0 ] && { off=$(python3 -c "print(round($(now)-$t0,2))"); break }; sleep .05; done
  X=""; for k in {1..16}; do sleep .5; X=$(osascript -e 'tell application "TextEdit" to get text of document "vf1.txt"'); [ -n "$X" ] && break; done
  echo "take $i: microphone off after $off s; typed: $X"
  [ "$off" != no ] && [ "${off%.*}" -lt 2 ] && [ -n "$X" ] || { bad=1; break }
done
[ $bad = 0 ] && echo "PASS: $T of $T"
exit $bad
