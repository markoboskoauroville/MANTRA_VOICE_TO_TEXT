// v109 on the RUNNING app, off-screen Chrome with an empty profile: each switch of the tab Grammar and Style is flipped and flipped
// back; the app's own state must show that only its own bit moved, and every setting is as found at the end.
//   node tests/grammar_style_live.cjs <folder for the picture>
const { chromium } = require('/Users/markobosko/Developer/arkod_web/node_modules/playwright');
const U = 'http://127.0.0.1:8865', K = ['grammar_en', 'style_en', 'grammar_hr', 'style_hr'], out = process.argv[2];
let fails = 0; const t = (n, ok, x = '') => { console.log(ok ? 'PASS' : 'FAIL', n, x); if (!ok) fails++; };
const st = async () => (await fetch(U + '/api/state')).json(), S = async () => (await st()).settings;
const set = (key, value) => fetch(U + '/api/set', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ key, value }) });
(async () => {
  const s0 = await st(); if (s0.live.state !== 'idle') { console.log('STOP: a dictation is open'); process.exit(2); }
  const was = s0.settings, b = await chromium.launch({ channel: 'chrome' });
  try {
    const p = await b.newPage({ viewport: { width: 1280, height: 700 } }); p.setDefaultTimeout(5000);
    await p.goto(U + '/settings#grammar'); await p.waitForFunction(() => document.getElementById('ver').textContent);
    const shown = () => p.evaluate(K => K.map(k => document.querySelector(`[data-tab=grammar] [data-k=${k}]`).getAttribute('aria-checked') === 'true'), K);
    t('the page shows what the app has', JSON.stringify(await shown()) === JSON.stringify(K.map(k => was[k])), JSON.stringify(await shown()));
    await p.screenshot({ path: out + '/grammar_live.png' });
    for (const k of K) {
      const flip = async v => { await p.click(`[data-tab=grammar] [data-k=${k}]`); await p.waitForFunction(([k, v]) => !pending && document.querySelector(`[data-tab=grammar] [data-k=${k}]`).getAttribute('aria-checked') === String(v), [k, v]); return S(); };
      const a = await flip(!was[k]); t(`${k}: only its own bit moved`, K.every(x => a[x] === (x === k ? !was[x] : was[x])), JSON.stringify(K.map(x => a[x])));
      await flip(was[k]);
    }
  } finally { await b.close(); for (const k of K) if ((await S())[k] !== was[k]) await set(k, was[k]); }
  const now = await S(), diff = Object.keys(was).filter(k => JSON.stringify(was[k]) !== JSON.stringify(now[k]));
  t('every setting as found', !diff.length, diff.join());
  console.log(fails ? fails + ' FAILED' : 'ALL PASS'); process.exit(fails ? 1 : 0);
})().catch(e => { console.log('FAIL', e.message); process.exit(1); });
