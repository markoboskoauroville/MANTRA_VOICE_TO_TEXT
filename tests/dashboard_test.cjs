// The dashboard (v88: the settings page of v87 and the menu-bar panel of v85, in tabs) in Chrome off-screen, against a stand-in
// for the app's door.
//   node tests/dashboard_test.cjs [folder for pictures]          the page alone (nothing of the app is touched)
//   ... <folder> controls | panels                                 half of it, so both halves can run at the same time
//   node tests/dashboard_test.cjs <folder> live                  the running app: reads and lays out only, changes no setting
const { chromium } = require('/Users/markobosko/Developer/arkod_web/node_modules/playwright');
const http = require('http'), fs = require('fs'), path = require('path');
const R = path.join(__dirname, '../mac/Resources'), out = process.argv[2] || '/tmp', part = process.argv[3] || 'all', live = part === 'live';
let fails = 0; const t = (n, ok, x) => { console.log(ok ? 'PASS' : 'FAIL', n, ok ? '' : JSON.stringify(x)); if (!ok) fails++; };
const opt = (...a) => a.map(([v, t, ok = true]) => ({ v, t, ok }));
const eng = opt(['groq_v3', 'Groq large-v3 · 0.6 s · ★★★★★'], ['deepgram', 'Deepgram · 1.0 s · ★★★★☆'], ['whisper', 'Whisper · no data yet', false]);
const modes = opt(['none', 'As spoken'], ['correct', 'Correct'], ['style', 'Style'], ['style_correct', 'Style + Correct']), models = opt(['off', 'None'], ['haiku', 'Claude Haiku (fastest)'], ['sonnet', 'Claude Sonnet'], ['opus', 'Claude Opus (best)']);
const S = { app: 'x', version: 88, stamp: 'a', state: 'ready', route: 'direct', voice_label: 'Voice activation (start: "Listen", end: "Send")', voice_blocked: false, stats: { today: 12, words: 640, week: 71 },
  providers: [{ name: 'Groq', keys: 3, resting: 1 }, { name: 'Soniox', keys: 0, resting: 0 }],
  settings: { cut: true, corrections: true, suggestions: false, paste: true, click: true, autohide: true, duck: true, sounds: true, frankfurt: false, voice: false, language: 'en', engine_en: 'groq_v3', engine_hr: 'groq_v3', engine_auto: 'deepgram',
    text_en: 'style_correct', text_hr: 'correct', text_auto: 'none', model_en: 'sonnet', model_hr: 'haiku', model_auto: 'off', style_button: 'opus', cut_seconds: 2, names: 'Example Name', additions: '', key_en: 'F1', key_hr: 'F2', suggest_model: '', mic: 'm1', speaker: 's1', start_volume: 100, stop_volume: 40 },
  options: { engine_en: eng, engine_hr: eng, engine_auto: eng, text_en: modes, text_hr: modes, text_auto: modes, model_en: models, model_hr: models, model_auto: models, style_button: models.slice(1), key_en: opt(['F1', 'F1'], ['F2', 'F2', false], ['F3', 'F3']), key_hr: opt(['F1', 'F1', false], ['F2', 'F2'], ['F3', 'F3']),
    suggest_model: opt(['', 'None (dictionaries only)'], ['g', 'gemma-3-1b']), mic: opt(['m1', 'Example microphone with a long name 5th Gen'], ['m2', 'Second <b>mic</b>']), speaker: opt(['s1', 'Example speakers'], ['s2', 'Other']) } };
S.live = { state: 'idle', elapsed: 0, lang: 'en', engine: { id: 'groq_v3', name: 'Groq large-v3' }, route: 'route: direct', hotkeys: 'F1 English · F2 Croatian', grammar: true, style: false, unlanded: true, blob: false, limit: 6000, chunks: 0,
  fix: { working: false, undo: true, line: 'Fix grammar: done', ok: true, app: 'TextEdit' }, stats: { lines: ['English: example engine', 'Croatian: example engine'] },
  history: [{ id: 'a1', time: '09:46', words: 'example <b>one</b>…', tag: 'typed' }, { id: 'a2', time: '09:44', words: '(no connection)', tag: 'failed', failed: true, retry: true }, { id: 'a3', time: '09:40', words: '(nothing heard)', tag: 'no text', failed: true }] };
const TABS = { dictate: 'record,dictating,fix', retranscribe: 'again', history: 'recent', engines: 'engines,route', text: 'text,words', statistics: 'stats', settings: 'keys,sound,app' };
let layout = {}, sent = [], refuse = false;
const srv = http.createServer((q, r) => {
  const u = q.url.split('?')[0], F = { '/settings': 'settings/index.html', '/dashboard': 'settings/index.html', '/settings/panels.js': 'settings/panels.js', '/settings/panels.css': 'settings/panels.css', '/settings/mantra.css': 'panel/mantra.css' };
  if (F[u]) { r.setHeader('Content-Type', u.endsWith('js') ? 'text/javascript' : u.endsWith('css') ? 'text/css' : 'text/html; charset=utf-8'); return r.end(fs.readFileSync(path.join(R, F[u]))); }
  let b = ''; q.on('data', d => b += d).on('end', () => {
    r.setHeader('Content-Type', 'application/json'); const j = b ? JSON.parse(b) : null;
    if (u === '/api/state') return r.end(JSON.stringify(S));
    if (u === '/api/layout') { const pg = new URL(q.url, 'http://x').searchParams.get('page'); if (j) layout[pg] = j; return r.end(JSON.stringify(layout[pg] || {})); }
    sent.push([u.slice(5), j]);
    if (refuse) { r.statusCode = 400; return r.end('{"ok":false,"error":"F2 is already the other language\'s key"}'); }
    if (u === '/api/set') S.settings[j.key] = j.value;
    r.end('{"ok":true}');
  });
});
(async () => {
  let url = 'http://127.0.0.1:8865/dashboard';
  if (!live) { await new Promise(k => srv.listen(0, '127.0.0.1', k)); url = `http://127.0.0.1:${srv.address().port}/dashboard`; }
  const b = await chromium.launch({ channel: 'chrome' }), c = await b.newContext({ viewport: { width: 1280, height: 860 } }), p = await c.newPage(), errs = []; p.setDefaultTimeout(5000);
  p.on('pageerror', e => errs.push(e.message)); p.on('console', m => m.type() === 'error' && !refuse && errs.push(m.text()));
  await p.goto(url); await p.waitForFunction(() => document.getElementById('ver').textContent);
  const go = async tab => { await p.click(`#tabs a[href="#${tab}"]`); await p.waitForFunction(x => !document.querySelector(`[data-tab=${x}]`).hidden, tab); };
  const order = tab => p.evaluate(x => [...document.querySelectorAll(`[data-tab=${x}] [data-panel]`)].map(e => e.dataset.panel).join(','), tab);
  const wide = q => q.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  const last = () => JSON.stringify(sent.at(-1)), first = await order('settings');
  t('opens on Dictate', await p.evaluate(() => !document.querySelector('[data-tab=dictate]').hidden), 0);
  t('the tabs are these', await p.evaluate(() => [...document.querySelectorAll('#tabs a')].map(a => a.hash.slice(1)).join()) === Object.keys(TABS).join(), 0);
  for (const [tab, ids] of Object.entries(TABS)) {
    await go(tab);
    t('tab ' + tab, await p.evaluate(x => location.hash === '#' + x && document.querySelectorAll('[data-tab]:not([hidden])').length === 1 && document.querySelector(`#tabs a[href="#${x}"]`).getAttribute('aria-current') === 'page', tab), await p.url());
    if (!live) t('  its panels', (await order(tab)) === ids, await order(tab));
    t('  nothing wider than the window', await wide(p) <= 0, await wide(p));
    if (!live) await p.screenshot({ path: `${out}/tab_${tab}.png` });
  }
  await p.goto(url); await p.waitForTimeout(300); t('the last tab is remembered', new URL(p.url()).hash === '#settings', p.url());
  await p.goto(url + '#nonsense'); await p.reload(); await p.waitForTimeout(300); t('an unknown tab opens a real one', await p.evaluate(() => document.querySelectorAll('[data-tab]:not([hidden])').length === 1), 0);
  await go('text'); await p.goBack(); await p.waitForTimeout(100); t('Back goes to the tab before', await p.evaluate(() => document.querySelector('[data-tab=text]').hidden), p.url());
  t('every control has a value', await p.evaluate(() => [...document.querySelectorAll('select')].every(e => e.selectedIndex >= 0)), 0);
  if (!live && part !== 'panels') {
    const did = async (n, want) => { for (let i = 0; i < 50 && last() !== JSON.stringify(want); i++) await p.waitForTimeout(20); await p.waitForTimeout(30); t(n, last() === JSON.stringify(want), sent.at(-1)); };
    const at = async e => go(await e.evaluate(x => x.closest('[data-tab]').dataset.tab));
    for (const e of await p.$$('button.mp-switch[data-k]')) { await at(e); const k = await e.getAttribute('data-k'), was = S.settings[k]; await e.click(); await did('switch ' + k, ['set', { key: k, value: !was }]); t('  shown', (await e.getAttribute('aria-checked')) === String(!was), was); }
    for (const e of await p.$$('select')) { await at(e); const k = await e.getAttribute('data-k'), o = S.options[k].find(x => x.ok && x.v !== S.settings[k]); await e.selectOption(o.v); await did('choice ' + k, ['set', { key: k, value: o.v }]); }
    await go('dictate');
    const act = async (n, sel, a, v = '') => { await p.click(sel); await did(n, ['do', { action: a, value: v }]); };
    await act('record', '#big', 'record'); await act('grammar', '#swG', 'grammar'); await act('style', '#swS', 'style');
    await act('fix grammar', '#fixG', 'fix_grammar'); await act('fix style', '#fixS', 'fix_style'); await act('undo the fix', '#undo', 'fix_undo'); await act('copy what did not land', '#copy', 'copy_unlanded');
    t('says which app the fix works on', (await p.textContent('#fixNote')).includes('TextEdit'), 0);
    S.live.fix.undo = false; await p.waitForTimeout(2200); t('no undo when there is nothing to undo', await p.isHidden('#undo'), 0);
    S.live.state = 'recording'; S.live.elapsed = 67; S.live.chunks = 2; await p.waitForTimeout(2200);
    t('recording: stop, time, parts', /Stop recording\s*1:07/.test(await p.textContent('#big')) && (await p.textContent('#subR')).includes('2 parts'), await p.textContent('#big'));
    t('no fix during a recording', await p.isDisabled('#fixG'), 0); await p.screenshot({ path: out + '/tab_dictate_recording.png' });
    S.live.state = 'writing'; await p.waitForTimeout(1200); t('writing: the button waits', await p.isDisabled('#big'), 0);
    S.live.state = 'idle'; S.live.style = true; await p.waitForTimeout(1200); t('style includes grammar, which is locked', await p.isDisabled('#swG') && (await p.getAttribute('#swG', 'aria-checked')) === 'true', 0); S.live.style = false;
    await go('history'); await act('type again', '#hist button:nth-of-type(1)', 'type_history', 'a1');
    t('dictations are text, not HTML', await p.evaluate(() => !document.querySelector('#hist b')), 0); t('nothing to type: not a button that acts', await p.isDisabled('#hist button:nth-of-type(3)'), 0);
    await go('retranscribe'); await act('a failed take again', '#failed button', 'retry_history', 'a2');
    await go('settings'); await act('blob', '#blob', 'blob'); await act('quit', '[data-do=quit]', 'quit');
    await go('dictate'); await p.click('[data-k=language] [data-v=hr]'); await did('language', ['set', { key: 'language', value: 'hr' }]);
    await p.click('[data-k=cut_seconds] [data-v="4"]'); await did('pause is a number', ['set', { key: 'cut_seconds', value: 4 }]);
    await go('text'); await p.fill('#nm', 'Ana Anić, "Žž"'); await p.waitForTimeout(2600); t('names saved while typing, not lost by the poll', S.settings.names === 'Ana Anić, "Žž"' && await p.inputValue('#nm') === S.settings.names, S.settings.names);
    await go('settings'); await p.focus('#v1'); await p.keyboard.press('ArrowLeft'); await did('level', ['set', { key: 'start_volume', value: 99 }]);
    await p.click('[data-play=stop]'); await did('play', ['play', { which: 'stop' }]);
    for (const w of ['history', 'dictionary', 'update', 'window']) { await go({ history: 'history', dictionary: 'text', update: 'settings', window: 'settings' }[w]); await p.click(`[data-tab]:not([hidden]) [data-open=${w}]`); await did('open ' + w, ['open', { what: w }]); }
    t('device names are text, not HTML', await p.evaluate(() => !document.querySelector('option b')), 0);
    await go('dictate'); refuse = true; const was = S.settings.cut; await p.click('[data-k=cut]'); await p.waitForTimeout(200);
    t('a refusal is said and the switch goes back', (await p.textContent('#msg')).includes('already') && (await p.getAttribute('[data-k=cut]', 'aria-checked')) === String(was), await p.textContent('#msg')); refuse = false;
  }
  if (part !== 'controls') {
  // panels: moved, folded, hidden, kept for every browser, reset; each tab has its own layout
  await go('settings');
  const hd = id => p.locator(`[data-panel="${id}"] > .pn-hd .pn-t`), lay = url.replace('/dashboard', '/api/layout?page=vox-dashboard-settings');
  const keep = live ? await (await p.request.get(lay)).json() : null;
  await p.evaluate(() => scrollTo(0, 0));
  let a = await hd('app').boundingBox(), d = await hd('keys').boundingBox();
  await p.mouse.move(a.x + 20, a.y + 5); await p.mouse.down(); await p.mouse.move(d.x + 30, d.y + 6, { steps: 10 }); await p.mouse.up();
  const moved = await order('settings'); t('panel dragged', moved !== first && moved.startsWith('app,'), moved);
  a = await hd('app').boundingBox(); await p.mouse.move(a.x + 20, a.y + 5); await p.mouse.down(); await p.mouse.move(3, 3, { steps: 8 }); await p.mouse.up();
  t('a panel dropped outside stays in its tab', (await order('settings')).includes('app'), await order('settings'));
  await p.click('[data-panel=sound] .pn-fold'); await p.click('[data-tab=settings] [data-pn-tg=keys]'); await p.waitForTimeout(300);
  const c2 = await b.newContext({ viewport: { width: 400, height: 900 } }), q = await c2.newPage(); await q.goto(url + '#settings'); await q.waitForTimeout(800);
  t('another browser gets the same layout', await q.evaluate(() => document.querySelector('[data-panel=sound]').classList.contains('pn-folded') && document.querySelector('[data-panel=keys]').classList.contains('pn-hidden')), 0);
  for (const x of Object.keys(TABS)) { await q.evaluate(h => { location.hash = h; }, x); await q.waitForTimeout(60); t('narrow window fits: ' + x, await wide(q) <= 0, await wide(q)); }
  if (!live) { await q.evaluate(() => { location.hash = 'dictate'; }); await q.waitForTimeout(100); await q.screenshot({ path: out + '/narrow.png' }); }
  await p.click('[data-panel=sound] .pn-max'); await p.evaluate(() => { location.hash = 'text'; }); await p.waitForTimeout(100); t('a filled panel does not empty the next tab', await p.isVisible('[data-panel=text]'), 0);
  await go('settings'); await p.click('[data-tab=settings] .pn-menu-b'); await p.click('[data-tab=settings] [data-pn-a=reset]'); await p.waitForTimeout(800); t('reset', await order('settings') === first, await order('settings'));
  if (live && Object.keys(keep).length) await p.request.post(lay, { data: keep });
  }
  if (!live) { S.stamp = 'b'; S.version = 89; await p.waitForTimeout(3200); t('page loads itself again after an update', (await p.textContent('#ver')) === 'Version 89', 0); refuse = true; srv.close(); srv.closeAllConnections(); await p.waitForTimeout(2500); t('says when the app is not running', (await p.textContent('#state')) === 'not running', await p.textContent('#state')); }
  t('no page errors', !errs.length, errs);
  await b.close(); console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
})();
