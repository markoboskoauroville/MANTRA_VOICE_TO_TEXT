#!/bin/bash
# The text check, then the self test of the RELEASED build (Latest on GitHub) from a temporary folder: nothing is installed, no window.
cd "$(dirname "$0")/.." || exit 2
bash .github/ci/wait_alarm.sh || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
gh release download -R markoboskoauroville/MANTRA_VOICE_TO_TEXT -p app.zip -D "$T" && ditto -x -k "$T/app.zip" "$T" || { echo "FAIL: no release"; exit 1; }
"$T/Vox to Txt (Mantra).app/Contents/MacOS/Vox to Txt (Mantra)" --selftest > "$T/self.txt" 2>&1
grep -E "alarm:|around the wave:|^FAIL|^selftest:" "$T/self.txt"
grep -q "^PASS alarm: a model that answers late" "$T/self.txt" && grep -q "^PASS alarm: a model that fails" "$T/self.txt" \
  && grep -q "^PASS around the wave: the menu bar" "$T/self.txt" && grep -q "^selftest: all passed" "$T/self.txt"
