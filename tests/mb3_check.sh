#!/bin/zsh
# MB3 (23.12.2026): on the INSTALLED app, the gear's action opens the settings page in Mantra Browser; without the browser,
# in Vox's own window. It starts Vox (Coordinator then quits Wispr Flow) and puts back: Vox quit, Wispr Flow running.
#   zsh tests/mb3_check.sh <shot folder>
OUT=${1:?shot folder}; mkdir -p $OUT
VOX="/Applications/Vox to Txt (Mantra).app"; MB="/Applications/Mantra Browser (Mantra).app"; AWAY=$(mktemp -d)/mb.app
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
API=http://127.0.0.1:8865
bad=0
ok() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; bad=1; fi }
pids() { ps -axww -o pid=,command= | grep -F "$1/Contents/MacOS/" | grep -v grep | awk '{print $1}' }
quit() { osascript -e "quit app \"$1\"" >/dev/null 2>&1; for i in {1..40}; do [ -z "$(pids $1)" ] && return; sleep 0.25; done }
gear() { curl -s -m 5 -X POST $API/api/do -d '{"action":"settings"}' >/dev/null; sleep 6 }
own() { curl -s -m 5 $API/api/state | python3 -c 'import json,sys
def f(o):
    if isinstance(o,dict):
        if "dashboard" in o: return o["dashboard"]
        for v in o.values():
            r=f(v)
            if r is not None: return r
print(f(json.load(sys.stdin)))' }
# 23.12.2026, his windows are never moved: a browser or Vox that is already open is his, this test would quit it.
for a in "$MB" "$VOX"; do [ -z "$(pids "$a")" ] || { echo "STOP: ${a:t} is open and it is his; nothing done"; exit 2; }; done
restore() {
  [ -d $AWAY ] && mv $AWAY "$MB" && $LSR -f "$MB"
  quit "$MB"; quit "$VOX"; open -g -a "Wispr Flow"
}
trap restore EXIT

ok "installed Vox is v103" '[ "$(defaults read "$VOX/Contents/Info.plist" CFBundleShortVersionString)" = 103 ]'
open -g "$VOX"; for i in {1..40}; do curl -s -m 1 $API/api >/dev/null && break; sleep 0.5; done; sleep 4
ok "Mantra Browser not running before" '[ -z "$(pids "$MB")" ]'
gear
ok "gear: Mantra Browser runs" '[ -n "$(pids "$MB")" ]'
ok "gear: Vox opened no window of its own" '[ "$(own)" = False ]'
wincap "Mantra Browser" $OUT/mb3_browser.png
quit "$MB"
mv "$MB" $AWAY; $LSR -u "$MB" 2>/dev/null
gear
ok "without the browser: Vox's own window" '[ "$(own)" = True ]'
ok "without the browser: no Mantra Browser process" '[ -z "$(pids "$MB")" ]'
wincap "Vox to Txt" $OUT/mb3_fallback.png
exit $bad
