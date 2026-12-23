#!/bin/bash
# VG1 review (Marko, 23.12.2026: "stop linking style with grammar correction. I want independent control.").
# Fails the build if a page or the panel ties grammar to style again. The switches' own rule (TextSwitch): --selftest. The page
# clicked through all 16 states: tests/grammar_style_test.cjs, on the Mac only (it needs a browser), so CI needs this one.
cd "$(dirname "$0")/../../mac" || exit 1
bad=0
fail() { echo "FAIL: $1"; bad=1; }
PAGE=Resources/settings/index.html; PANEL=Resources/panel/panel.html; Q=Sources/QuickPanel.swift
for f in $PAGE $PANEL Resources/settings/search.js $Q; do
  [ -s "$f" ] || fail "$f is missing"
  grep -qiE 'includes grammar|included in style' "$f" && fail "$f says that style includes grammar"
done
grep -qF 'flip("swG", l.grammar);' $PAGE || fail "the settings page: the grammar switch shows more than grammar"
grep -qF 'sw("swG", s.grammar);' $PANEL || fail "the panel: the grammar switch shows more than grammar"
for s in grammar style; do
  grep -A1 "case \"$s\":" $Q | grep -qF "flip(.$s); changed()" || fail "QuickPanel: the switch $s does not go through TextSwitch alone"
  for l in en hr; do
    grep -qF "data-k=\"${s}_$l\"" $PAGE || fail "the tab has no switch ${s}_$l"
    grep -qF "\"${s}_$l\": ({ TextSwitch.$s.isOn(\"$l\") }, { TextSwitch.$s.set(\$0, \"$l\") })" Sources/SettingsPage.swift || fail "${s}_$l does not act on its own half of its own language"
  done
done
[ $bad = 0 ] && echo "ok: grammar and style are separate switches, for English and Croatian"
exit $bad
