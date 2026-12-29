#!/bin/bash
# v100 (Marko, 22.12.2026: "I don't need this part anymore, this floating thing from Vox. Just remove this code and this thing." and
# "When I hover over the menu item of Vox ... Don't give me anything. When I click, I open my web page with settings and that's it").
# Fails the build if the floating bar, its switches, the hover card, a tooltip or a menu on the menu-bar item comes back
# (but for the right click menu of v130).
# Optional argument: the mac folder to check (default: this repo's).
M="${1:-$(cd "$(dirname "$0")/../.." && pwd)/mac}"
cd "$M/Sources" || exit 2
bad=0
no() { if grep -nE "$1" $2; then echo "FAIL: $3"; bad=1; fi; }
for f in Pill Magnet BlobHome HoverCard RecordBar; do [ -e "$f.swift" ] && { echo "FAIL: $f.swift is back"; bad=1; }; done
no '\b(PillFace|PillView|BlobPanel|BlobButton|GripView|WaveView|DisplayPanel|GhostView|Magnet|SuggestStrip|HoverCard|LongPress|PILL_W|PILL_H|PANEL_W|LINE_H)\b' '*.swift' 'the floating bar or the hover card is referenced'
no '\b(blobOpen|blobShown|bringBlob|showBlob|autoHide|lineBelow|minimizedFrame|hideSoon|followTyping|stripePlace)\b' '*.swift' 'a switch or a place of the floating bar is back'
no 'pill-shot|hovercard-shot|"blob"|"autohide"' 'main.swift QuickPanel.swift SettingsPage.swift MenuBar.swift MenuDisplay.swift Settings.swift' 'an option or an action of the floating bar is back'
no 'toolTip' 'MenuBar.swift MenuDisplay.swift StatusLine.swift' 'a tooltip on the menu-bar item'
# v130 (Marko, 26.12.2026: "Right mouse button in the menu bar has some options"): ONE menu is wanted, the right click menu
# Settings | Quit app, set for the one press and taken off again. Its exact pieces are cut out, each may stand once; any other menu fails.
MAKE='let m = NSMenu(); m.autoenablesItems = false'
PRESS='it.menu = rightMenu(); it.button?.performClick(nil); it.menu = nil'
RIGHT='if NSApp.currentEvent?.type == .rightMouseUp { showRightMenu(); return }'
TITLES='static let rightMenuTitles = ["Settings", "Quit app"]'
for piece in "$MAKE" "$PRESS" "$RIGHT" "$TITLES"; do
  [ "$(cat MenuBar.swift MenuDisplay.swift | grep -cF "$piece")" = 1 ] || { echo "FAIL: the right click menu is not as agreed, expected once: $piece"; bad=1; }
done
others=$(MAKE="$MAKE" PRESS="$PRESS" perl -ne 's/\Q$ENV{MAKE}\E//; s/\Q$ENV{PRESS}\E//; s/\.menu\s*=\s*nil\b//g; print "$ARGV: $_" if /NSMenu\(|\.menu\s*=(?!=)/' MenuBar.swift MenuDisplay.swift)
[ -z "$others" ] || { echo "$others"; echo "FAIL: a menu on the menu-bar item other than the right click menu"; bad=1; }
[ "$(cat *.swift | grep -c 'showRightMenu()')" = 2 ] || { echo "FAIL: the right click menu is opened from somewhere else than the right button"; bad=1; }
[ "$(cat MenuBar.swift MenuDisplay.swift | grep -oE '(addItem|insertItem)\(' | wc -l | tr -d ' ')" = 3 ] || { echo "FAIL: the right click menu has other entries than Settings and Quit app"; bad=1; }
no 'statusLine\.toolTip' '*.swift' 'a tooltip on the status line in the menu bar'
grep -q 'SettingsWeb.openInBrowser(SettingsPage.settingsURL)' MenuDisplay.swift || { echo "FAIL: a click on the item does not open the settings page in the browser"; bad=1; }
grep -q '/settings"' SettingsPage.swift || { echo "FAIL: the settings address is gone"; bad=1; }
cd "$M/Resources" || exit 2
no 'the blob|"blob"|autohide' 'settings/index.html settings/search.js panel/panel.html' 'the pages still name the floating bar'
grep -q 'Panels.quitApp(.*act("quit")' settings/index.html && grep -q 'data-open="update"' settings/index.html || { echo "FAIL: Quit or Check for update is not on the settings page"; bad=1; }
[ $bad = 0 ] && echo "ok: no floating bar, nothing on hover, a click opens the settings page, the right click menu is Settings | Quit app"
exit $bad
