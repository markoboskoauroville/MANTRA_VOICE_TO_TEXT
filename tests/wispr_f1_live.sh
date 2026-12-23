#!/bin/zsh
# v106 live: F1, a fixed sentence, F1, three times: Wispr's microphone off within 2 s and the words in TextEdit.
# Never types unless TextEdit is the front app (checked before every key); refuses while Marko is at the Mac.
# wispr_f1_live.sh <scratch folder> [takes] ; needs v106+ running, `dispatch` keyboard lease held by the caller.
S=$1; T=${2:-3}; L=~/Library/Logs/voice-to-text-mantra.log; F=$S/vf1.txt; W=${0:A:h}/../windows/test/en-test.wav; bad=0
idle() { ioreg -c IOHIDSystem | awk -F'= ' '/HIDIdleTime/{print int($2/1e9); exit}' }
front() { osascript -e 'tell application "System Events" to get name of first process whose frontmost is true' }
f1() { [ "$(front)" = TextEdit ] || { echo "STOP: $(front) is in front, no key sent"; exit 3 }
       macro do 'if WinActive("TextEdit")
    Send "{F1}"' >/dev/null || { echo "STOP: Macro Recorder refused"; exit 3 } }
mic() { python3 ${0:A:h}/wispr_mic.py }        # 1 while Wispr Flow has a microphone
[ "$(idle)" -ge ${IDLE:-60} ] || { echo "STOP: Marko is at the Mac ($(idle) s)"; exit 4 }
for i in $(seq $T); do
  : > $F; open -a TextEdit $F; sleep 1.5
  f1; for k in {1..20}; do [ "$(mic)" = 1 ] && break; sleep .1; done; echo "take $i: microphone $(mic)"
  sleep .5; ffmpeg -v error -i $W -f audiotoolbox -audio_device_index ${DEV:-8} - ; sleep .4
  f1; t0=$(python3 -c 'import time;print(time.time())'); off=no
  for k in {1..30}; do [ "$(mic)" = 0 ] && { off=$(python3 -c "import time;print(round(time.time()-$t0,2))"); break }; sleep .05; done
  for k in {1..16}; do sleep .5; X=$(osascript -e 'tell application "TextEdit" to get text of document "vf1.txt"'); [ -n "$X" ] && break; done
  echo "take $i: off after $off s; typed: $X"
  [ "$off" != no ] && [ "${off%.*}" -lt 2 ] && [ -n "$X" ] || bad=1
  osascript -e 'tell application "TextEdit" to close document "vf1.txt" saving yes'; sleep .5
done
tail -60 $L | grep -aE "wispr:|talk key" ; exit $bad
