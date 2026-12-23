// v108 on the RUNNING app, in an off-screen Chrome with an empty profile (= the first opening ever; no window of his is touched):
// the page opens on History, and a dictation is transcribed again from there by its own buttons. Nothing is typed, no setting changes.
//   node tests/history_live.cjs /full/clip.wav <folder for the picture, private: it shows his dictations> [engine] [version]
const { chromium } = require('/Users/markobosko/Developer/arkod_web/node_modules/playwright');
const fs = require('fs'), os = require('os'), path = require('path'), U = 'http://127.0.0.1:8865', [, , clip, out, engine = 'groq_v3', version] = process.argv;
const H = path.join(os.homedir(), 'Library/Application Support/Voice to Text (Mantra)/history');
let fails = 0; const t = (n, ok, x = '') => { console.log(ok ? 'PASS' : 'FAIL', n, x); if (!ok) fails++; };
const get = async p => (await fetch(U + p)).json(), post = async (p, o) => (await fetch(U + p, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(o) })).json();
const idle = async () => { for (let i = 0; i < 150; i++) { const k = (await get('/api/state')).live.take; if (!k.working) return k; await new Promise(r => setTimeout(r, 300)); } throw Error('still working'); };
(async () => {
  const s = await get('/api/state'); if (version) t('the version that runs', String((await get('/health')).version) === version, (await get('/health')).version);
  if (s.live.state !== 'idle' || s.live.take.working) { console.log('STOP: a dictation is open, not now'); process.exit(2); }
  const before = JSON.stringify(s.settings), old = new Set(fs.readdirSync(H));
  const r = await post('/api/do', { action: 'take_test', value: clip }); if (!r.ok) throw Error(r.error); await new Promise(k => setTimeout(k, 300));
  const id = (await idle()).id; if (!/^\d{8}-\d{6}-[0-9A-F]{4}$/.test(id) || old.has(id)) throw Error('not a new take: ' + id);
  const b = await chromium.launch({ channel: 'chrome', args: ['--mute-audio'] });
  try {
    const p = await (await b.newContext({ viewport: { width: 1280, height: 860 } })).newPage(); p.setDefaultTimeout(8000); await p.goto(U + '/settings');
    await p.waitForSelector('#takes .dict'); await p.waitForFunction(i => take && take.id === i, id);
    t('the first opening: History, the first tab', await p.evaluate(() => location.hash === '#history' && document.querySelector('#tabs a').classList.contains('here') && document.querySelector('#tabs a').hash === '#history'), await p.textContent('#tabs'));
    const first = await p.textContent('#oldT'); console.log('   before |', first);
    await p.click('#al [data-v=en]'); await p.selectOption('#ae', engine); await p.click('[data-take=take_again]');
    await p.waitForFunction(() => take.versions.length === 2 && newN === 1, null, { timeout: 60000 }); await p.waitForTimeout(300);
    const again = await p.textContent('#newT'), e = JSON.parse(fs.readFileSync(`${H}/${id}/entry.json`)); console.log('   again  |', again);
    t('transcribed again from History: the text shown is the text stored', again.length > 10 && e.versions.length === 2 && e.versions[1].text === again, await p.textContent('#takeMsg'));
    await p.screenshot({ path: out + '/history_live.png' });
    await p.click('#tabs a[href="#engines"]'); await p.goto('about:blank'); await p.goto(U + '/settings'); await p.waitForTimeout(500); t('the last tab is remembered', p.url().endsWith('#engines'), p.url());
    t('no setting was changed', JSON.stringify((await get('/api/state')).settings) === before);
  } finally { await b.close(); fs.rmSync(`${H}/${id}`, { recursive: true }); }
  console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
})().catch(e => { console.log('FAIL', e.message); process.exit(1); });
