// The dashboard (v88: the settings page of v87 and the menu-bar panel of v85, in tabs) in Chrome off-screen, against a stand-in
// for the app's door.
//   node tests/dashboard_test.cjs [folder for pictures]          the page alone (nothing of the app is touched)
//   ... <folder> controls | panels                                 half of it, so both halves can run at the same time
//   ... <folder> hidden                                            the page out of sight (window closed, tab behind): a playing
//                                                                  recording stops when a dictation starts, never into his microphone
//   ... <folder> search                                            the search field over the settings
//   node tests/dashboard_test.cjs <folder> live                  the running app: reads and lays out only, changes no setting
const { chromium } = require('/Users/markobosko/Developer/arkod_web/node_modules/playwright');
const http = require('http'), fs = require('fs'), path = require('path');
const R = path.join(__dirname, '../mac/Resources'), out = process.argv[2] || '/tmp', part = process.argv[3] || 'all', live = part === 'live';
let fails = 0; const t = (n, ok, x) => { console.log(ok ? 'PASS' : 'FAIL', n, ok ? '' : JSON.stringify(x)); if (!ok) fails++; };
const opt = (...a) => a.map(([v, t, ok = true]) => ({ v, t, ok }));
const eng = opt(['groq_v3', 'Groq large-v3 · 0.6 s · ★★★★★'], ['deepgram', 'Deepgram · 1.0 s · ★★★★☆'], ['whisper', 'Whisper · no data yet', false]);
const modes = opt(['none', 'As spoken'], ['correct', 'Correct'], ['style', 'Style'], ['style_correct', 'Style + Correct']), models = opt(['off', 'None'], ['haiku', 'Claude Haiku (fastest)'], ['sonnet', 'Claude Sonnet'], ['opus', 'Claude Opus (best)']);
const S = { chirp: 'Sent this month from this Mac: one 1 min, two 2 min.', others: [{ id: 'speechify', name: 'Speechify', installed: true }], app: 'x', version: 88, stamp: 'a', state: 'ready', route: 'direct', voice_label: 'Voice activation (start: "Listen", end: "Send")', voice_blocked: false, stats: { today: 12, words: 640, week: 71 },
  providers: [{ name: 'Groq', keys: 3, resting: 1 }, { name: 'Soniox', keys: 0, resting: 0 }],
  settings: { grammar_en: true, style_en: true, grammar_hr: true, style_hr: false, chirp_lock: true, chirp_account: 'two', cut: true, chirp_talking: true, corrections: true, suggestions: false, paste: true, click: true, duck: true, sounds: true, frankfurt: false, voice: false, language: 'en', engine_en: 'groq_v3', engine_hr: 'groq_v3', engine_auto: 'deepgram',
    text_en: 'style_correct', text_hr: 'correct', text_auto: 'none', model_en: 'sonnet', model_hr: 'haiku', model_auto: 'off', style_button: 'opus', cut_seconds: 2, chirp_region: 'eu', fallback_1: 'groq_v3', fallback_2: 'groq_v3', fallback_3: 'groq_v3', names: 'Example Name', additions: '', key_en: 'F1', key_hr: 'F2', suggest_model: '', mic: 'm1', speaker: 's1', start_volume: 100, stop_volume: 40 },
  options: { fallback_1: eng, fallback_2: eng, fallback_3: eng, chirp_account: opt(['one', 'one'], ['two', 'two · trial credit'], ['out', 'out · kept out', false]), engine_en: eng, engine_hr: eng, engine_auto: eng, text_en: modes, text_hr: modes, text_auto: modes, model_en: models, model_hr: models, model_auto: models, style_button: models.slice(1), key_en: opt(['F1', 'F1'], ['F2', 'F2', false], ['F3', 'F3']), key_hr: opt(['F1', 'F1', false], ['F2', 'F2'], ['F3', 'F3']),
    suggest_model: opt(['', 'None (dictionaries only)'], ['g', 'gemma-3-1b']), mic: opt(['m1', 'Example microphone with a long name 5th Gen'], ['m2', 'Second <b>mic</b>']), speaker: opt(['s1', 'Example speakers'], ['s2', 'Other']) } };
S.live = { state: 'idle', elapsed: 0, lang: 'en', engine: { id: 'groq_v3', name: 'Groq large-v3' }, route: 'route: direct', hotkeys: 'F1 English · F2 Croatian', grammar: true, style: false, unlanded: true, limit: 6000, chunks: 0,
  fix: { working: false, undo: true, line: 'Fix grammar: done', ok: true, app: 'TextEdit' }, stats: { lines: ['English: example engine', 'Croatian: example engine'] },
  history: [{ id: 't9', time: '10:02', words: 'we meat at the <b>studio</b>…', tag: 'typed' }, { id: 't8', time: '09:58', words: '(no connection)', tag: 'failed', failed: true, retry: true }, { id: 'a3', time: '09:40', words: '(nothing heard)', tag: 'no text', failed: true }, { id: 'a2', time: '09:30', words: 'its audio is <b>gone</b>', tag: 'typed' }] };
const TABS = { history: 'recent,again,compare', dictate: 'record,dictating,fix', engines: 'engines,route', grammar: 'gs_en,gs_hr', text: 'text,words', statistics: 'stats', settings: 'keys,sound,app,other' };
// the takes with kept audio, and what the door's take_* actions do to them (Retake.swift)
const ver = (n, title, text, why = '') => ({ n, title, text, why });
const T = { t9: { id: 't9', time: '10:02', lang: 'en', again_lang: 'hr', seconds: 2, noisy: true, kept: 0, undo: '', versions: [ver(0, '1. Groq EN', 'we meat at the <b>studio</b> on friday')] },
  t8: { id: 't8', time: '09:58', lang: 'hr', again_lang: 'en', seconds: 61, noisy: false, kept: 0, undo: '', versions: [ver(0, '1. Deepgram HR', '', 'no connection')] },
  '05': { id: '05', time: '08:10', lang: 'en', again_lang: 'hr', seconds: 9, noisy: false, kept: 1, undo: '', versions: [ver(0, '1. Groq EN', 'older'), ver(1, '2. Groq EN', 'older than the last five')] } };
const row = (x, words, tag, failed) => ({ id: x.id, time: x.time, words, tag, failed, noisy: x.noisy, lang: x.lang, seconds: x.seconds, kept: x.kept });
S.live.take = { working: false, rev: 0, line: '', id: '' };
const wav = () => { const n = 32000, b = Buffer.alloc(44 + n * 2); b.write('RIFF', 0); b.writeUInt32LE(36 + n * 2, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22); b.writeUInt32LE(16000, 24); b.writeUInt32LE(32000, 28); b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34); b.write('data', 36); b.writeUInt32LE(n * 2, 40); return b; };
function result(id, title, text, line) { const x = T[id]; x.versions.push(ver(x.versions.length, (x.versions.length + 1) + '. ' + title, text)); x.undo = line; S.live.take = { working: false, rev: S.live.take.rev + 1, line, ok: true, id }; }
let layout = {}, sent = [], refuse = false;
const srv = http.createServer((q, r) => {
  const u = q.url.split('?')[0], F = { '/settings': 'settings/index.html', '/dashboard': 'settings/index.html', '/settings/panels.js': 'settings/panels.js', '/settings/panels.css': 'settings/panels.css', '/settings/search.js': 'settings/search.js', '/settings/mantra.css': 'panel/mantra.css' };
  if (F[u]) { r.setHeader('Content-Type', u.endsWith('js') ? 'text/javascript' : u.endsWith('css') ? 'text/css' : 'text/html; charset=utf-8'); return r.end(fs.readFileSync(path.join(R, F[u]))); }
  let b = ''; q.on('data', d => b += d).on('end', () => {
    r.setHeader('Content-Type', 'application/json'); const j = b ? JSON.parse(b) : null;
    if (u === '/api/state') return r.end(JSON.stringify(S));
    if (u === '/api/layout') { const pg = new URL(q.url, 'http://x').searchParams.get('page'); if (j) layout[pg] = j; return r.end(JSON.stringify(layout[pg] || {})); }
    if (u === '/api/listening') return r.end(JSON.stringify({ on: S.live.state === 'recording' || S.live.state === 'paused' }));
    if (u === '/api/takes') return r.end(JSON.stringify({ takes: [row(T.t9, 'we meat at the <b>studio</b>…', 'typed'), row(T.t8, '(no connection)', 'failed', true), row(T['05'], 'older than the last five', 'typed')] }));
    if (u === '/api/take') return r.end(JSON.stringify(T[new URL(q.url, 'http://x').searchParams.get('id')]));
    if (u === '/api/take/audio') { r.setHeader('Content-Type', 'audio/wav'); return r.end(wav()); }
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
  t('the first opening is History', await p.evaluate(() => !document.querySelector('[data-tab=history]').hidden && location.hash === '#history'), p.url());
  await p.evaluate(() => localStorage.setItem('vox-tab', 'retranscribe')); await p.goto('about:blank'); await p.goto(url); await p.waitForTimeout(200); t('a remembered Retranscribe opens History', new URL(p.url()).hash === '#history' && await p.isVisible('[data-panel=again]'), p.url());
  // VX-C1: Close stands in the middle of the title row and quits the app (never pressed against the running app here)
  for (const w of [1280, 380]) {
    await p.setViewportSize({ width: w, height: 860 });
    const r = await p.evaluate(() => { const b = document.querySelector('header [data-do=quit]'), t = document.querySelector('header .mp-eyebrow'); if (!b) return null;
      const x = b.getBoundingClientRect(), y = t.getBoundingClientRect(); return { off: x.x + x.width / 2 - innerWidth / 2, row: Math.abs(x.y + x.height / 2 - y.y - y.height / 2), left: y.x < x.x, text: b.textContent }; });
    t(`Close app in the middle of the title row, window ${w}`, r && r.text === 'Close app' && Math.abs(r.off) <= 10 && r.row < 8 && r.left, JSON.stringify(r));
    t(`  nothing wider than the window`, await wide(p) <= 0, await wide(p));
  }
  await p.setViewportSize({ width: 1280, height: 860 });
  // v130: Close is the plain word: no fill, no outline; underlined only under the pointer
  { const look = () => p.evaluate(() => { const c = getComputedStyle(document.querySelector('header [data-do=quit]')); return { bg: c.backgroundColor, img: c.backgroundImage, bw: c.borderTopWidth, sh: c.boxShadow, ul: c.textDecorationLine }; });
    await p.mouse.move(5, 400); const a = await look(); await p.hover('header [data-do=quit]'); const b = await look(); await p.mouse.move(5, 400);
    const bare = x => x.bg === 'rgba(0, 0, 0, 0)' && x.img === 'none' && x.bw === '0px' && x.sh === 'none';
    t('Close is the plain word, no fill, no outline', bare(a) && bare(b) && a.ul === 'none', JSON.stringify(a));
    t('  underlined under the pointer', b.ul === 'underline', JSON.stringify(b)); }
  if (!live) { await p.hover('header [data-do=quit]'); await p.screenshot({ path: out + '/close_header_hover.png' }); await p.mouse.move(5, 400); await p.screenshot({ path: out + '/close_header.png' }); if (await p.$('header [data-do=quit]')) { await p.click('header [data-do=quit]'); await p.waitForTimeout(200); t('Close asks the app to quit', last() === JSON.stringify(['do', { action: 'quit', value: '' }]), last()); await p.goto('about:blank'); await p.goto(url); await p.waitForFunction(() => document.getElementById('ver').textContent); } }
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
  if (part === 'hidden') {
    const paused = () => p.evaluate(() => au.paused);
    await p.evaluate(() => { au.loop = true; });              // the stand-in's recording is only 2 s long
    await go('history'); await p.waitForSelector('#takes button'); await p.waitForTimeout(200);
    await p.click('#play'); await p.waitForTimeout(500); t('a recording plays', !(await paused()), 0);
    S.live.state = 'recording'; await p.waitForTimeout(2600); t('in sight: a dictation starts, the recording stops', await paused(), 0);
    S.live.state = 'idle'; await p.waitForTimeout(2600); await p.click('#play'); await p.waitForTimeout(300); t('it plays again', !(await paused()), 0);
    await p.evaluate(() => { Object.defineProperty(document, 'hidden', { configurable: true, get: () => true }); document.dispatchEvent(new Event('visibilitychange')); });
    S.live.state = 'recording'; await p.waitForTimeout(2600); t('out of sight: a dictation starts, the recording stops', await paused(), 0);
    S.live.state = 'idle'; await p.evaluate(() => au.play()); await p.waitForTimeout(1500); t('out of sight: it plays on while nobody dictates', !(await paused()), 0);
    S.live.state = 'recording'; await p.waitForTimeout(700); t('  and stops within 0.7 s', await paused(), 0);
    await p.evaluate(() => au.play()); await p.waitForTimeout(400); t('Play during a dictation does not go on', await paused(), 0);
    S.live.state = 'idle'; await p.evaluate(() => { pending++; return au.play(); }); await p.waitForTimeout(300); S.live.state = 'recording'; await p.waitForTimeout(700); t('a busy page stops it too', await paused(), 0);
    await b.close(); srv.close(); console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
  }
  // THE SEARCH (v91): rows and panels of every settings tab at once, the real controls, nothing else changed by it
  if (part === 'search' || part === 'all' || live) {
    const seen = q => p.evaluate(x => [...document.querySelectorAll(x)].filter(e => e.offsetParent).map(e => e.dataset.k || e.dataset.panel || e.id || e.dataset.open), q);
    const type = async q => { await p.fill('#find', q); await p.waitForTimeout(60); }, marked = () => p.evaluate(() => [...(CSS.highlights.get('found') || [])].map(String).join('|'));
    await go('engines'); await p.keyboard.press('Meta+f'); t('Cmd+F goes to the field', await p.evaluate(() => document.activeElement.id === 'find'), 0);
    await p.keyboard.type('hotkey'); await p.waitForTimeout(60); t('hotkey: the two keys, from another tab', (await seen('[data-k]')).join() === 'key_en,key_hr' && (await seen('[data-panel]')).join() === 'keys', [await seen('[data-k]'), await seen('[data-panel]')]);
    await type('mikrofon'); t('a Croatian word finds it', (await seen('[data-k]')).join() === 'mic', await seen('[data-k]')); await type('microphone'); t('the matching words are marked', /^(microphone\|?)+$/i.test(await marked()), await marked()); if (!live) await p.screenshot({ path: out + '/search_microphone.png' });
    for (const e of await p.evaluate(() => SettingsSearch.list.filter(e => e.at).map(e => [e.id, e.label, e.at, e.tab]))) { await type(e[1]); const ok = await p.evaluate(([, , at, tab]) => { const x = document.querySelector(`[data-tab=${tab}] ${at}`); return !!x && !!x.offsetParent; }, e); if (!ok) t('its own label shows ' + e[0], false, e); }
    const blind = await p.evaluate(async () => { const bad = [], f = document.getElementById('find'); for (const e of SettingsSearch.list.filter(e => e.at)) { const x = document.querySelector(`[data-tab=${e.tab}] ${e.at}`), r = x.closest('.row'), l = r && r.querySelector('label,.l'); const w = l && l.firstChild.textContent; if (w && !SettingsSearch.find(w).some(y => y.id === e.id)) bad.push([e.id, w]); } return bad; });
    t('every setting is found by the words the page shows', !blind.length, blind);
    await type('benchmark'); t('what only the window has is named, not called missing', await p.isVisible('#findWin button') && !(await p.isVisible('#findNone')), await p.textContent('#findWin'));
    await type('qqzzx'); t('nothing: it is said', (await p.textContent('#findNone')).trim() === 'No setting found' && await p.isVisible('#findNone') && !(await seen('[data-panel]')).length, 0);
    await p.keyboard.press('Escape'); await p.waitForTimeout(60); t('Esc clears, the tab is back whole', (await p.inputValue('#find')) === '' && (await p.isHidden('#findNone')) && (await seen('[data-panel]')).join() === 'engines,route' && !(await marked()) && await p.evaluate(() => location.hash === '#engines'), await seen('[data-panel]'));
    await type('engine'); await p.hover('#find'); const fb = await p.locator('#find').boundingBox(); await p.mouse.click(fb.x + fb.width - 12, fb.y + fb.height / 2); await p.waitForTimeout(60); t('x clears', (await seen('[data-panel]')).join() === 'engines,route' && (await p.inputValue('#find')) === '', await seen('[data-panel]'));
    await type('engine'); await p.click('#tabs a[href="#engines"]'); await p.waitForTimeout(60); t('a click on the same tab ends the search', (await p.inputValue('#find')) === '' && (await seen('[data-panel]')).join() === 'engines,route', 0);
    await type('engine'); await go('text'); t('a click on another tab too', (await p.inputValue('#find')) === '' && (await seen('[data-panel]')).join() === 'text,words', await seen('[data-panel]'));
    if (!live) {
      await go('settings'); await p.click('[data-panel=sound] .pn-fold'); await p.click('[data-tab=settings] [data-pn-tg=keys]'); await p.waitForTimeout(100); await type('key'); t('a folded or hidden panel is opened for the search', (await seen('[data-k]')).includes('key_en'), await seen('[data-k]'));
      await type('quiet'); await p.click('[data-k=duck]'); await p.waitForTimeout(150); t('the control works in the search', JSON.stringify(sent.at(-1)) === '["set",{"key":"duck","value":false}]' && (await seen('[data-k]')).join() === 'duck', sent.at(-1));
      await type(''); t('  and is as he left it after', await p.evaluate(() => document.querySelector('[data-panel=sound]').classList.contains('pn-folded') && document.querySelector('[data-panel=keys]').classList.contains('pn-hidden')), 0);
      await p.click('[data-tab=settings] .pn-menu-b'); await p.click('[data-tab=settings] [data-pn-a=reset]'); await p.waitForTimeout(300); S.settings.duck = true; sent = [];
      await p.setViewportSize({ width: 400, height: 860 }); await type('engine'); t('narrow window fits', await wide(p) <= 0, await wide(p)); await type(''); await p.setViewportSize({ width: 1280, height: 860 });
    }
    if (part === 'search') { t('no page errors', !errs.length, errs); await b.close(); srv.close(); console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0); }
  }
  if (!live && part !== 'panels') {
    const did = async (n, want) => { for (let i = 0; i < 50 && last() !== JSON.stringify(want); i++) await p.waitForTimeout(20); await p.waitForTimeout(30); t(n, last() === JSON.stringify(want), sent.at(-1)); };
    const at = async e => go(await e.evaluate(x => x.closest('[data-tab]').dataset.tab));
    for (const e of await p.$$('button.mp-switch[data-k]')) { await at(e); const k = await e.getAttribute('data-k'), was = S.settings[k]; await e.click(); await did('switch ' + k, ['set', { key: k, value: !was }]); t('  shown', (await e.getAttribute('aria-checked')) === String(!was), was); }
    for (const e of await p.$$('select[data-k]')) { await at(e); const k = await e.getAttribute('data-k'), o = S.options[k].find(x => x.ok && x.v !== S.settings[k]); await e.selectOption(o.v); await did('choice ' + k, ['set', { key: k, value: o.v }]); }
    await go('dictate');
    const act = async (n, sel, a, v = '') => { await p.click(sel); await did(n, ['do', { action: a, value: v }]); };
    await act('record', '#big', 'record'); await act('grammar', '#swG', 'grammar'); await act('style', '#swS', 'style');
    await act('fix grammar', '#fixG', 'fix_grammar'); await act('fix style', '#fixS', 'fix_style'); await act('undo the fix', '#undo', 'fix_undo'); await act('copy what did not land', '#copy', 'copy_unlanded');
    t('says which app the fix works on', (await p.textContent('#fixNote')).includes('TextEdit'), 0);
    S.live.fix.undo = false; await p.waitForTimeout(2200); t('no undo when there is nothing to undo', await p.isHidden('#undo'), 0);
    t('no Pause while nothing records', await p.isHidden('#pause'), 0);
    S.live.state = 'recording'; S.live.elapsed = 67; S.live.chunks = 2; await p.waitForTimeout(2200);
    t('Pause while recording', (await p.textContent('#pause').catch(() => '')) === 'Pause' && await p.isVisible('#pause'), 0); await act('pause', '#pause', 'pause');
    S.live.state = 'paused'; await p.waitForTimeout(2200); t('paused: the button says Continue', (await p.textContent('#pause').catch(() => '')) === 'Continue', 0);
    S.live.state = 'recording'; await p.waitForTimeout(2200);
    t('recording: stop, time, parts', /Stop recording\s*1:07/.test(await p.textContent('#big')) && (await p.textContent('#subR')).includes('2 parts'), await p.textContent('#big'));
    t('no fix during a recording', await p.isDisabled('#fixG'), 0); await p.screenshot({ path: out + '/tab_dictate_recording.png' });
    S.live.state = 'writing'; await p.waitForTimeout(1200); t('writing: the button waits', await p.isDisabled('#big'), 0);
    S.live.state = 'idle'; S.live.style = true; await p.waitForTimeout(1200); t('style on: grammar stays as it is and is not locked', !(await p.isDisabled('#swG')) && (await p.getAttribute('#swG', 'aria-checked')) === 'true' && (await p.getAttribute('#swS', 'aria-checked')) === 'true', 0); S.live.style = false;
    await go('history'); await p.waitForSelector('#takes .dict'); await p.waitForTimeout(300);
    const nth = n => `#takes .dict:nth-of-type(${n})`;
    t('one list: every dictation once, newest first', (await p.$$eval('#takes .dict .take i:first-child', x => x.map(e => e.textContent).join())) === '10:02,09:58,08:10,09:40,09:30'.split(',').sort().reverse().join(), await p.textContent('#takes'));
    await act('type again', nth(1) + ' .side', 'type_history', 't9');
    t('dictations are text, not HTML', await p.evaluate(() => !document.querySelector('#takes b')), 0); t('no words: no Type button', (await p.locator(nth(3) + ' .side').count()) === 0, 0);
    t('no audio any more: cannot be chosen, can be typed', await p.isDisabled(nth(4) + ' .take'), 0); await act('  typed', nth(4) + ' .side', 'type_history', 'a2');
    await act('older than the last five: typed too, the text in use', nth(5) + ' .side', 'take_type', '05 1');
    await act('a failed take again', nth(2) + ' .side', 'retry_history', 't8');
    // RETRANSCRIBE: a take is chosen, heard, written down again, corrected, compared, kept, undone
    await go('history'); await p.waitForSelector('#takes button'); await p.waitForTimeout(200);
    const txt = x => p.textContent(x), dis = x => p.isDisabled(`[data-take=${x}]`), beat = () => p.waitForTimeout(2400);
    t('takes: noisy and failed are marked', /noisy/.test(await txt('#takes .dict:nth-of-type(1)')) && /failed/.test(await txt('#takes .dict:nth-of-type(2) .take')), await txt('#takes'));
    t('the text it gave, as text', (await txt('#oldT')) === T.t9.versions[0].text && await p.evaluate(() => !document.querySelector('#oldT b, #takes b')), await txt('#oldT'));
    // v93: the engine set for the language is the master; the language comes first and stands on the other one
    const al = () => p.evaluate(() => document.querySelector('#al .on').dataset.v), ae = () => p.inputValue('#ae'), sets = () => sent.filter(x => x[0] === 'set').length, sets0 = sets();
    t('a take in English opens with Croatian chosen', (await al()) === 'hr', await al());
    t('the engine is the one set for Croatian', (await ae()) === S.settings.engine_hr, await ae());
    S.settings.engine_hr = 'deepgram'; S.settings.engine_en = 'groq_v3'; await beat(); t('  and follows when that is changed', (await ae()) === 'deepgram', await ae());
    await p.click('#al [data-v=en]'); t('another language: the engine set for that one', (await ae()) === 'groq_v3', await ae()); await p.click('#al [data-v=hr]');
    t('the language is the first and biggest control', await p.evaluate(() => { const h = e => e.getBoundingClientRect().height, s = document.querySelector('[data-panel=again]'); return s.querySelector('.row').contains(document.getElementById('al')) && [...s.querySelectorAll('button:not(#al *),select,input')].every(e => h(e) < h(document.getElementById('al'))); }), 0);
    await p.selectOption('#ae', 'groq_v3'); await beat(); t('another engine can be chosen for one run', (await ae()) === 'groq_v3', await ae());
    t('nothing new yet: nothing to keep or undo', await dis('take_keep') && await dis('take_undo'), 0);
    await p.click('#play'); await p.waitForFunction(() => Number(document.getElementById('seek').value) > 0, null, { timeout: 4000 }).catch(() => 0); t('the recording plays', (await txt('#play')) === 'Pause' && Number(await p.inputValue('#seek')) > 0, [await txt('#play'), await p.inputValue('#seek')]); await p.click('#play'); await p.waitForTimeout(100); t('  and stops', (await txt('#play')) === 'Play', 0);
    await act('transcribe again: engine and language', '[data-take=take_again]', 'take_again', 't9 groq_v3 hr');
    S.live.take = { working: true, what: 'transcribing again with Deepgram HR', seconds: 3, rev: 0, line: '', id: 't9' }; await p.waitForTimeout(2300);
    t('while it works: said, and nothing else starts', /Deepgram HR.*3 s/.test(await txt('#takeMsg')) && await dis('take_again') && await dis('take_grammar'), await txt('#takeMsg'));
    result('t9', 'Deepgram HR', 'we meet at the <b>studio</b> on friday', 'transcribed again with Deepgram HR'); await beat();
    t('after the run the set engine is back, and no setting was written', (await ae()) === 'deepgram' && sets() === sets0 && S.settings.engine_hr === 'deepgram', [await ae(), sets() - sets0]); S.settings.engine_hr = 'groq_v3';
    t('old and new side by side', (await txt('#oldT')) === T.t9.versions[0].text && (await txt('#newT')) === T.t9.versions[1].text, await txt('#newT'));
    t('only the changed words are marked', (await p.$$eval('#oldT .ch', x => x.map(e => e.textContent).join())) === 'meat' && (await p.$$eval('#newT .ch', x => x.map(e => e.textContent).join())) === 'meet', 0);
    await p.screenshot({ path: out + '/tab_history_compare.png' });
    await act('grammar on the new text', '[data-take=take_grammar]', 'take_grammar', 't9 1');
    result('t9', 'grammar by Groq', 'We meet at the <b>studio</b> on Friday.', 'grammar corrected by Groq'); await beat();
    t('the text worked on stands on the left', (await p.inputValue('#oldV')) === '1' && (await p.inputValue('#newV')) === '2', await p.inputValue('#oldV'));
    await act('style', '[data-take=take_style]', 'take_style', 't9 2'); await act('copy', '[data-take=take_copy]', 'take_copy', 't9 2'); await act('type at the cursor', '[data-take=take_type]', 'take_type', 't9 2');
    await act('keep', '[data-take=take_keep]', 'take_keep', 't9 2'); T.t9.kept = 2; S.live.take = { ...S.live.take, rev: 9, line: 'kept as the text of this take' }; await beat(); t('  kept once', await dis('take_keep') && /in use/.test(await txt('#newV')), await txt('#newV'));
    await act('undo', '[data-take=take_undo]', 'take_undo', 't9'); T.t9.versions.pop(); T.t9.kept = 0; S.live.take = { ...S.live.take, rev: 10, line: 'undone' }; await beat(); t('  the version is gone', (await txt('#newT')) === T.t9.versions[1].text, await txt('#newT'));
    await p.selectOption('#oldV', '1'); await p.waitForTimeout(50); t('any two versions can be compared', (await txt('#oldT')) === T.t9.versions[1].text, 0);
    await p.click('#takes .dict:nth-of-type(2) .take'); await p.waitForTimeout(400); t('a take in Croatian opens with English chosen', (await al()) === 'en', await al()); t('a failed take says why', /no connection/.test(await txt('#oldT')) && await dis('take_grammar') && await dis('take_copy') && !(await dis('take_again')), await txt('#oldT'));
    await go('settings'); t('the shared button says Quit app', (await txt('[data-pn-quit]')) === 'Quit app', await txt('[data-pn-quit]'));
    t('an installed program has its button', await p.isVisible('[data-other=speechify]') && !(await p.isVisible('[data-other-no=speechify]')), 0);
    S.others[0].installed = false; await beat(); t('a missing one says so', !(await p.isVisible('[data-other=speechify]')) && await p.isVisible('[data-other-no=speechify]'), 0); S.others[0].installed = true; await beat();
    await act('use Speechify', '[data-other=speechify]', 'use_other', 'speechify');
    await act('quit', '[data-pn-quit]', 'quit');
    await go('dictate'); await p.click('[data-k=language] [data-v=hr]'); await did('language', ['set', { key: 'language', value: 'hr' }]);
    await p.click('[data-k=cut_seconds] [data-v="4"]'); await did('pause is a number', ['set', { key: 'cut_seconds', value: 4 }]);
    await go('engines'); t('Chirp 3 region shows the one set', (await p.locator('[data-k=chirp_region] [data-v=eu]').count()) === 1, 0); await p.click('[data-k=chirp_region] [data-v=us]', { timeout: 3000 }); await did('Chirp 3 region', ['set', { key: 'chirp_region', value: 'us' }]);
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
  if (!live) { S.stamp = 'b'; S.version = 91; await p.waitForTimeout(3200); t('page loads itself again after an update', (await p.textContent('#ver')) === 'Version 91', 0);
  // v130 (Marko 26.12.2026: 'when app is closed, also its web UI setting is closed together with it'): the app says it is closing, the page closes itself
    await p.evaluate(() => { window.close = () => { window.__closed = true; }; }); S.closing = true; await p.waitForTimeout(2600); t('page closes itself when the app closes', await p.evaluate(() => window.__closed === true), 0); S.closing = false;
    refuse = true; srv.close(); srv.closeAllConnections(); await p.waitForTimeout(2500); t('says when the app is not running', (await p.textContent('#state')) === 'not running', await p.textContent('#state')); }
  t('no page errors', !errs.length, errs);
  await b.close(); console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
})();
