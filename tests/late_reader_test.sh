#!/bin/bash
# The box's app reads the clipboard late (a loaded Mac): it must still get the take. Private pasteboards, no window, no key.
set -euo pipefail
cd "$(dirname "$0")/.."
grep -q 'Lent.lend(' mac/Sources/Target.swift || { echo "FAIL: Writer.paste does not lend the clipboard through Lent"; exit 1; }
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
swiftc -swift-version 5 mac/Sources/Lent.swift tests/clip/main.swift -o "$D/clip"
"$D/clip"
