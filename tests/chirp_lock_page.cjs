// v104: the lock switch and the account picker: shown = stored, what is sent, the kept out account cannot be picked, green when on
const { chromium } = require('/Users/markobosko/Developer/arkod_web/node_modules/playwright');
const http = require('http'), fs = require('fs'), path = require('path'), R = path.join(__dirname, '../mac/Resources');
const set = { chirp_lock: true, chirp_account: 'two' }, sent = []; let bad = 0;
const t = (n, ok) => { console.log(ok ? 'PASS' : 'FAIL', n); if (!ok) bad = 1; };
const srv = http.createServer((q, r) => { const u = q.url.split('?')[0], f = u === '/dashboard' ? 'settings/index.html' : u === '/settings/mantra.css' ? 'panel/mantra.css' : u.slice(1);
  if (!u.startsWith('/api')) { try { r.setHeader('Content-Type', f.endsWith('js') ? 'text/javascript' : f.endsWith('css') ? 'text/css' : 'text/html'); return r.end(fs.readFileSync(path.join(R, f))); } catch { r.statusCode = 404; return r.end(); } }
  let b = ''; q.on('data', d => b += d).on('end', () => { if (u === '/api/set') { const j = JSON.parse(b); sent.push(j); set[j.key] = j.value; }
    r.end(JSON.stringify(u === '/api/state' ? { ok: true, stamp: 'a', settings: set, chirp: 'two 2 min', options: { chirp_account: [{ v: 'one', t: 'one', ok: true }, { v: 'two', t: 'two', ok: true }, { v: 'out', t: 'out', ok: false }] }, providers: [], live: {} } : { ok: true })); }); });
(async () => { await new Promise(k => srv.listen(0, '127.0.0.1', k)); const b = await chromium.launch({ channel: 'chrome' }), p = await b.newPage();
  await p.goto(`http://127.0.0.1:${srv.address().port}/dashboard#engines`); await p.waitForTimeout(1200);
  const sw = p.locator('[data-k=chirp_lock]'), se = p.locator('#ca'), seen = async () => [await sw.getAttribute('aria-checked'), await se.inputValue()].join();
  t('shown = stored: on, two', await seen() === 'true,two');
  t('on is green #33D17A', (await sw.evaluate(e => getComputedStyle(e).backgroundColor + getComputedStyle(e, '::before').backgroundColor + getComputedStyle(e, '::after').backgroundColor + getComputedStyle(e).borderColor)).includes('51, 209, 122'));
  t('the kept out account cannot be picked', await p.locator('#ca option[value=out]').evaluate(e => e.disabled));
  await sw.click(); await se.selectOption('one'); await p.waitForTimeout(500);
  t('both changes are sent', JSON.stringify(sent) === '[{"key":"chirp_lock","value":false},{"key":"chirp_account","value":"one"}]');
  await p.reload(); await p.waitForTimeout(1200); t('shown = stored after a reload: off, one', await seen() === 'false,one');
  t('the minutes are shown', (await p.locator('#chUse').textContent()).includes('2 min'));
  await b.close(); srv.close(); process.exit(bad); })();
