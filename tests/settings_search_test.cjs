// The search over the settings (Resources/settings/search.js), over the REAL list, page and window sources; no browser, no app.
//   node tests/settings_search_test.cjs
const fs = require('fs'), path = require('path'), R = path.join(__dirname, '../mac');
let fails = 0; const t = (n, ok, x) => { console.log(ok ? 'PASS' : 'FAIL', n, ok ? '' : JSON.stringify(x)); if (!ok) fails++; };
const S = require(path.join(R, 'Resources/settings/search.js')), html = fs.readFileSync(path.join(R, 'Resources/settings/index.html'), 'utf8');
const swift = ['Settings', 'SystemAudio', 'EngineCards'].map(f => fs.readFileSync(path.join(R, `Sources/${f}.swift`), 'utf8')).join('\n');
const ids = q => S.find(q).map(e => e.id), has = (q, id) => t(`"${q}" finds ${id}`, ids(q).includes(id), ids(q));
t('ids are unique', new Set(S.list.map(e => e.id)).size === S.list.length, 0);
const lost = S.list.filter(e => !ids(e.label).includes(e.id)); t(`every one of the ${S.list.length} settings is found by its own label`, S.list.length > 30 && !lost.length, lost.map(e => e.id));
t('the best hit is the label itself', S.list.every(e => S.norm(S.find(e.label)[0].label) === S.norm(e.label)), S.list.filter(e => S.norm(S.find(e.label)[0].label) !== S.norm(e.label)).map(e => e.id));
has('assembly', 'keys'); has('engine', 'engine_en'); has('ključ', 'keys'); has('kljuc', 'keys'); has('KLJUČ', 'keys'); has('hotkey', 'key_en'); has('mikrofon', 'mic'); has('english engine', 'engine_en'); has('dodatci', 'additions');
t('nonsense finds none', ids('qqzzx').length === 0 && ids('engine qqzzx').length === 0, 0);
t('an empty field is no search', S.find('').length === 0 && S.find('  ').length === 0 && !S.words(' ').length, 0);
const m = (s, q) => S.marks(s, q).map(([a, b]) => s.slice(a, b)).join('|');
t('the matching letters are marked, accents and case ignored', m('Tipka i Ključ', 'KLJUC') === 'Ključ' && m('Start and stop', 'st') === 'St|st' && m('Đuro', 'duro') === 'Đuro' && m('abab', 'aba bab') === 'abab', [m('Tipka i Ključ', 'KLJUC'), m('Start and stop', 'st'), m('abab', 'aba bab')]);
// nothing forgotten: every setting of the page is in the list, and every place the list names is there
const keys = [...new Set([...html.matchAll(/<[^>]* data-k="([a-z_]+)"/g)].map(x => x[1]))], at = S.list.map(e => e.at || '').join(' ');
t(`all ${keys.length} settings of the page are in the list`, keys.length > 25 && keys.every(k => at.includes(`[data-k=${k}]`)), keys.filter(k => !at.includes(`[data-k=${k}]`)));
const tabs = [...html.matchAll(/<main data-tab="([a-z]+)"/g)].map(x => x[1]);
t('a setting of the page names its tab', S.list.every(e => !e.at || tabs.includes(e.tab)), S.list.filter(e => e.at && !tabs.includes(e.tab)).map(e => e.id));
const names = [...swift.matchAll(/setAccessibilityIdentifier\("([^"]+)"( \+)?/g)].map(x => [x[1], !!x[2]]);
const real = id => swift.includes(`"${id}", "`) || names.some(([n, more]) => more ? id.startsWith(n) : id === n), wtabs = ['', 'Engines', 'Text', 'Typing', 'Keys', 'Sound', 'Test'];
t('every place in the window is there', S.list.every(e => !e.win || (wtabs.includes(e.win[0]) && real(e.win[1]))), S.list.filter(e => e.win && !(wtabs.includes(e.win[0]) && real(e.win[1]))).map(e => e.win));
t('every setting is somewhere', S.list.every(e => e.at || e.win), 0);
console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
