#!/bin/bash
# VG2a (review of VG1, finding S1): the language was set in seven places and only the key cut the running take again, so after a
# change on the settings page the ellipse said HR while the take was still heard as English. One road: HearEngine.setLang.
# Fails the build if the language is written anywhere else, if setLang does not pass it on to the running take, or if a piece
# of the old language is still sent after the change (S2).  Usage: one_language_road.sh [Sources folder]
cd "${1:-$(dirname "$0")/../../mac/Sources}" || exit 1
bad=0
fail() { echo "FAIL: $1"; bad=1; }
code() { sed 's,^[[:space:]]*//.*,,' "$@"; }
SET=$(code Catalog.swift | sed -n '/static func setLang(/,/^    }/p')
echo "$SET" | grep -q 'set(lang, forKey: "hearLang")' || fail "setLang does not store the language"
echo "$SET" | grep -q 'if current.lang != was { Chunker.shared.change(current) }' || fail "setLang does not change the running take"
# every other write: only the one-time move from v12 (v13engines) may stand beside setLang
n=$(for f in *.swift; do code "$f"; done | grep -cE '(set|setValue)\(.*forKey: "hearLang"')
[ "$n" = 2 ] || fail "the language is written in $n places, not 2 (setLang and the v13 move)"
o=$(for f in *.swift; do [ "$f" = Catalog.swift ] || code "$f" | grep -E '(set|setValue)\(.*"hearLang"|Chunker\.shared\.change\(|HearEngine\.current = ' | sed "s/^ */$f: /"; done)
[ -z "$o" ] || fail "a second road for the language: $o"
SEND=$(code Chunker.swift | sed -n '/private func send(/,/^    }/p')
mine=$(echo "$SEND" | grep -n '^        guard mine else { return }' | head -1 | cut -d: -f1)
wrote=$(echo "$SEND" | grep -n 'Chunker.write(' | head -1 | cut -d: -f1)
[ -n "$mine" ] && [ -n "$wrote" ] && [ "$mine" -lt "$wrote" ] || fail "a piece the take no longer has is still written and sent"
grep -q 'a piece of the old language is not sent any more' Chunker.swift || fail "the self test of the old pieces is gone"
[ $bad = 0 ] && echo "ok: one road for the language, it reaches the running take, old pieces are not sent"
exit $bad
