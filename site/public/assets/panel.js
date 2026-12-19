/* The Stash panel, working in the page the way it works in the app: search on top, exact matches then near ones,
   the same keys. What it holds is what this page has handed to the hamster, plus a few old copies. It lives in this
   tab's memory only and is gone when the tab closes. */
"use strict";
(() => {
  const esc = s => s.replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  const MIN = 60e3, now = Date.now();
  let id = 0;
  const items = [
    ["hello@example.com", 300, true], ["npm run build && npm run preview", 2], ["Meeting moved to Thursday, 4 pm. Same room.", 5], ["https://github.com/kalki-kgp/stash/releases", 9],
    ["func reload() { rows = store.rows(matching: query, limit: pageSize) }", 14], ["#7C5CFF", 20], ["Image 1024×768", 30, false, "image"], ["The quick brown fox jumps over the lazy dog", 64],
  ].map(([text, m, pin = false, kind = "text"]) => ({ id: ++id, text, t: now - m * MIN, pin, kind, seed: true }));

  /* Exact text first, then the same letters in order, close together. Returns the matched character indexes, or null. */
  function exact(text, q) { const i = text.indexOf(q); return i < 0 ? null : Array.from(q, (_, k) => i + k); }
  function near(text, q) {
    let best = null;
    for (let s = text.indexOf(q[0]); s >= 0; s = text.indexOf(q[0], s + 1)) {
      const hit = [s]; let p = s;
      for (let k = 1; k < q.length; k++) { p = text.indexOf(q[k], p + 1); if (p < 0) break; hit.push(p); }
      if (hit.length < q.length) break;
      const span = p - s + 1;
      if (span <= q.length * 2 + 2 && (!best || span < best.span)) best = { span, hit };
    }
    return best && best.hit;
  }
  function search(list, query, get = x => x.low ??= x.text.toLowerCase()) {
    const q = query.trim().toLowerCase(); if (!q) return list.map(item => ({ item, hit: [] }));
    const a = [], b = [];
    for (const item of list) {
      const text = get(item); let hit = exact(text, q);
      if (hit) a.push({ item, hit }); else if (q.length > 1 && (hit = near(text, q))) b.push({ item, hit });
    }
    return a.concat(b);
  }

  const rel = new Intl.RelativeTimeFormat("en", { numeric: "auto" });
  const ago = t => { const s = Math.round((t - Date.now()) / 1000); return s > -60 ? (s > -10 ? "just now" : rel.format(s, "second")) : s > -3600 ? rel.format(Math.round(s / 60), "minute") : rel.format(Math.round(s / 3600), "hour"); };

  const el = document.getElementById("panel"), kept = document.getElementById("kept"), live = document.getElementById("live");
  el.innerHTML = `<label class="field"><svg viewBox="0 0 16 16" aria-hidden="true"><circle cx="7" cy="7" r="4.6"/><path d="m10.5 10.5 3.4 3.4"/></svg><span class="vh">Search your copies</span><input type="text" placeholder="Search" role="combobox" aria-expanded="true" aria-controls="rows" autocomplete="off" autocapitalize="off" spellcheck="false"></label>
    <ul class="rows" id="rows" role="listbox" aria-label="Copies"></ul>
    <div class="foot"><button type="button" data-clear>Clear</button><p>↩ copy, ⌥↩ paste<br>⌥P pin, ⌥⌫ delete</p><button type="button" data-close>Close</button></div>`;
  const input = el.querySelector("input"), rows = el.querySelector(".rows"), clear = el.querySelector("[data-clear]");
  let sel = 0, shown = [], from = null, editable = null, caret = null;

  const order = () => [...items].sort((a, b) => b.pin - a.pin || b.t - a.t);
  const tile = i => i.kind === "image" ? `<span class="tile"><svg viewBox="0 0 94 64" preserveAspectRatio="xMidYMid slice"><use href="#pic" width="94" height="64"/></svg></span>`
    : /^#[0-9a-f]{6}$/i.test(i.text) ? `<span class="tile" style="background:${i.text}"></span>` : `<span class="tile">${/^https?:|\w\.\w+\//.test(i.text) ? "↗" : /@/.test(i.text) ? "@" : /[{};&$]|^npm|^brew/.test(i.text) ? "›_" : "T"}</span>`;
  const marked = (text, hit) => { const h = new Set(hit); return Array.from(text.slice(0, 220), (c, i) => h.has(i) ? `<mark>${esc(c)}</mark>` : esc(c)).join(""); };

  function draw() {
    shown = search(order(), input.value); sel = Math.max(0, Math.min(sel, shown.length - 1));
    rows.innerHTML = shown.length ? shown.map(({ item, hit }, i) => `<li class="row" role="option" id="row-${i}" data-i="${i}" aria-selected="${i === sel}">${tile(item)}<span class="txt"><b>${marked(item.text, hit)}</b><small>${ago(item.t)}</small></span>${item.pin ? `<svg class="pin" viewBox="0 0 12 16" role="img" aria-label="Pinned"><path d="M3 0h6v1.5L8 2.5V7l3 2.5V11H7v4l-1 1-1-1v-4H1V9.5L4 7V2.5L3 1.5Z"/></svg>` : ""}${i < 9 ? `<span class="n">⌘${i + 1}</span>` : ""}</li>`).join("")
      : `<li class="none">${input.value ? "No matches" : "Copy something and it shows up here."}</li>`;
    input.setAttribute("aria-activedescendant", shown.length ? "row-" + sel : "");
  }
  function pickRow(i) {
    sel = i; for (const r of rows.children) r.setAttribute("aria-selected", r.dataset.i == i);
    input.setAttribute("aria-activedescendant", "row-" + i); rows.children[i]?.scrollIntoView({ block: "nearest" });
  }
  function badge() { const n = items.filter(i => !i.seed).length; kept.hidden = !n; kept.textContent = n; }

  const Stash = window.Stash = {
    items, search, ago, onPaste: null, onCopy: null, onOpen: null,
    add(text, kind = "text", more = {}) {
      const old = items.findIndex(i => i.text === text); const pin = old >= 0 && items[old].pin;
      if (old >= 0) items.splice(old, 1);
      const item = { id: ++id, text, kind, t: Date.now(), pin, ...more }; items.push(item); badge(); if (!el.hidden) draw();
      live.textContent = `Stash kept ${text.slice(0, 60)}`; return item;
    },
    open() {
      if (!el.hidden) return; from = document.activeElement;
      const s = getSelection(); editable = from?.isContentEditable || /^(INPUT|TEXTAREA)$/.test(from?.tagName) ? from : null;
      caret = from?.isContentEditable && s.rangeCount ? s.getRangeAt(0).cloneRange() : null;
      el.hidden = false; input.value = ""; sel = 0; draw(); rows.scrollTop = 0; input.focus(); Stash.onOpen?.(true);
    },
    close(back = true) { if (el.hidden) return; el.hidden = true; Stash.onOpen?.(false); if (back) (from && from !== document.body ? from : document.querySelector("[data-open-panel]")).focus({ preventScroll: true }); },
    get isOpen() { return !el.hidden; },
  };
  function choose(i, how) {
    const item = shown[i]?.item; if (!item) return; item.t = Date.now(); Stash.close();
    navigator.clipboard?.writeText(item.text).catch(() => {});
    if (how === "copy") { live.textContent = "Copied"; Stash.onCopy?.(item); } else Stash.onPaste?.(item, { plain: how === "plain", editable, caret });
  }
  const how = e => e.altKey ? (e.shiftKey ? "plain" : "paste") : "copy";

  input.addEventListener("input", () => { sel = 0; draw(); });
  rows.addEventListener("pointermove", e => { const r = e.target.closest(".row"); if (r && r.dataset.i != sel) { sel = +r.dataset.i; for (const x of rows.children) x.setAttribute("aria-selected", x === r); } });
  rows.addEventListener("click", e => { const r = e.target.closest(".row"); if (r) choose(+r.dataset.i, how(e)); });
  el.querySelector("[data-close]").addEventListener("click", () => Stash.close());
  let sure = 0;
  clear.addEventListener("click", () => {
    if (!sure) { clear.textContent = "Clear unpinned?"; sure = setTimeout(() => { sure = 0; clear.textContent = "Clear"; }, 3000); return; }
    clearTimeout(sure); sure = 0; clear.textContent = "Clear"; for (let i = items.length; i--;) if (!items[i].pin) items.splice(i, 1); badge(); draw(); input.focus();
  });
  el.addEventListener("keydown", e => {
    const n = shown.length, d = /^Digit([1-9])$/.exec(e.code);
    if (e.key === "Escape") Stash.close();
    else if (e.key === "ArrowDown" && n) pickRow((sel + 1) % n); else if (e.key === "ArrowUp" && n) pickRow((sel - 1 + n) % n);
    else if (e.key === "Enter" && e.target === input) choose(sel, how(e));
    else if (d && (e.metaKey || e.altKey || e.ctrlKey)) choose(d[1] - 1, how(e));
    else if (e.altKey && e.code === "KeyP" && n) { const it = shown[sel].item; it.pin = !it.pin; draw(); const i = shown.findIndex(x => x.item === it); pickRow(i); }
    else if (e.altKey && e.key === "Backspace" && n) { items.splice(items.indexOf(shown[sel].item), 1); badge(); draw(); }
    else if (e.key === "Tab") { const f = [input, clear, el.querySelector("[data-close]")], i = f.indexOf(document.activeElement); f[(i + (e.shiftKey ? 2 : 1)) % 3].focus(); }
    else return;
    e.preventDefault();
  });
  document.addEventListener("pointerdown", e => { if (!el.hidden && !el.contains(e.target) && !e.target.closest("[data-open-panel]")) Stash.close(false); });
  document.addEventListener("keydown", e => {
    if (e.code === "KeyC" && e.shiftKey && (e.metaKey || e.ctrlKey)) { e.preventDefault(); Stash.isOpen ? Stash.close() : Stash.open(); }
  }, true);
  for (const b of document.querySelectorAll("[data-open-panel]")) b.addEventListener("click", () => Stash.isOpen ? Stash.close() : Stash.open());
})();
