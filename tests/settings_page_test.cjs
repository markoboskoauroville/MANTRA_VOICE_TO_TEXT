// The settings page (v87) in Chrome off-screen, against a stand-in for the app's door.
//   node tests/settings_page_test.cjs [folder for pictures]          the page alone (nothing of the app is touched)
//   node tests/settings_page_test.cjs <folder> live                  the running app: reads and lays out only, changes no setting
const { chromium } = require('/Users/markobosko/Developer/arkod_web/node_modules/playwright');
const http = require('http'), fs = require('fs'), path = require('path');
const R = path.join(__dirname, '../mac/Resources'), out = process.argv[2] || '/tmp', live = process.argv[3] === 'live';
let fails = 0; const t = (n, ok, x) => { console.log(ok ? 'PASS' : 'FAIL', n, ok ? '' : JSON.stringify(x)); if (!ok) fails++; };
const opt = (...a) => a.map(([v, t, ok = true]) => ({ v, t, ok }));
const eng = opt(['groq_v3', 'Groq large-v3 · 0.6 s · ★★★★★'], ['deepgram', 'Deepgram · 1.0 s · ★★★★☆'], ['whisper', 'Whisper · no data yet', false]);
const modes = opt(['none', 'As spoken'], ['correct', 'Correct'], ['style', 'Style'], ['style_correct', 'Style + Correct']), models = opt(['off', 'None'], ['haiku', 'Claude Haiku (fastest)'], ['sonnet', 'Claude Sonnet'], ['opus', 'Claude Opus (best)']);
const S = { app: 'x', version: 87, stamp: 'a', state: 'ready', route: 'direct', voice_label: 'Voice activation (start: "Listen", end: "Send")', voice_blocked: false, stats: { today: 12, words: 640, week: 71 },
  providers: [{ name: 'Groq', keys: 3, resting: 1 }, { name: 'Soniox', keys: 0, resting: 0 }],
  settings: { cut: true, corrections: true, suggestions: false, paste: true, click: true, autohide: true, duck: true, sounds: true, frankfurt: false, voice: false, language: 'en', engine_en: 'groq_v3', engine_hr: 'groq_v3', engine_auto: 'deepgram',
    text_en: 'style_correct', text_hr: 'correct', text_auto: 'none', model_en: 'sonnet', model_hr: 'haiku', model_auto: 'off', style_button: 'opus', cut_seconds: 2, names: 'Example Name', additions: '', key_en: 'F1', key_hr: 'F2', suggest_model: '', mic: 'm1', speaker: 's1', start_volume: 100, stop_volume: 40 },
  options: { engine_en: eng, engine_hr: eng, engine_auto: eng, text_en: modes, text_hr: modes, text_auto: modes, model_en: models, model_hr: models, model_auto: models, style_button: models.slice(1), key_en: opt(['F1', 'F1'], ['F2', 'F2', false], ['F3', 'F3']), key_hr: opt(['F1', 'F1', false], ['F2', 'F2'], ['F3', 'F3']),
    suggest_model: opt(['', 'None (dictionaries only)'], ['g', 'gemma-3-1b']), mic: opt(['m1', 'Example microphone with a long name 5th Gen'], ['m2', 'Second <b>mic</b>']), speaker: opt(['s1', 'Example speakers'], ['s2', 'Other']) } };
let layout = {}, sent = [], refuse = false;
const srv = http.createServer((q, r) => {
  const u = q.url.split('?')[0], F = { '/settings': 'settings/index.html', '/settings/panels.js': 'settings/panels.js', '/settings/panels.css': 'settings/panels.css', '/settings/mantra.css': 'panel/mantra.css' };
  if (F[u]) { r.setHeader('Content-Type', u.endsWith('js') ? 'text/javascript' : u.endsWith('css') ? 'text/css' : 'text/html; charset=utf-8'); return r.end(fs.readFileSync(path.join(R, F[u]))); }
  let b = ''; q.on('data', d => b += d).on('end', () => {
    r.setHeader('Content-Type', 'application/json'); const j = b ? JSON.parse(b) : null;
    if (u === '/api/state') return r.end(JSON.stringify(S));
    if (u === '/api/layout') { if (j) layout = j; return r.end(JSON.stringify(layout)); }
    sent.push([u.slice(5), j]);
    if (refuse) { r.statusCode = 400; return r.end('{"ok":false,"error":"F2 is already the other language\'s key"}'); }
    if (u === '/api/set') S.settings[j.key] = j.value;
    r.end('{"ok":true}');
  });
});
(async () => {
  let url = 'http://127.0.0.1:8865/settings';
  if (!live) { await new Promise(k => srv.listen(0, '127.0.0.1', k)); url = `http://127.0.0.1:${srv.address().port}/settings`; }
  const b = await chromium.launch({ channel: 'chrome' }), c = await b.newContext({ viewport: { width: 760, height: 1080 } }), p = await c.newPage(), errs = [];
  p.on('pageerror', e => errs.push(e.message)); p.on('console', m => m.type() === 'error' && !refuse && errs.push(m.text()));
  await p.goto(url); await p.waitForFunction(() => document.getElementById('ver').textContent);
  const order = () => p.evaluate(() => [...document.querySelectorAll('[data-panel-col]')].map(c => [...c.children].map(x => x.dataset.panel).join(',')).join(' | '));
  const wide = () => p.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  const first = await order(), last = () => JSON.stringify(sent.at(-1));
  await p.screenshot({ path: out + '/settings_wide.png', fullPage: true });
  t('nothing wider than the window', await wide() <= 0, await wide());
  t('every control has a value', await p.evaluate(() => [...document.querySelectorAll('select')].every(e => e.selectedIndex >= 0)), 0);
  if (!live) {
    const did = async (n, want) => { await p.waitForTimeout(150); t(n, last() === JSON.stringify(want), sent.at(-1)); };
    for (const e of await p.$$('button.mp-switch')) { const k = await e.getAttribute('data-k'), was = S.settings[k]; await e.click(); await did('switch ' + k, ['set', { key: k, value: !was }]); t('  shown', (await e.getAttribute('aria-checked')) === String(!was), was); }
    for (const e of await p.$$('select')) { const k = await e.getAttribute('data-k'), o = S.options[k].find(x => x.ok && x.v !== S.settings[k]); await e.selectOption(o.v); await did('choice ' + k, ['set', { key: k, value: o.v }]); }
    await p.click('[data-k=language] [data-v=hr]'); await did('language', ['set', { key: 'language', value: 'hr' }]);
    await p.click('[data-k=cut_seconds] [data-v="4"]'); await did('pause is a number', ['set', { key: 'cut_seconds', value: 4 }]);
    await p.fill('#nm', 'Ana Anić, "Žž"'); await p.waitForTimeout(2600); t('names saved while typing, not lost by the poll', S.settings.names === 'Ana Anić, "Žž"' && await p.inputValue('#nm') === S.settings.names, S.settings.names);
    await p.focus('#v1'); await p.keyboard.press('ArrowLeft'); await did('level', ['set', { key: 'start_volume', value: 99 }]);
    await p.click('[data-play=stop]'); await did('play', ['play', { which: 'stop' }]);
    for (const w of ['history', 'dictionary', 'update', 'window']) { await p.click(`[data-open=${w}]`); await did('open ' + w, ['open', { what: w }]); }
    t('device names are text, not HTML', await p.evaluate(() => !document.querySelector('option b')), 0);
    refuse = true; const was = S.settings.cut; await p.click('[data-k=cut]'); await p.waitForTimeout(200);
    t('a refusal is said and the switch goes back', (await p.textContent('#msg')).includes('already') && (await p.getAttribute('[data-k=cut]', 'aria-checked')) === String(was), await p.textContent('#msg')); refuse = false;
  }
  const hd = id => p.locator(`[data-panel="${id}"] > .pn-hd .pn-t`);
  const keep = live ? await (await p.request.get(url.replace('/settings', '/api/layout?page=vox-settings'))).json() : null;
  await p.evaluate(() => scrollTo(0, 0));
  let s = await hd('sound').boundingBox(), d = await hd('dictation').boundingBox();
  await p.mouse.move(s.x + 20, s.y + 5); await p.mouse.down(); await p.mouse.move(d.x + 30, d.y + 6, { steps: 10 }); await p.mouse.up();
  t('panel dragged', (await order()).startsWith('sound,'), await order());
  await p.click('[data-panel=text] .pn-fold'); await p.click('[data-pn-tg=stats]'); await p.waitForTimeout(300);
  const c2 = await b.newContext({ viewport: { width: 400, height: 900 } }), q = await c2.newPage(); await q.goto(url); await q.waitForTimeout(800);
  t('another browser gets the same layout', await q.evaluate(() => document.querySelector('[data-panel-col]').firstElementChild.dataset.panel === 'sound' && document.querySelector('[data-panel=text]').classList.contains('pn-folded') && document.querySelector('[data-panel=stats]').classList.contains('pn-hidden')), 0);
  t('narrow window fits', await q.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 0);
  await q.screenshot({ path: out + '/settings_narrow.png' });
  await p.reload(); await p.waitForTimeout(500); t('layout kept after reload', (await order()).startsWith('sound,'), await order());
  await p.click('.pn-menu-b'); await p.click('[data-pn-a=reset]'); await p.waitForTimeout(800); t('reset', await order() === first, await order());
  if (live && Object.keys(keep).length) await p.request.post(url.replace('/settings', '/api/layout?page=vox-settings'), { data: keep });
  if (!live) { S.stamp = 'b'; S.version = 88; await p.waitForTimeout(3200); t('page loads itself again after an update', (await p.textContent('#ver')) === 'Version 88', 0); refuse = true; srv.close(); srv.closeAllConnections(); await p.waitForTimeout(2500); t('says when the app is not running', (await p.textContent('#state')) === 'not running', await p.textContent('#state')); }
  t('no page errors', !errs.length, errs);
  await b.close(); console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
})();
