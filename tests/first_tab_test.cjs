// v108 (Marko, 23.12.2026: "unite retranscribe and history under one tab, which is history ... by default, when I open for the first
// time, it should be in history. History is first on the left"): which tab the settings page opens on. No browser, no app.
//   node tests/first_tab_test.cjs
const fs = require('fs'), path = require('path'), R = path.join(__dirname, '../mac');
let fails = 0; const t = (n, ok, x) => { console.log(ok ? 'PASS' : 'FAIL', n, ok ? '' : JSON.stringify(x)); if (!ok) fails++; };
const html = fs.readFileSync(path.join(R, 'Resources/settings/index.html'), 'utf8'), swift = fs.readFileSync(path.join(R, 'Sources/SettingsPage.swift'), 'utf8');
const names = [...html.matchAll(/<main data-tab="([a-z]+)"/g)].map(x => x[1]);
t('History is the first tab', names[0] === 'history', names);
t('no Retranscribe tab', !names.includes('retranscribe'), names);
const app = ((swift.match(/static let tabs = \[([^\]]*)\]/) || [])[1] || '').replace(/[" ]/g, '');
t('the app names the same tabs in the same order', app === names.join(), app);
const src = (html.match(/^const firstTab = .*;$/m) || [])[0];
t('the page has its one rule, firstTab', !!src, 0);
if (src) {
  const f = new Function(src + 'return firstTab;')(), is = (n, hash, saved, want) => t(n, f(hash, saved, names) === want, f(hash, saved, names));
  is('nothing remembered: History', '', null, 'history');
  is('the last tab is remembered', '', 'engines', 'engines');
  is('a remembered Retranscribe is History', '', 'retranscribe', 'history');
  is('an old #retranscribe address is History, whatever is remembered', 'retranscribe', 'engines', 'history');
  is('the address wins over the remembered tab', 'text', 'engines', 'text');
  is('an unknown address: the remembered tab', 'nonsense', 'engines', 'engines');
  is('an unknown remembered tab: History', '', 'nonsense', 'history');
}
console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
