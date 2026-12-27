/* Mantra panels: the one panel module of every mini web page (rule: MANTRA_MANIFEST modules/mini-web-pages.md).
   No dependencies, offline. Marko, 20.12.2026: "mini web pages ... with multiple panels for controlling, and those
   panels always can be rearranged with the mouse and collapsed." Also modules/panel-toggles-standard.md (13.12.2026):
   boxes to show / hide panels, ⤢ to let one panel fill the page, double click on its title does the same.

   Markup: any element with data-panel="<id>" is a panel; data-title="<Title>" names it. Its parent is its column
   (name from data-panel-col, else "main"); panels move between columns that carry data-panel-col.
       <div data-panel-col="main">
         <section data-panel="now" data-title="Now">...anything...</section>
       </div>
   The module adds the title bar (drag handle, title, ⤢, chevron) and wraps the content in .pn-bd.

   JS:
       const P = Panels.init({page: "delivery-board", layoutUrl: "/api/layout", menu: el, toggles: el});
       P.apply()        after you (re)render panels: adds title bars, puts back order, folds, hidden, max
       P.busy()         true while a panel is being dragged (do not re-render then)
       Panels.quitApp(el, {run})   the "Quit app" button of the app's settings; run() closes the app, false = it could not
       P.reset()        forget the layout; P.fold(id, bool) P.show(id, bool) P.max(id|null) P.state()
       init({search: input, items: "[data-find]"})   the one search field: typing leaves only the items that hold every typed
                        word (their text, title and data-find; a panel's own title brings all its items), also inside folded and
                        hidden panels, which open for as long as the search lasts; Esc empties it; "nothing found" when so.
       P.find()         search again (apply() does it by itself)
   Every text field of the page gets the clear X by itself (hover + text; on touch whenever it holds text).
   Layout = {cols: {main: [ids]}, folded: [ids], hidden: [ids]} in localStorage "panels:<page>" and, if layoutUrl
   is given, GET <layoutUrl>?page=<page> at start (the server wins when it has one) and POST the same JSON on change. */
window.Panels = (function () {
  "use strict";
  let api_clearX = () => {};
  const esc = s => String(s == null ? "" : s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));

  // ---- Clear X: every text field of the page (Marko, 26.12.2026, boot/rules/input-clear-x-everywhere.md). Pointer over a field
  // with text = an X at its right end; a click there empties it, keeps the cursor and fires "input". On a touch screen (no
  // hover) every field with text has it. The X is the field's own background picture: no extra elements, the page's layout
  // stays its own, and it holds for fields drawn later.
  (function clearX() {
    const FIELDS = 'input:not([type]),input[type="text" i],input[type="search" i],input[type="url" i],input[type="email" i],input[type="tel" i],input[type="password" i]';
    const ZONE = 26, touch = matchMedia("(hover: none)").matches, on = new Map();
    const X = 'url("data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><path d="M1.5 1.5l7 7M8.5 1.5l-7 7" stroke="#a5998a" stroke-width="1.2" stroke-linecap="round"/></svg>') + '")';
    const PROPS = ["background-image", "background-repeat", "background-position", "background-size", "padding-right", "box-sizing", "width", "height", "cursor"];
    let over = null;
    const field = t => t && t.matches && t.matches(FIELDS) ? t : null;
    const inZone = (f, e) => e.clientX >= f.getBoundingClientRect().right - ZONE;

    function put(f) {
      if (on.has(f)) return;
      const was = PROPS.map(k => [k, f.style.getPropertyValue(k), f.style.getPropertyPriority(k)]);
      const w = f.offsetWidth, h = f.offsetHeight, pad = parseFloat(getComputedStyle(f).paddingRight) || 0;
      const set = (k, v) => f.style.setProperty(k, v, "important");
      set("padding-right", Math.max(pad, ZONE) + "px");
      // a field that sizes itself would grow by the padding: hold it at the size it had
      if (w && f.offsetWidth !== w) { set("box-sizing", "border-box"); set("width", w + "px"); set("height", h + "px"); }
      set("background-image", X); set("background-repeat", "no-repeat"); set("background-position", "right 8px center"); set("background-size", "10px 10px");
      on.set(f, was);
    }
    function off(f) {
      const was = on.get(f); if (!was) return;
      for (const [k, v, pr] of was) { if (v) f.style.setProperty(k, v, pr); else f.style.removeProperty(k); }
      on.delete(f);
    }
    function refresh(f) { if (f.value && !f.disabled && !f.readOnly && (touch || f === over)) put(f); else off(f); }
    const all = () => { for (const f of [...on.keys()]) if (!f.isConnected) on.delete(f); document.querySelectorAll(FIELDS).forEach(refresh); };

    document.addEventListener("pointerover", e => { const f = field(e.target); if (f) { over = f; refresh(f); } }, true);
    document.addEventListener("pointerout", e => { const f = field(e.target); if (f && e.relatedTarget !== f) { if (over === f) over = null; refresh(f); } }, true);
    document.addEventListener("pointermove", e => {
      const f = field(e.target); if (!f) return;
      over = f; refresh(f);
      if (on.has(f)) f.style.setProperty("cursor", inZone(f, e) ? "pointer" : "text", "important");
    }, true);
    document.addEventListener("input", e => { const f = field(e.target); if (f) refresh(f); }, true);
    document.addEventListener("pointerdown", e => {
      const f = field(e.target); if (!f || e.button !== 0 || !on.has(f) || !inZone(f, e)) return;
      e.preventDefault();
      f.value = ""; f.focus();
      f.dispatchEvent(new Event("input", { bubbles: true }));
    }, true);
    if (touch) { document.addEventListener("focusout", all, true); if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", all); else all(); }
    api_clearX = () => { if (touch) all(); };
  })();

  function init(opt) {
    opt = opt || {};
    const page = opt.page || location.pathname || "page";
    const KEY = "panels:" + page;
    const root = opt.root || document;
    let L = read(), dragging = null, maxed = null, listeners = [];

    function read() {
      try { return norm(JSON.parse(localStorage.getItem(KEY) || "null")); } catch (e) { return norm(null); }
    }
    function norm(s) { s = s && typeof s === "object" ? s : {}; return { cols: s.cols || {}, folded: s.folded || [], hidden: s.hidden || [] }; }
    const panels = () => [...root.querySelectorAll("[data-panel]")];
    const byId = id => root.querySelector('[data-panel="' + CSS.escape(id) + '"]');
    const colOf = p => p.parentElement;
    const colName = c => (c && c.dataset.panelCol) || "main";

    function capture() {
      // what the page shows now, merged over what was saved (panels not on this page keep their saved place)
      const cols = Object.assign({}, L.cols);
      const seen = new Set();
      for (const p of panels()) { const c = colName(colOf(p)); if (!seen.has(c)) { seen.add(c); cols[c] = []; } }
      for (const p of panels()) cols[colName(colOf(p))].push(p.dataset.panel);
      // keep ids from the saved list that are absent now, at their old index
      for (const c of Object.keys(L.cols)) if (seen.has(c)) {
        L.cols[c].forEach((id, i) => { if (!byId(id) && !cols[c].includes(id)) cols[c].splice(Math.min(i, cols[c].length), 0, id); });
      }
      const fold = new Set(L.folded.filter(id => !byId(id))), hid = new Set(L.hidden.filter(id => !byId(id)));
      for (const p of panels()) { if (p.classList.contains("pn-folded")) fold.add(p.dataset.panel); if (p.classList.contains("pn-hidden")) hid.add(p.dataset.panel); }
      L = { cols, folded: [...fold], hidden: [...hid] };
    }
    function save() {
      capture();
      localStorage.setItem(KEY, JSON.stringify(L));
      if (opt.layoutUrl) fetch(opt.layoutUrl + (opt.layoutUrl.includes("?") ? "&" : "?") + "page=" + encodeURIComponent(page),
        { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(L) }).catch(() => {});
      drawToggles();
      listeners.forEach(f => { try { f(L); } catch (e) {} });
    }

    function dress(p) {
      if (p.dataset.pnReady) return;
      p.dataset.pnReady = "1";
      p.classList.add("pn");
      const bd = document.createElement("div");
      bd.className = "pn-bd";
      while (p.firstChild) bd.appendChild(p.firstChild);
      const hd = document.createElement("div");
      hd.className = "pn-hd";
      hd.innerHTML = '<span class="pn-grip" aria-hidden="true">⋮⋮</span><span class="pn-t">' + esc(p.dataset.title || p.dataset.panel) +
        '</span><span class="pn-n"></span><button type="button" class="pn-b pn-max" title="Fill the page (again: back)">⤢</button>' +
        '<button type="button" class="pn-b pn-fold" title="Collapse / expand" aria-expanded="true">›</button>';
      p.appendChild(hd); p.appendChild(bd);
      hd.querySelector(".pn-fold").addEventListener("click", e => { e.stopPropagation(); fold(p.dataset.panel, !p.classList.contains("pn-folded")); });
      hd.querySelector(".pn-max").addEventListener("click", e => { e.stopPropagation(); max(maxed === p.dataset.panel ? null : p.dataset.panel); });
      hd.addEventListener("dblclick", e => { if (e.target.closest(".pn-b")) return; max(maxed === p.dataset.panel ? null : p.dataset.panel); });
      hd.addEventListener("pointerdown", e => startDrag(e, p));
    }
    function setCount(p) { const n = p.querySelector(":scope > .pn-hd .pn-n"); if (n) n.textContent = p.dataset.count || ""; }

    function apply() {
      const ps = panels();
      ps.forEach(dress); ps.forEach(setCount);
      // order: saved ids in saved order; new panels stay before them (a new panel shows up on top, where it is seen)
      const cols = new Map();
      for (const c of root.querySelectorAll("[data-panel-col]")) cols.set(colName(c), c);
      for (const p of ps) if (!cols.has(colName(colOf(p)))) cols.set(colName(colOf(p)), colOf(p));
      for (const [name, c] of cols) for (const id of L.cols[name] || []) { const p = byId(id); if (p) c.appendChild(p); }
      for (const p of ps) {
        p.classList.toggle("pn-folded", L.folded.includes(p.dataset.panel));
        p.classList.toggle("pn-hidden", L.hidden.includes(p.dataset.panel));
        const f = p.querySelector(":scope > .pn-hd .pn-fold"); if (f) f.setAttribute("aria-expanded", String(!p.classList.contains("pn-folded")));
      }
      paintMax();
      drawToggles();
      api_clearX();
      find();
    }

    // ---- the search field (Marko, 25.12.2026, boot/rules/search-field-everywhere.md). It only adds classes of its own
    // (pn-found, pn-miss): the folds, the hidden panels and the order are never touched, so an empty field is the page as it was.
    const plain = t => String(t || "").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/đ/g, "d");
    let none = null;
    function find() {
      if (!opt.search) return;
      const words = plain(opt.search.value).split(/\s+/).filter(Boolean), sel = opt.items || "[data-find]";
      const holds = t => { t = plain(t); return words.every(w => t.includes(w)); };
      document.documentElement.classList.toggle("pn-searching", !!words.length);
      let hits = 0;
      for (const p of panels()) {
        const items = [...p.querySelectorAll(sel)], title = !!words.length && holds(p.dataset.title || p.dataset.panel);
        let n = 0;
        for (const i of items) {
          const ok = !words.length || title || holds(i.textContent + " " + (i.title || "") + " " + (i.dataset.find || ""));
          i.classList.toggle("pn-miss", !ok); if (ok) n++;
        }
        if (!items.length && words.length && (title || holds(p.textContent))) n = 1;
        p.classList.toggle("pn-found", !!words.length && n > 0);
        hits += n;
      }
      if (!none) {
        none = document.createElement("p"); none.className = "pn-none"; none.setAttribute("role", "status");
        const first = root.querySelector("[data-panel-col]"), grid = first && first.parentElement;
        if (grid) grid.parentElement.insertBefore(none, grid);
      }
      none.textContent = words.length && !hits ? "nothing found" : "";
    }
    if (opt.search) {
      opt.search.addEventListener("input", () => { if (maxed) max(null); find(); });
      opt.search.addEventListener("keydown", e => { if (e.key === "Escape" && opt.search.value) { e.stopPropagation(); opt.search.value = ""; opt.search.dispatchEvent(new Event("input", { bubbles: true })); } });
    }

    function fold(id, on) { const p = byId(id); if (!p) return; p.classList.toggle("pn-folded", !!on); p.querySelector(".pn-fold").setAttribute("aria-expanded", String(!on)); save(); }
    function show(id, on) { const p = byId(id); if (!p) return; p.classList.toggle("pn-hidden", !on); if (!on && maxed === id) maxed = null; paintMax(); save(); }
    function max(id) { maxed = id && byId(id) ? id : null; paintMax(); }
    function paintMax() {
      document.documentElement.classList.toggle("pn-has-max", !!maxed);
      for (const p of panels()) p.classList.toggle("pn-max-on", p.dataset.panel === maxed);
    }

    // ---- drag by the title bar: pointer events (work the same in a browser and in a WKWebView), a copper drop line
    let mark = null;
    function startDrag(e, p) {
      if (e.button !== 0 || e.target.closest(".pn-b") || maxed) return;
      const x0 = e.clientX, y0 = e.clientY; let on = false, target = null;
      const move = ev => {
        if (!on) {
          if (Math.abs(ev.clientX - x0) + Math.abs(ev.clientY - y0) < 5) return;
          on = true; dragging = p; p.classList.add("pn-dragging"); document.documentElement.classList.add("pn-moving");
          mark = document.createElement("div"); mark.className = "pn-mark";
        }
        ev.preventDefault();
        target = dropAt(ev.clientX, ev.clientY, p);
        if (target) { target.col.insertBefore(mark, target.before); }
      };
      const up = () => {
        removeEventListener("pointermove", move); removeEventListener("pointerup", up); removeEventListener("pointercancel", up);
        if (!on) return;
        if (target && mark.parentNode) mark.parentNode.insertBefore(p, mark);
        mark.remove(); mark = null;
        p.classList.remove("pn-dragging"); document.documentElement.classList.remove("pn-moving");
        dragging = null; save();
      };
      addEventListener("pointermove", move); addEventListener("pointerup", up); addEventListener("pointercancel", up);
    }
    function dropAt(x, y, self) {
      // the column under the pointer (or the nearest one), then the first visible panel whose middle is below y
      const cols = [...new Set([...root.querySelectorAll("[data-panel-col]")].concat(panels().map(colOf)))];
      let best = null, bd = Infinity;
      for (const c of cols) {
        const r = c.getBoundingClientRect();
        const dx = x < r.left ? r.left - x : x > r.right ? x - r.right : 0, dy = y < r.top ? r.top - y : y > r.bottom ? y - r.bottom : 0;
        const d = dx * 4 + dy; if (d < bd) { bd = d; best = c; }
      }
      if (!best) return null;
      const kids = [...best.children].filter(k => k.matches("[data-panel]") && k !== self && !k.classList.contains("pn-hidden"));
      for (const k of kids) { const r = k.getBoundingClientRect(); if (y < r.top + r.height / 2) return { col: best, before: k }; }
      return { col: best, before: null };
    }

    // ---- show / hide boxes (top left, panel-toggles-standard) and the small menu
    function drawToggles() {
      if (!opt.toggles) return;
      const ps = panels();
      opt.toggles.classList.add("pn-toggles");
      opt.toggles.innerHTML = ps.map(p => '<button type="button" class="pn-tg' + (p.classList.contains("pn-hidden") ? "" : " on") +
        '" data-pn-tg="' + esc(p.dataset.panel) + '" title="Show / hide ' + esc(p.dataset.title || p.dataset.panel) + '">' +
        esc(p.dataset.title || p.dataset.panel) + "</button>").join("");
    }
    if (opt.toggles) opt.toggles.addEventListener("click", e => {
      const b = e.target.closest("[data-pn-tg]"); if (!b) return; const p = byId(b.dataset.pnTg); if (p) show(p.dataset.panel, p.classList.contains("pn-hidden"));
    });
    if (opt.menu) {
      opt.menu.classList.add("pn-menu");
      opt.menu.innerHTML = '<button type="button" class="pn-b pn-menu-b" title="Panels">⋯</button><div class="pn-menu-l">' +
        '<button type="button" data-pn-a="expand">Expand all</button><button type="button" data-pn-a="collapse">Collapse all</button>' +
        '<button type="button" data-pn-a="showall">Show all panels</button><button type="button" data-pn-a="reset">Reset layout</button></div>';
      opt.menu.addEventListener("click", e => {
        if (e.target.closest(".pn-menu-b")) { opt.menu.classList.toggle("open"); return; }
        const a = e.target.closest("[data-pn-a]"); if (!a) return; opt.menu.classList.remove("open");
        const k = a.dataset.pnA;
        if (k === "reset") return reset();
        for (const p of panels()) {
          if (k === "expand") p.classList.remove("pn-folded"); if (k === "collapse") p.classList.add("pn-folded"); if (k === "showall") p.classList.remove("pn-hidden");
        }
        apply_folds(); save();
      });
      document.addEventListener("click", e => { if (!opt.menu.contains(e.target)) opt.menu.classList.remove("open"); });
    }
    function apply_folds() { for (const p of panels()) { const f = p.querySelector(".pn-fold"); if (f) f.setAttribute("aria-expanded", String(!p.classList.contains("pn-folded"))); } }
    document.addEventListener("keydown", e => { if (e.key === "Escape" && maxed) max(null); });

    function reset() {
      L = norm(null); localStorage.removeItem(KEY); maxed = null;
      if (opt.layoutUrl) fetch(opt.layoutUrl + (opt.layoutUrl.includes("?") ? "&" : "?") + "page=" + encodeURIComponent(page),
        { method: "POST", headers: { "Content-Type": "application/json" }, body: "{}" }).catch(() => {});
      for (const p of panels()) p.classList.remove("pn-folded", "pn-hidden");
      if (opt.onReset) opt.onReset(); else location.reload();
    }

    const api = {
      apply, reset, fold, show, max, find,
      busy: () => !!dragging,
      state: () => JSON.parse(JSON.stringify(L)),
      onChange: f => listeners.push(f),
      ready: Promise.resolve(),
    };
    if (opt.layoutUrl) {
      api.ready = fetch(opt.layoutUrl + (opt.layoutUrl.includes("?") ? "&" : "?") + "page=" + encodeURIComponent(page), { cache: "no-store" })
        .then(r => r.json()).then(s => { if (s && (s.cols || s.folded || s.hidden)) { L = norm(s); localStorage.setItem(KEY, JSON.stringify(L)); apply(); } })
        .catch(() => {});
    }
    apply();
    return api;
  }
  // ---- "Quit app": the one shared button of every app's settings page (Marko, 23.12.2026: "shound have quit in its setting
  // to close app completly"). The label and the states live here; how to close completely is the app's run(), which returns
  // false (or throws) when it could not, so the button comes back.
  function quitApp(host, opt) {
    const b = document.createElement("button");
    b.type = "button"; b.className = (opt && opt.className) || "pn-quit"; b.dataset.pnQuit = "1";
    b.textContent = "Quit app"; b.title = "Close the app completely";
    b.addEventListener("click", async () => {
      b.disabled = true;
      let ok = false;
      try { ok = (await opt.run()) !== false; } catch (e) {}
      if (ok) b.textContent = "Closed"; else b.disabled = false;
    });
    host.appendChild(b);
    return b;
  }
  return { init, quitApp };
})();
