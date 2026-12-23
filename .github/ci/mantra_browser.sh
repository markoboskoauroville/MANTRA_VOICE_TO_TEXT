#!/bin/bash
# v103 (Marko, 23.12.2026: "create our mantra browser ... to be used for opening setting from all ouir apps"):
# the settings page opens through Mantra Browser's one contract call; the app's own window is only the fallback.
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 2
bad=0
grep -q 'mantrabrowser' SettingsPage.swift || { echo "FAIL: the settings page does not call Mantra Browser"; bad=1; }
grep -q 'urlForApplication(toOpen:' SettingsPage.swift || { echo "FAIL: no check that Mantra Browser is installed"; bad=1; }
grep -q 'makeKeyAndOrderFront' SettingsPage.swift || { echo "FAIL: the fallback window is gone"; bad=1; }
[ $bad = 0 ] && echo "ok: settings open in Mantra Browser, own window as fallback"
exit $bad
