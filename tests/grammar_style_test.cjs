// VG1a (Marko, 23.12.2026: "a separate tab for grammar and style correction ... for Croatian or English ... stop linking style with
// grammar correction. I want independent control."): the tab Grammar and Style in Chrome off-screen, against a stand-in door that
// keeps one text mode per language, as the app does. Nothing of the app is touched.
//   node tests/grammar_style_test.cjs [folder for a picture]
const { chromium } = require('/Users/markobosko/Developer/arkod_web/node_modules/playwright');
const http = require('http'), fs = require('fs'), path = require('path'), R = path.join(__dirname, '../mac/Resources'), out = process.argv[2];
let fails = 0; const t = (n, ok, x) => { console.log(ok ? 'PASS' : 'FAIL', n, ok ? '' : JSON.stringify(x)); if (!ok) fails++; };
const KEYS = ['grammar_en', 'style_en', 'grammar_hr', 'style_hr'], MODES = ['none', 'correct', 'style', 'style_correct'];   // bit 1 grammar, bit 2 style
const mode = { en: 0, hr: 0 }, live = { state: 'idle', lang: 'en', grammar: false, style: false, limit: 6000 }; let sent = [];
const bits = () => KEYS.map(k => { const [w, l] = k.split('_'); return !!(mode[l] & (w === 'grammar' ? 1 : 2)); });
const state = () => ({ stamp: 'a', version: 1, route: 'direct', voice_label: '', stats: {}, providers: [], options: {}, live,
  settings: { ...Object.fromEntries(KEYS.map((k, i) => [k, bits()[i]])), text_en: MODES[mode.en], text_hr: MODES[mode.hr] } });
const srv = http.createServer((q, r) => {
  const u = q.url.split('?')[0], F = { '/dashboard': 'settings/index.html', '/settings/panels.js': 'settings/panels.js', '/settings/panels.css': 'settings/panels.css', '/settings/search.js': 'settings/search.js', '/settings/mantra.css': 'panel/mantra.css' }[u];
  if (F) { r.setHeader('Content-Type', F.endsWith('js') ? 'text/javascript' : F.endsWith('css') ? 'text/css' : 'text/html; charset=utf-8'); return r.end(fs.readFileSync(path.join(R, F))); }
  let b = ''; q.on('data', d => b += d).on('end', () => {
    r.setHeader('Content-Type', 'application/json');
    if (u === '/api/state') return r.end(JSON.stringify(state()));
    if (u === '/api/takes') return r.end('{"takes":[]}');
    if (u === '/api/set' || u === '/api/do') {
      const j = JSON.parse(b); sent.push([u.slice(5), j]);
      if (u === '/api/set' && KEYS.includes(j.key)) { const [w, l] = j.key.split('_'), bit = w === 'grammar' ? 1 : 2; mode[l] = j.value ? mode[l] | bit : mode[l] & ~bit; }
      return r.end('{"ok":true}');
    }
    r.end('{}');
  });
});
(async () => {
  await new Promise(k => srv.listen(0, '127.0.0.1', k));
  const b = await chromium.launch({ channel: 'chrome' }), p = await b.newPage({ viewport: { width: 1280, height: 700 } }), errs = []; p.setDefaultTimeout(3000);
  p.on('pageerror', e => errs.push(e.message));
  await p.goto(`http://127.0.0.1:${srv.address().port}/dashboard#grammar`); await p.waitForFunction(() => document.getElementById('ver').textContent);
  t('the tab is there, named Grammar and Style', (await p.locator('#tabs a[href="#grammar"]').allTextContents()).join() === 'Grammar and Style', await p.locator('#tabs a').allTextContents());
  const shown = () => p.evaluate(K => K.map(k => { const e = document.querySelector(`[data-tab=grammar] [data-k=${k}]`); return e ? e.getAttribute('aria-checked') === 'true' : null; }), KEYS);
  t('it holds these four switches', JSON.stringify(await p.evaluate(() => [...document.querySelectorAll('[data-tab=grammar] .mp-switch')].map(e => e.dataset.k))) === JSON.stringify(KEYS), 0);
  // each switch from every one of the 16 states: only its own bit changes, in the app and on the page
  for (const [i, k] of KEYS.entries()) {
    const bad = [];
    for (let s = 0; s < 16; s++) {
      mode.en = s & 3; mode.hr = s >> 2; sent = [];
      try {
        await p.evaluate(() => load(true)); const was = await shown(), want = was.map((v, n) => n === i ? !v : v);
        await p.click(`[data-tab=grammar] [data-k=${k}]`); await p.waitForFunction(() => !pending);
        await p.waitForFunction(([k, v]) => document.querySelector(`[data-tab=grammar] [data-k=${k}]`).getAttribute('aria-checked') === v, [k, String(want[i])]);
        const now = await shown();
        if (JSON.stringify(now) !== JSON.stringify(want) || JSON.stringify(bits()) !== JSON.stringify(want) || JSON.stringify(sent) !== JSON.stringify([['set', { key: k, value: want[i] }]])) bad.push([s, now, sent]);
      } catch (e) { bad.push([s, String(e).slice(0, 80)]); break; }
    }
    t(`${k}: only its own bit changes, from all 16 states`, !bad.length, bad[0]);
  }
  mode.en = 2; mode.hr = 1; await p.evaluate(() => load(true));
  await p.waitForTimeout(300);                    // the knob's colour fades in 0.2 s
  const on = await p.evaluate(() => { const c = k => { const e = document.querySelector(`[data-tab=grammar] [data-k=${k}]`); return e && getComputedStyle(e, ':after').backgroundColor; }; return [c('style_en'), c('grammar_en')]; });
  t('on is green #33D17A, off is white', on[0] === 'rgb(51, 209, 122)' && on[1] === 'rgb(255, 255, 255)', on);
  if (out) await p.screenshot({ path: out + '/tab_grammar.png' });
  // While dictating: style alone leaves grammar off and free
  Object.assign(live, { style: true, grammar: false }); await p.evaluate(() => { location.hash = '#dictate'; return load(true); });
  t('While dictating: style on, grammar off, not locked', await p.evaluate(() => { const g = document.getElementById('swG'), s = document.getElementById('swS'); return !g.disabled && g.getAttribute('aria-checked') === 'false' && s.getAttribute('aria-checked') === 'true'; }), 0);
  live.lang = 'hr'; await p.evaluate(() => load(true)); t('  and they name the language they act on', (await p.locator('[data-tab=dictate] .now').allTextContents()).join() === 'Croatian,Croatian', 0);
  const old = ['settings/index.html', 'settings/search.js', 'panel/panel.html', '../Sources/QuickPanel.swift'].filter(f => /includes grammar|included in style/i.test(fs.readFileSync(path.join(R, f), 'utf8')));
  t('nothing says grammar is included in style', !old.length, old);
  t('no page errors', !errs.length, errs);
  await b.close(); srv.close(); console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
})();
