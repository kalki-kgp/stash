/* The burrow. Draws the rock, caves and tunnels around the page's own text, moves the hamster through them as you
   scroll, and wires each room's toy to the same Stash (panel.js). Nothing runs while nothing moves. */
"use strict";
(() => {
  const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v)), wait = ms => new Promise(r => setTimeout(r, ms));
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");
  const world = $("#world"), air = $("#air"), Stash = window.Stash;
  const ham = new window.Hamster($("#ham"), $("#pet"));
  const seeded = n => { let a = n * 7919 + 13; return () => (a = (a * 16807) % 2147483647) / 2147483647; };

  /* ---------- the rock ---------- */
  const STRATA = { top: ["loam", "l-loam"], cheeks: ["loam", "l-loam"], search: ["clay", "l-clay"], paste: ["sand", "l-sand"], pictures: ["lime", "l-lime"],
    private: ["marl", "l-marl"], weight: ["shale", "l-shale"], install: ["peat", "l-peat"], hand: ["deep-6", "l-granite"] };
  const DEEP = ["l-pebble", "l-shale", "l-loam", "l-marl", "l-pebble"];
  const areas = $$(".room, .band");
  let W = 0, G = null, path = [], total = 0, stops = new Map(), small = false;

  const box = el => { const r = el.getBoundingClientRect(), w = world.getBoundingClientRect(); return { x: r.left - w.left, y: r.top - w.top, w: r.width, h: r.height, r: r.right - w.left, b: r.bottom - w.top }; };
  function smoothPath(p) {   // a closed Catmull-Rom curve through the points
    let d = `M${p[0][0].toFixed(1)} ${p[0][1].toFixed(1)}`;
    for (let i = 0, n = p.length; i < n; i++) {
      const a = p[(i - 1 + n) % n], b = p[i], c = p[(i + 1) % n], e = p[(i + 2) % n];
      d += `C${(b[0] + (c[0] - a[0]) / 6).toFixed(1)} ${(b[1] + (c[1] - a[1]) / 6).toFixed(1)} ${(c[0] - (e[0] - b[0]) / 6).toFixed(1)} ${(c[1] - (e[1] - b[1]) / 6).toFixed(1)} ${c[0].toFixed(1)} ${c[1].toFixed(1)}`;
    }
    return d + "Z";
  }
  function cavePath(x, y, w, h, seed) {   // dug by paw: a lumpy roof and sides, a flat floor
    const rnd = seeded(seed), lump = small ? 7 : 15, rad = small ? 38 : 78, pts = [];
    const n = Math.max(4, Math.round(w / 130)), m = Math.max(3, Math.round(h / 150));
    for (let i = 0; i <= n; i++) pts.push([x + rad + (w - 2 * rad) * i / n, y + (rnd() - .5) * 2 * lump]);
    pts.push([x + w - rad * .25, y + rad * .3]);
    for (let i = 0; i < m; i++) pts.push([x + w + (rnd() - .5) * 2 * lump - lump * .5, y + rad + (h - rad - 60) * i / (m - 1)]);
    pts.push([x + w - 10, y + h - 22]); pts.push([x + w - 44, y + h]);
    for (let i = 1; i < 6; i++) pts.push([x + w - 44 - (w - 88) * i / 6, y + h]);
    pts.push([x + 44, y + h]); pts.push([x + 10, y + h - 22]);
    for (let i = m - 1; i >= 0; i--) pts.push([x + (rnd() - .5) * 2 * lump + lump * .5, y + rad + (h - rad - 60) * i / (m - 1)]);
    pts.push([x + rad * .25, y + rad * .3]);
    return smoothPath(pts);
  }
  const bez = (a, b, k) => [a, [a[0], a[1] + k], [b[0], b[1] - k], b];
  const bezD = ([a, b, c, d]) => `M${a}C${b} ${c} ${d}`;
  const bezAt = ([a, b, c, d], t) => { const u = 1 - t; return [0, 1].map(i => u * u * u * a[i] + 3 * u * u * t * b[i] + 3 * u * t * t * c[i] + t * t * t * d[i]); };

  function ground(x) {   // the grass line, in the first section's own pixels
    const mx = G.mx, w = small ? 130 : clamp(W * .15, 190, 290), hi = small ? 56 : 92;
    return G.base - hi * Math.exp(-(((x - mx) / w) ** 2)) + 9 * Math.sin(x / 170 + 1) + 4 * Math.sin(x / 61);
  }
  const line = (f, a, b, step = 16) => { let d = `M${a} ${f(a).toFixed(1)}`; for (let x = a + step; x < b + step; x += step) d += `L${Math.min(x, b)} ${f(Math.min(x, b)).toFixed(1)}`; return d; };

  function drawSurface(sec, svg, H) {
    const b = box(sec), rnd = seeded(5); small = W <= 820;
    const usable = W - (W >= 1000 ? 136 : 0);
    G = { base: H * (small ? .86 : .83), mx: usable * (small ? .56 : .7) };
    // the app's own icon as the mountain behind the hill: a clipboard, with two older sheets behind it
    const mw = small ? 150 : clamp(Math.min(usable * .28, H * .44), 270, 520), mh = mw * 1.28, cx = small ? usable * .8 : usable * .83, cy = G.base + (small ? 46 : 56);
    const sheet = (rot, fill, dx, extra = "") => `<g transform="translate(${cx + dx} ${cy}) rotate(${rot})"><rect x="${-mw / 2}" y="${-mh}" width="${mw}" height="${mh + 80}" rx="${mw * .13}" fill="var(--${fill})"/>${extra}</g>`;
    const bar = (y, w) => `<rect x="${-mw * .34}" y="${-mh + mh * y}" width="${mw * w}" height="${mw * .075}" rx="${mw * .0375}" fill="var(--board-violet)" opacity=".45"/>`;
    const clip = `<path d="M${-mw * .27} ${-mh + mw * .17}v${-mw * .12}a${mw * .06} ${mw * .06} 0 0 1 ${mw * .06} ${-mw * .06}h${mw * .09}a${mw * .12} ${mw * .12} 0 0 1 ${mw * .24} 0h${mw * .09}a${mw * .06} ${mw * .06} 0 0 1 ${mw * .06} ${mw * .06}v${mw * .12}a${mw * .05} ${mw * .05} 0 0 1 ${-mw * .05} ${mw * .05}h${-mw * .44}a${mw * .05} ${mw * .05} 0 0 1 ${-mw * .05} ${-mw * .05}Z" fill="var(--board-blue)"/><circle cx="0" cy="${-mh - mw * .02}" r="${mw * .042}" fill="var(--sky)"/>`;
    // clouds are lines of text
    const cloud = (x, y, k, ws) => `<g fill="var(--cloud)">${ws.map(([dx, w], i) => `<rect x="${x + dx * k}" y="${y + i * 25 * k}" width="${w * k}" height="${17 * k}" rx="${8.5 * k}"/>`).join("")}</g>`;
    let grass = "";
    for (let i = 0, n = Math.round(W / 17); i < n; i++) {   // the grass is text cursors
      const x = (i + rnd() * .8) * 17, h = 9 + rnd() * 13, y = ground(x) + 3, w = 2.6, t = 4.2;
      if (Math.abs(x - G.mx) < (small ? 50 : 84)) continue;
      grass += `<path class="caret${rnd() < .1 ? " blinks" : ""}" style="animation-delay:${(-rnd() * 1.1).toFixed(2)}s" d="M${(x - w / 2).toFixed(1)} ${y.toFixed(1)}v${-h.toFixed(1)}h${-(t - w) / 2 - 1}v-2.4h${t + 2}v2.4h${-(t - w) / 2 - 1}v${h.toFixed(1)}Z"/>`;
    }
    const soil = line(ground, 0, W) + `V${H + 60}H0Z`;
    svg.innerHTML = (small ? "" : cloud(usable * .58, H * .13, 1, [[0, 150], [22, 210], [0, 96]]))
      + sheet(-17, "board-violet", -mw * .28) + sheet(-8, "board-blue", -mw * .14) + sheet(5, "paper", 0, bar(.24, .66) + bar(.4, .5) + bar(.56, .26) + clip)
      + `<path d="${soil}" fill="var(--loam)"/><path d="${soil}" fill="url(#l-loam)" opacity=".2" style="color:var(--bore)"/>`
      + `<path d="${line(ground, 0, W)}${line(x => ground(x) + 20 + 7 * Math.sin(x / 23) + 4 * Math.sin(x / 9), 0, W).replace(/^M/, "L").split("L").filter(Boolean).reverse().map(p => "L" + p).join("")}Z" fill="var(--turf)"/>` + grass;
    const mx = G.mx, my = ground(mx), hw = small ? 43 : 82 * ham.size;
    svg.innerHTML += `<ellipse cx="${mx}" cy="${my + 8}" rx="${hw}" ry="${hw * .3}" fill="var(--bore)"/>`;
    $("#lip").innerHTML = `<path d="M${mx - hw - 12} ${ground(mx - hw - 12)}Q${mx - hw} ${my + 8} ${mx - hw * .8} ${my + 14}Q${mx} ${my + hw * .5} ${mx + hw * .8} ${my + 14}Q${mx + hw} ${my + 8} ${mx + hw + 12} ${ground(mx + hw + 12)}Q${mx + hw} ${my + hw * .9} ${mx} ${my + hw * .95}Q${mx - hw} ${my + hw * .9} ${mx - hw - 12} ${ground(mx - hw - 12)}Z" fill="var(--turf)"/>`
      + [-.72, -.5, -.2, .12, .4, .66].map((k, i) => `<path class="caret" d="M${mx + hw * k - 1.3} ${my + 19 + (1 - k * k) * hw * .2}v-${11 + i % 3 * 4}h-2v-2.4h6.6v2.4h-2v${11 + i % 3 * 4}Z"/>`).join("");
    for (const t of $$(".thing")) {
      const f = +(small ? t.dataset.xm : t.dataset.x); if (!f && small) continue;
      const x = usable * f, w = t.offsetWidth; t.style.left = clamp(x - w / 2, 8, usable - w - 8) + "px"; t.style.top = ground(x) - t.offsetHeight + 8 + "px";
    }
    return { hole: [mx, b.y + my + 12], sit: b.y + my + (small ? 34 : 61 * ham.size) };
  }

  function layout() {
    W = world.clientWidth; small = W <= 820; ham.size = ham.sizeTo = bigness();
    const nodes = []; stops = new Map(); let out = null, fromFloor = true, band = 0;
    const floorRun = (x0, x1, y) => { nodes.push([x0, y, 0], [x1, y, 0]); };
    for (const sec of areas) {
      const svg = $(".rock", sec), b = box(sec), seed = areas.indexOf(sec) + 3;
      svg.setAttribute("width", W); svg.setAttribute("height", b.h); svg.setAttribute("viewBox", `0 0 ${W} ${b.h}`);
      if (sec.id === "top") {
        const s = drawSurface(sec, svg, b.h);
        nodes.push([s.hole[0], s.sit, 1]); stops.set(sec, 0); out = [s.hole[0], s.hole[1]]; continue;
      }
      const isBand = sec.classList.contains("band"), [name, pat] = isBand ? ["deep-" + (++band), DEEP[band - 1]] : STRATA[sec.id];
      const amp = small ? 8 : 16, top = x => amp * Math.sin(x / 210 + seed * 2.3) + amp * .5 * Math.sin(x / 83 + seed);
      const rock = line(top, 0, W, 24) + `V${b.h + 40}H0Z`, rnd = seeded(seed);
      let d = `<path d="${rock}" fill="var(--${name})"/><path d="${rock}" fill="url(#${pat})" opacity="${isBand ? .16 : .22}" style="color:${/sand|lime|clay/.test(name) ? "var(--ink)" : "var(--bore)"}"/>`;
      const bore = small ? 50 : 84, hole = p => `<path d="${bezD(p)}" fill="none" stroke="var(--bore)" stroke-width="${bore}"/>`;
      const mouth = fromFloor ? `<ellipse cx="${out[0]}" cy="${out[1] - b.y - 6}" rx="${bore / 2 + 7}" ry="${small ? 7 : 10}" fill="var(--bore)"/>` : `<circle cx="${out[0]}" cy="${out[1] - b.y}" r="${bore / 2}" fill="var(--bore)"/>`;
      d += mouth;
      const local = p => p.map(([x, y]) => [x, y - b.y]);
      const dig = (a, z) => { const k = clamp((z[1] - a[1]) * .5, 60, 340), p = bez(a, z, k); for (let i = 0; i <= 26; i++) nodes.push([...bezAt(p, i / 26), 1]); return hole(local(p)); };
      if (isBand) {
        const x = sec.dataset.side === "left" ? W - (W >= 1000 ? 136 : 0) - (small ? 34 : clamp(W * .2, 120, 300)) : small ? 34 : clamp(W * .16, 90, 240);
        const to = [x, b.y + b.h * (small ? .68 : .5)]; d += dig(out, to); out = to; fromFloor = false; stops.set(sec, null);
      } else {
        const c = box($(".cave", sec)), side = sec.dataset.scene, s = box($(".spot", sec)), y = c.b - 14;
        const inX = side !== "right" ? c.x + (small ? 60 : 120) : c.r - (small ? 60 : 120);
        d += dig(out, [inX, c.y + 26]);
        d += `<path d="${cavePath(c.x, c.y - b.y, c.w, c.h, seed)}" fill="var(--in)"/>`;
        d += `<path d="M${c.x + 30} ${y - b.y + 2}H${c.r - 30}Q${c.r - 12} ${y - b.y + 4} ${c.r - 34} ${c.b - b.y}H${c.x + 34}Q${c.x + 12} ${y - b.y + 4} ${c.x + 30} ${y - b.y + 2}Z" fill="var(--on)" opacity=".16"/>`;
        // the root he climbs down, and a few stubs beside it
        d += `<g fill="none" stroke="var(--bore)" stroke-linecap="round" opacity=".55"><path stroke-width="5" d="M${inX} ${c.y - b.y + 10}q12 ${small ? 12 : c.h * .07} 0 ${small ? 24 : c.h * .14}t0 ${small ? 16 : c.h * .14}"/>${[0, 1, 2].map(() => { const x = c.x + c.w * (.12 + rnd() * .76); return `<path stroke-width="4" d="M${x.toFixed(0)} ${c.y - b.y + 4}q${(rnd() * 20 - 10).toFixed(0)} 16 ${(rnd() * 12 - 6).toFixed(0)} ${(24 + rnd() * 34).toFixed(0)}"/>`; }).join("")}</g>`;
        nodes.push([inX, c.y + 60, 1], [inX, y - 50, 1], [inX, y, 1]);
        floorRun(inX, s.x, y); stops.set(sec, nodes.length - 1);
        const next = areas[areas.indexOf(sec) + 1];
        if (next) {
          const nside = next.dataset.scene, nb = $(".cave", next);
          let ex = nb ? (nside !== "right" ? c.x + (small ? 66 : 150) : c.r - (small ? 66 : 190)) : c.r - (small ? 66 : 150);
          if (Math.abs(ex - s.x) < 60) ex += ex > W / 2 ? -110 : 110;
          floorRun(s.x, ex, y); nodes.push([ex, y + 20, 1]); out = [ex, y + 10]; fromFloor = true;
        }
      }
      svg.innerHTML = d;
    }
    // the route as one line, measured along its length
    path = []; total = 0;
    nodes.forEach(([x, y, c], i) => { if (i) total += Math.hypot(x - nodes[i - 1][0], y - nodes[i - 1][1]); path.push({ x, y, c, s: total }); });
    for (const [sec, i] of stops) stops.set(sec, i == null ? null : path[i].s);
    for (const f of fits) f();
  }
  const fits = [];
  const BURIED = { cheeks: ["b-key", "⌘", "a lost Command key", .2], search: ["b-disk", "Disk 2 of 7", "a floppy disk", .42], paste: ["b-seed", "sunflower seed", "a sunflower seed", .62],
    pictures: ["b-worm", "a worm", "a worm", .36], private: ["b-cursor", "I", "a text cursor", .6], weight: ["b-sock", "the other sock", "a sock", .5], install: ["b-bone", "Ctrl+C, Windows 3.1", "a very old key", .64] };
  for (const [id, [sym, text, name]] of Object.entries(BURIED)) {
    const b = document.createElement("button"); b.type = "button"; b.className = "buried"; b.setAttribute("aria-label", "Dig up " + name); b.dataset.copy = text;
    b.innerHTML = `<svg viewBox="0 0 80 60" aria-hidden="true"><use href="#${sym}"/></svg>`; $("#" + id).append(b);
  }
  fits.push(() => { for (const [id, v] of Object.entries(BURIED)) $(`#${id} > .buried`).style.left = (W - (W >= 1000 ? 136 : 0)) * v[3] + "px"; });
  const at = s => {
    let a = 0, b = path.length - 1; while (b - a > 1) { const m = (a + b) >> 1; path[m].s <= s ? a = m : b = m; }
    const p = path[a], q = path[b], k = q.s > p.s ? clamp((s - p.s) / (q.s - p.s), 0, 1) : 0;
    return { x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k, c: p.c + (q.c - p.c) * k, a: Math.atan2(q.y - p.y, q.x - p.x) };
  };

  /* ---------- where he is ---------- */
  let pos = 0, goal = 0, here = null, room = null, lift = 0, liftTo = 0, side = 0, sideTo = 0, film = false;
  const BIG = { cheeks: 1.5, hand: 1.12, weight: 1, top: .95 }, bigness = () => (small ? .6 : .88 * clamp(W / 1500, 1, 1.22)) * (small ? 1 + ((BIG[room?.id] || 1) - 1) * .5 : BIG[room?.id] || 1);   // he's the show in some rooms
  const lifts = { pictures: () => blockH() };
  function aim() {
    const mid = scrollY + innerHeight * .56; let best = null, bd = 1e9;
    for (const sec of areas) { const b = sec.offsetTop, h = sec.offsetHeight, d = mid < b ? b - mid : mid > b + h ? mid - b - h : 0; if (d < bd) { bd = d; best = sec; } }
    room = best; const s = stops.get(best);
    if (s != null) goal = s;
    else { let g = path[0].s, dd = 1e9; for (const p of path) if (p.c && Math.abs(p.y - mid) < dd) { dd = Math.abs(p.y - mid); g = p.s; } goal = g; }
    years.textContent = $(".year", best)?.textContent || "1975"; gauge(mid); wake();
  }
  const links = $$("#gauge a"), dot = $("#gauge-at"), years = $("span", links[8]);
  function gauge(mid) {
    const marks = links.map(a => $(a.hash)), tops = marks.map(m => m.offsetTop + m.offsetHeight * .5);
    let i = 0; while (i < tops.length - 1 && tops[i + 1] < mid) i++;
    const k = i < tops.length - 1 ? clamp((mid - tops[i]) / (tops[i + 1] - tops[i]), 0, 1) : 0, li = links[0].parentElement.parentElement;
    const step = (li.offsetHeight - links[0].parentElement.offsetHeight) / (links.length - 1);
    dot.style.transform = `translateY(${((i + k) * step).toFixed(1)}px)`;
    const cur = k > .5 ? i + 1 : i; links.forEach((a, j) => j === cur ? a.setAttribute("aria-current", "location") : a.removeAttribute("aria-current"));
  }

  let raf = 0, last = 0;
  function wake() { if (!raf) { last = performance.now(); raf = requestAnimationFrame(tick); } }
  ham.wake = wake;
  function tick(now) {
    const dt = Math.min(.05, (now - last) / 1000 || .016); last = now; raf = 0;
    const gap = goal - pos, far = Math.abs(gap);
    if (far > 1.5) {
      if (reduced.matches) pos = goal;
      else {
        if (far > 3600) pos = goal - Math.sign(gap) * 1300;   // too far to run: he knows a shortcut
        const v = clamp(far * 3, 380, 2700) * dt; pos += Math.sign(gap) * Math.min(v, far);
      }
      if (here) { here.leave?.(); here = null; lift = liftTo = side = sideTo = 0; ham.do("rest", 0); ham.tiltTo = 0; ham.holding = false; ham.n.word.classList.remove("on"); ham.asleep = false; }
      const p = at(pos), back = gap < 0, shaft = p.c > .5, want = back ? p.a + Math.PI : p.a;
      const dir = Math.cos(want); if (!shaft && Math.abs(dir) > .3) ham.flip = dir > 0 ? 1 : -1;
      let da = want - ham.ang; da = Math.atan2(Math.sin(da), Math.cos(da)); ham.ang += da * (ham.mode === "run" ? 1 - Math.exp(-18 * dt) : 1);
      ham.mode = "run"; ham.climb = p.c; ham.x = p.x; ham.y = p.y; ham.pet.hidden = true;
    } else {
      pos = goal; const p = at(pos);
      if (ham.mode === "run" && p.c > .5 && stops.get(room) == null) { ham.x = p.x; ham.y = p.y; ham.climb = 1; ham.phase -= dt * 21; }   // hanging on in a shaft
      else {
        if (ham.mode === "run") { ham.mode = "sit"; ham.squash(3.5); }
        liftTo = lifts[room?.id]?.() || 0; lift += (liftTo - lift) * (1 - Math.exp(-16 * dt)); if (Math.abs(liftTo - lift) < .4) lift = liftTo;
        side += (sideTo - side) * (1 - Math.exp(-9 * dt)); if (Math.abs(sideTo - side) < .5) side = sideTo;
        ham.x = p.x + side; ham.y = p.y - lift; ham.pet.hidden = false;
        if (here !== toys[room.id]) { here = toys[room.id]; if (here) setTimeout(() => here === toys[room.id] && here.enter?.(), 260); }
      }
    }
    ham.step(dt); ham.after?.();
    const bt = bigness(); if (Math.abs(bt - ham.size) > .002) { ham.size += (bt - ham.size) * (1 - Math.exp(-9 * dt)); wake(); }
    const hanging = ham.mode === "run" && far <= 1.5;
    if (!hanging && (far > 1.5 || ham.busy || lift !== liftTo || side !== sideTo || ham.asleep)) wake();
  }
  // he blinks now and then, and looks around when you stop moving
  (function life() { setTimeout(() => { if (!document.hidden && ham.mode === "sit") ham.blinkNow(); life(); }, 2400 + Math.random() * 3200); })();
  let idle = 0;
  function stir() { if (ham.asleep) { ham.asleep = false; ham.hop(260); ham.say("!"); } clearTimeout(idle); idle = setTimeout(() => { if (ham.mode === "sit" && !Stash.isOpen && !film) { ham.asleep = true; ham.say("zzz", 4000); wake(); } }, 40000); }
  addEventListener("pointermove", e => {
    stir(); point.x = e.clientX; point.y = e.clientY;
    if (ham.mode !== "sit" || film) return;
    const w = world.getBoundingClientRect(), dx = e.clientX - (ham.x + w.left), dy = e.clientY - (ham.y + w.top - 120 * ham.size), d = Math.hypot(dx, dy) || 1, k = Math.min(1, d / 160);
    ham.lookTo = [dx / d * k, dy / d * k]; wake();
  }, { passive: true });
  const point = { x: innerWidth / 2, y: innerHeight / 2 };

  /* ---------- things in the air ---------- */
  function slip(text, cls = "") { const s = document.createElement("div"); s.className = "slip " + cls; s.textContent = text; return s; }
  function fly(node, from, to, { ms = 560, up = 130, spin = 16, shrink = .35, grow = 1, ease = "cubic-bezier(.45,.05,.6,1)" } = {}) {
    air.append(node); const w = node.offsetWidth / 2, h = node.offsetHeight / 2;
    if (reduced.matches) { node.remove(); return Promise.resolve(); }
    const top = Math.min(from.y, to.y) - up, mid = { x: (from.x + to.x) / 2, y: top * 2 - (from.y + to.y) / 2 }, frames = [];
    for (let i = 0; i <= 14; i++) { const t = i / 14, u = 1 - t, x = u * u * from.x + 2 * u * t * mid.x + t * t * to.x, y = u * u * from.y + 2 * u * t * mid.y + t * t * to.y; frames.push({ transform: `translate(${x - w}px,${y - h}px) rotate(${spin * t}deg) scale(${grow + (shrink - grow) * t})` }); }
    const a = node.animate(frames, { duration: ms, easing: ease, fill: "both" });
    return Promise.race([a.finished, wait(ms + 60)]).then(() => node.remove(), () => node.remove());
  }
  const centre = r => { const w = world.getBoundingClientRect(); return { x: r.left + r.width / 2 - w.left, y: r.top + r.height / 2 - w.top }; };

  /* He takes a copy of something: the thing itself stays where it is. */
  const MMF = ["mmf", "mm", "mmf!", "mhm", "mmmf"]; let held = 0;
  async function take(text, rect, kind = "text", { keep = true } = {}) {
    if (!text) return; if (keep) Stash.add(text, kind);
    const paused = $("#pause").checked;
    if (paused && keep) Stash.items.pop();
    const from = centre(rect), to = ham.mode === "sit" ? ham.mouthAt() : { x: ham.x, y: ham.y - 30 };
    if (!paused) { ham.open(); ham.do("up", 620); }
    await fly(slip(text.slice(0, 60)), from, paused ? { x: to.x + 260, y: to.y + 260 } : to, { up: clamp(Math.abs(from.y - to.y) * .2 + 60, 60, 190) });
    if (paused) return ham.say("paused");
    held++; ham.full(.35 + held * .085); ham.munch(); ham.say(MMF[held % MMF.length]);
    if (held > 8) { await wait(700); held = 1; ham.squash(6); ham.full(.35); ham.say("*stashed*"); toys.cheeks.pile(8); }
  }
  // the real thing: ⌘C on any words of this page
  document.addEventListener("copy", () => {
    const s = getSelection(), a = document.activeElement; let text = String(s).trim().replace(/\s+/g, " ").slice(0, 600), rect;
    if (/^(INPUT|TEXTAREA)$/.test(a?.tagName)) { text = a.value.slice(a.selectionStart, a.selectionEnd).trim(); rect = a.getBoundingClientRect(); }
    else if (s.rangeCount) rect = s.getRangeAt(0).getBoundingClientRect();
    if (text && rect) { stir(); take(text, rect); }
  });
  for (const t of $$("[data-copy]")) t.addEventListener("click", () => { stir(); t.classList.contains("relic") && t.classList.add("got"); take(t.dataset.copy, t.getBoundingClientRect(), t.dataset.kind); });
  for (const b of $$("[data-copy-from]")) b.addEventListener("click", async () => {
    const el = $(b.dataset.copyFrom), text = el.textContent;
    try { await navigator.clipboard.writeText(text); b.textContent = "Copied"; } catch { getSelection().selectAllChildren(el); b.textContent = "Press ⌘C"; }
    setTimeout(() => b.textContent = "Copy", 1800); take(text.replace(/\s+/g, " "), el.getBoundingClientRect());
  });

  /* ⌘V anywhere drops what you copied into the burrow. A color dyes him. */
  const colour = t => /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.test(t);
  function dye(hex) {
    const el = $("#ham"); el.style.setProperty("--fur", hex); el.style.setProperty("--fur-dark", `color-mix(in oklab, ${hex} 74%, black)`);
    ham.shake = 1; ham.say(hex, 1800); wake(); clearTimeout(dye.t); dye.t = setTimeout(() => { el.style.removeProperty("--fur"); el.style.removeProperty("--fur-dark"); }, 60000);
  }
  function drop(text, x, y) {
    if (colour(text)) { const s = slip(text); s.style.background = text; return fly(s, { x, y }, ham.mouthAt()).then(() => dye(text)); }
    const sec = areas.find(s => y < s.offsetTop + s.offsetHeight) || areas.at(-1), cave = $(".cave", sec), b = cave && box(cave);
    if (b) x = clamp(x, b.x + 90, b.r - 90);
    const floor = b ? b.b - 30 : sec.id === "top" ? ground(x) - 14 : sec.offsetTop + sec.offsetHeight - 60;
    const s = slip(text.slice(0, 60)); s.classList.add("dropped"); air.append(s);
    const w = s.offsetWidth / 2, h = s.offsetHeight / 2, r = (Math.random() * 18 - 9).toFixed(1), end = `translate(${x - w}px,${Math.max(floor, y) - h}px) rotate(${r}deg)`;
    s.style.transform = end; if (!reduced.matches) s.animate([{ transform: `translate(${x - w}px,${y - h}px)` }, { transform: end }], { duration: clamp(Math.sqrt(Math.max(0, floor - y)) * 24, 160, 800), easing: "cubic-bezier(.5,0,.9,.6)" });
    const all = $$(".dropped", air); if (all.length > 12) all[0].remove();
    ham.lookTo = [Math.sign(x - ham.x) * .9, .4]; wake();
  }
  const hereOnPage = () => { const w = world.getBoundingClientRect(); return [point.x - w.left, point.y - w.top]; };
  document.addEventListener("paste", e => {
    if (e.target.closest?.("input, textarea, [contenteditable]")) return;
    const t = (e.clipboardData?.getData("text/plain") || "").trim().replace(/\s+/g, " "); if (t) { e.preventDefault(); drop(t, ...hereOnPage()); }
  });
  Stash.onPaste = (item, { plain, editable, caret }) => {
    if (editable && editable !== $("#wall-q") && document.contains(editable)) return insert(editable, caret, plain || !item.html ? null : item.html, item.text);
    if (room?.id === "paste") return spit(item.text, item.html, plain);
    ham.open(); ham.squash(4); setTimeout(() => { ham.gapeTo = 0; wake(); }, 300); ham.say("ptoo"); const m = ham.mouthAt(); drop(item.text, m.x - 150, m.y);
  };
  Stash.onCopy = item => { ham.hop(380); ham.say("copied"); void item; };
  Stash.onOpen = on => { if (on) { ham.do("wave", 900); ham.lookTo = [0, -.6]; wake(); } };

  /* petting */
  const PET = ["squeak", "mmf?", "hee", "again", "ok"]; let pets = 0;
  $("#pet").addEventListener("click", () => { stir(); ham.do("belly", 800); ham.squash(5); ham.tiltTo = pets % 2 ? 9 : -9; setTimeout(() => { ham.tiltTo = 0; wake(); }, 500); ham.blinkNow(); ham.say(PET[pets++ % PET.length]); if (pets % 7 === 0) { ham.hop(700); ham.shake = 1; } });

  /* ---------- the rooms ---------- */
  const toys = {};

  { // cheeks: the Mac keeps one, he keeps them all
    const POOL = ["npm run build", "Flat 4B, ring twice", "#FF8A5B", "see you at 6?", "Q3 numbers.xlsx", "stash.paperknife.app", "Image 1024×768", "2 onions, 1 lime", "hello@example.com", "func reload()"];
    const slot = $("#slot"), heap = $("#heap"), nMac = $("#n-mac"), nHam = $("#n-ham"), rnd = seeded(9); let n = 0, busy = false;
    const pile = k => { for (let i = 0; i < k && heap.children.length < 44; i++) { const j = heap.children.length, row = Math.floor(j / 6), el = document.createElement("i"); el.style.cssText = `left:${(j % 6) * 15 + row * 3 + rnd() * 5}%;bottom:${row * 21}px;transform:rotate(${(rnd() * 34 - 17).toFixed(0)}deg)`; if (row * 3 + 15 < 90) heap.append(el); } };
    pile(9);
    const one = async () => {
      if (busy) return; busy = true; stir(); const text = POOL[n++ % POOL.length], btn = $("#copy-one"), r = btn.getBoundingClientRect(), s = box(slot), old = slot.firstChild;
      if (old && !reduced.matches) { old.animate([{ transform: "none", opacity: 1 }, { transform: "translate(-60px,-46px) rotate(-30deg)", opacity: 1, offset: .35 }, { transform: "translate(-110px,150px) rotate(-120deg)", opacity: 0 }], { duration: 620, easing: "ease-in", fill: "both" }); setTimeout(() => old.remove(), 640); } else old?.remove();
      nMac.textContent = 1; const mac = slip(text, "white");
      fly(mac, centre(r), { x: s.x + s.w / 2, y: s.y + s.h / 2 }, { shrink: 1, spin: 0, up: 70 }).then(() => { mac.style.transform = ""; mac.getAnimations().forEach(a => a.cancel()); slot.append(mac); });
      setTimeout(() => busy = false, 520); await take(text, r); nHam.textContent = n;
    };
    $("#copy-one").addEventListener("click", one);
    toys.cheeks = { pile, enter() { if (!n) { ham.say("more?"); ham.do("wave", 1000); } } };
  }

  { // search: the wall
    const WALL = ["stash.paperknife.app", "invoice-0142.pdf", "#7C5CFF", "2 onions, 1 lime, coriander", "git rebase --onto main", "Hi Maya, quick one", "brew install --cask stash-clipboard", "Flat 4B, ring twice", "SELECT * FROM hits", "see you at 6?", "Image 2880×1800", "https://news.ycombinator.com", "#FF8A5B", "const stash = new Map()", "Invoice due Friday", "passport number: ask mum", "lorem ipsum dolor sit", "npm run build", "hello@example.com", "git stash pop", "The quick brown fox", "Gate 22, boards 18:40", "func reload()", "rm -rf node_modules", "¯\\_(ツ)_/¯", "meeting moved to Thursday", "#1E90FF", "curl -sSL example.com", "Re: Re: Fwd: lunch", "Q3 numbers.xlsx", "chmod +x run.sh", "two flat whites, one oat", "https://github.com/kalki-kgp/stash", "let total = 0", "wifi: ask at the desk", "IMG_4021.heic", "thanks so much!", "Best regards,", "--radius: 14px", "invoice_final_v3.pdf", "happy birthday!!", "41.8902, 12.4922", "docker compose up", "margin: 0 auto", "book: Invisible Cities", "ssh pi@raspberrypi", "Tuesday works for me", "#2E7D5B", "regex: ^[a-z]+$", "track: Midnight City", "return early", "console.log('here')", "Row 14, seat C", "banana bread, 3 eggs", "TODO: rename this", "https://maps.example.com/lake", "export default Stash", "sorry, running late", "font-weight: 700", "git commit -m wip", "⌘⇧C", "call the dentist", "while true; do", "screenshot 9.41.png", "Dear hiring team,", "kalki-kgp/stash", "1 GB", "18 MB", "left at the bakery", "python3 -m http.server", "order #20418", "umbrella, charger, socks", "https://en.wikipedia.org/wiki/Hamster", "sunflower seeds x2", "grep -rn stash .", "you free tonight?", "invoice for Maya", "#F4B942", "ok", "LGTM"];
    const wall = $("#wall"), q = $("#wall-q"), say = $("#wall-n"); let best = null, list = [];
    const build = () => { const n = innerWidth <= 820 ? 36 : WALL.length; if (wall.children.length === n) return; wall.innerHTML = ""; list = WALL.slice(0, n).map(text => { const li = document.createElement("li"), b = document.createElement("button"); b.type = "button"; b.textContent = text; if (colour(text)) b.style.borderBottom = `5px solid ${text}`; li.append(b); wall.append(li); return { text, b }; }); };
    build(); fits.push(() => { const n = wall.children.length; build(); if (wall.children.length !== n) requestAnimationFrame(layout); });
    const look = () => {
      const v = q.value.trim(), t0 = performance.now(); let hits, runs = 0; do { hits = Stash.search(list, v); runs++; } while (performance.now() - t0 < 3);
      const ms = (performance.now() - t0) / runs; for (const x of list) x.b.className = ""; wall.classList.toggle("on", !!v); best = null;
      if (!v) { say.textContent = "The lights come on for what matches."; return; }
      hits.forEach((h, i) => h.item.b.className = i ? "hit" : "hit best"); best = hits[0]?.item;
      say.textContent = best ? `${hits.length} of ${list.length} found in ${ms < .01 ? "under 0.01" : ms.toFixed(2)} ms, here in your browser. Stash takes about 1 ms with 1,000 items.` : "Nothing by that name down here.";
      if (best) { const b = centre(best.b.getBoundingClientRect()), d = Math.hypot(b.x - ham.x, b.y - ham.y) || 1; ham.lookTo = [(b.x - ham.x) / d, (b.y - ham.y) / d]; ham.do("wave", 700); } else { ham.shake = 1; ham.say("mm-mm"); } wake();
    };
    q.addEventListener("input", look); q.addEventListener("keydown", e => { if (e.key === "Enter" && best) { best.b.click(); } });
    for (const b of $$(".try")) b.addEventListener("click", () => { q.value = b.dataset.q; look(); if (matchMedia("(hover: hover)").matches) q.focus({ preventScroll: true }); });
    wall.addEventListener("click", e => { const b = e.target.closest("button"); if (b) { stir(); take(b.textContent, b.getBoundingClientRect()); } });
    toys.search = { enter() { ham.say("dark", 1100); } };
  }

  function insert(el, caret, html, text) {   // into whatever you were typing in
    if (!el.isContentEditable) { const i = el.selectionStart ?? el.value.length; el.value = el.value.slice(0, i) + text + el.value.slice(el.selectionEnd ?? i); el.dispatchEvent(new Event("input", { bubbles: true })); el.focus(); return; }
    const s = document.createElement("span"); s.className = "in"; if (html) s.innerHTML = html; else s.textContent = text;
    let r = caret; if (!r || !el.contains(r.startContainer)) { r = document.createRange(); r.selectNodeContents(el); r.collapse(false); }
    r.deleteContents(); r.insertNode(s); const sp = document.createTextNode(" "); s.after(sp); const z = document.createRange(); z.setStartAfter(sp); z.collapse(true); keepCaret = z;
    setTimeout(() => s.classList.remove("in"), 1400);
  }
  let keepCaret = null;
  const letter = $("#letter"), plain = $("#plain");
  document.addEventListener("selectionchange", () => { const s = getSelection(); if (s.rangeCount && letter.contains(s.anchorNode)) keepCaret = s.getRangeAt(0).cloneRange(); });
  async function spit(text, html, bare) {
    const useHtml = bare || !html ? null : html, r = letter.getBoundingClientRect(), to = centre(r); to.y += r.height * .2;
    ham.open(); ham.do("mouth", 420); ham.squash(5); ham.full(ham.cheekTo - .08); const s = slip(text); if (useHtml) { s.innerHTML = html; s.classList.add("white"); }
    await Promise.all([fly(s, ham.mouthAt(), to, { shrink: 1, grow: .4, spin: -6, up: 70, ms: 460 }), wait(120).then(() => { ham.gapeTo = 0; ham.say(useHtml ? "ptoo" : bare ? "just words" : "ptoo"); wake(); })]);
    insert(letter, keepCaret, useHtml, text);
  }
  { // paste
    for (const b of $$("#picks button")) b.addEventListener("click", () => { stir(); spit(b.textContent, b.dataset.html, plain.checked); });
    plain.addEventListener("change", () => { $("#picks .fancy").style.cssText = plain.checked ? "font:inherit" : ""; ham.blinkNow(); });
    toys.paste = { enter() { ham.full(Math.max(ham.cheekTo, .6)); ham.say("who's it for?", 1500); } };
  }

  // pictures: five jumps from 26 MB to 0.4
  const SIZES = [26, 11.3, 4.9, 2.1, .9, .43], block = $("#block"); let squash = 0;
  const blockH = () => block.offsetHeight * Math.max(.035, SIZES[squash] / 26);
  {
    const btn = $("#jump"), mb = $("#mb"), say = $("#press-say"); let busy = false, shown = 26;
    const land = () => {
      ham.onLand = null; if (squash < 5) squash++; const from = shown, to = SIZES[squash], t0 = performance.now();
      block.style.transition = "transform .16s var(--ease-out)"; block.style.transform = `scale(${(1 + squash * .012).toFixed(3)},${Math.max(.035, to / 26)})`;
      (function count() { const k = clamp((performance.now() - t0) / 260, 0, 1); shown = from + (to - from) * k; mb.textContent = (shown < 1 ? shown.toFixed(1) : shown < 10 ? shown.toFixed(1) : Math.round(shown)) + " MB"; if (k < 1) requestAnimationFrame(count); })();
      busy = false; wake();
      if (squash === 5) { say.textContent = "About 60 times smaller. Look at it, though. Same picture."; btn.textContent = "Bring another"; ham.say("flat"); ham.do("up", 1400); }
      else { say.textContent = `${5 - squash} more.`; ham.say(["oof", "hup", "hnf", "ha"][squash - 1], 700); }
    };
    btn.addEventListener("click", () => {
      if (busy) return; stir();
      if (squash === 5) { squash = 0; shown = 26; mb.textContent = "26 MB"; block.style.transition = "transform .5s var(--ease-out)"; block.style.transform = ""; btn.textContent = "Jump on it"; say.textContent = "Another 26 MB one."; ham.say("again?"); return wake(); }
      busy = true; if (ham.mode !== "sit" || room?.id !== "pictures" || reduced.matches) return land();
      ham.onLand = land; ham.do("up", 500); ham.hop(820); setTimeout(() => { if (busy) land(); }, 1600);
    });
    toys.pictures = { enter() { ham.say("heavy", 1100); }, leave() { if (busy) land(); } };
  }

  { // private
    const say = $("#offer-say"), pause = $("#pause"); let t = 0; const tell = s => { say.textContent = s; clearTimeout(t); t = setTimeout(() => say.textContent = "", 3200); };
    for (const b of $$("[data-offer]")) b.addEventListener("click", async () => {
      stir(); const r = b.getBoundingClientRect();
      if (!("secret" in b.dataset)) { tell(pause.checked ? "Paused. It isn't saved." : "He took it."); return take(b.dataset.offer, r); }
      ham.do("eyes", 1900); ham.shake = 1; ham.say("nope", 1500); tell("He didn't see it. Nothing was saved.");
      const m = ham.mouthAt(); await fly(slip("••••••••••", "white"), centre(r), { x: m.x - 190, y: ham.y + 60 }, { up: 40, shrink: .8, spin: -70, ms: 900 });
    });
    pause.addEventListener("change", () => { ham.masked = pause.checked; ham.say(pause.checked ? "off duty" : "back"); tell(pause.checked ? "Saving is paused." : "Saving again."); wake(); });
    toys.private = { enter() { ham.say("hm?"); } };
  }

  { // weight: both blocks to scale, side = √MB
    const DATA = { mem: [1000, 18, "1 GB", "18 MB"], disk: [369, 8.7, "369 MB", "8.7 MB"] }, big = $("#boulder"), peb = $("#pebble i"), say = $("#push-say"); let mode = "mem", tries = 0, backT = 0;
    const fit = () => { const scene = box(big.parentElement), unit = Math.min(scene.w * (small ? .58 : .62), scene.h * .86, 400) / Math.sqrt(1000), [a, b, la, lb] = DATA[mode]; big.style.width = big.style.height = unit * Math.sqrt(a) + "px"; big.parentElement.style.setProperty("--ham", 183 * bigness() + "px"); peb.style.width = peb.style.height = unit * Math.sqrt(b) + "px"; $("#w-maccy").textContent = la; $("#w-stash").textContent = lb; };
    ham.after = () => { if (room?.id === "weight") big.parentElement.style.setProperty("--up", (ham.mode === "sit" ? ham.jump : 0) + "px"); $("#pebble").style.marginLeft = side + "px"; };
    fits.push(fit); for (const r of $$("input[name=w]")) r.addEventListener("change", () => { mode = r.value; fit(); ham.do("up", 900); });
    big.addEventListener("click", () => { stir(); big.classList.remove("push"); void big.offsetWidth; big.classList.add("push"); const b = box(big); sideTo = side + Math.min(0, b.r + 62 * ham.size - ham.x); ham.hop(260); clearTimeout(backT); setTimeout(() => { ham.do("push", 1000); ham.squash(3); }, 240); backT = setTimeout(() => { sideTo = 0; ham.hop(220); wake(); }, 1900); ham.say(["hnnng", "nnngh", "no"][tries % 3]); say.textContent = ["It didn't move.", "Still there.", "He'd rather carry the small one."][tries++ % 3]; if (tries % 3 === 0) setTimeout(() => ham.do("up", 1500), 1000); });
    toys.weight = { enter() { $("#pebble").classList.add("on"); $("#ham").classList.add("hat"); ham.do("up", 1300); ham.lookTo = [0, -1]; wake(); }, leave() { clearTimeout(backT); $("#pebble").classList.remove("on"); $("#ham").classList.remove("hat"); } };
  }

  { // the nest
    const nest = $(".nest"), rnd = seeded(21); for (let i = 0; i < 17; i++) { const e = document.createElement("i"); e.style.cssText = `left:${6 + rnd() * 66}%;bottom:${rnd() * 22}px;transform:rotate(${(rnd() * 44 - 22).toFixed(0)}deg);background:var(--${["slip", "board-blue", "board-violet", "slip"][i % 4]})`; nest.append(e); }
    lifts.install = () => small ? 20 : 30;
    toys.install = { enter() { ham.say("home"); ham.full(.35); held = 0; } };
  }

  { // the hand on the wall, and his paw next to it
    const rnd = seeded(77), st = $("#stencil"); let dots = "", near = "";
    const spray = (cx, cy, r, n, k) => { let d = ""; for (let i = 0; i < n; i++) { const a = rnd() * 6.283, q = r * Math.pow(rnd(), .55); d += `<circle cx="${(cx + Math.cos(a) * q).toFixed(1)}" cy="${(cy + Math.sin(a) * q * 1.02).toFixed(1)}" r="${(k * (.5 + rnd() * 1.7)).toFixed(1)}"/>`; } return d; };
    dots = `<ellipse cx="130" cy="150" rx="88" ry="104"/>` + spray(130, 150, 134, 210, 2.6); near = `<circle cx="296" cy="214" r="32"/>` + spray(296, 214, 54, 80, 1.8);
    const hand = `<path d="M96 232C88 206 84 190 70 170 60 156 48 146 52 138 58 130 72 140 88 156L84 92C84 80 98 80 100 92L106 140 112 72C113 60 128 60 128 72L128 138 142 78C145 67 159 70 157 82L148 144 170 104C176 94 188 101 183 112L164 172C160 200 160 214 158 232Z"/>`;
    const paw = `<ellipse cx="296" cy="221" rx="11" ry="9.5"/><ellipse cx="283" cy="208" rx="4" ry="6" transform="rotate(-28 283 208)"/><ellipse cx="292" cy="202" rx="4" ry="6.4"/><ellipse cx="301" cy="202" rx="4" ry="6.4"/><ellipse cx="310" cy="208" rx="4" ry="6" transform="rotate(28 310 208)"/>`;
    st.innerHTML = `<g fill="var(--ochre)">${dots}</g><g fill="var(--in)">${hand}</g><g class="paw"><g fill="var(--ochre)">${near}</g><g fill="var(--in)">${paw}</g></g>`;
    toys.hand = { enter() { if (st.classList.contains("both")) return; ham.do("wave", 1500); ham.lookTo = [-.9, -.3]; setTimeout(() => { st.classList.add("both"); ham.say("me", 1800); ham.hop(420); }, 900); } };
    $("#up").addEventListener("click", () => setTimeout(aim, 50));
  }

  /* ---------- downloads keep the visit's source, and go through the first-open guide ---------- */
  for (const a of $$('a.dl')) a.addEventListener("click", () => { const q = new URLSearchParams(location.search), own = new URL(a.href).searchParams, to = new URLSearchParams({ dl: "1" }); for (const k of ["ref", "src"]) { const v = own.get(k) || q.get(k); if (v) to.set(k, v); } a.href = "/install?" + to; ham.hop(500); });

  /* ---------- the opening: the headline gets copied, and he takes it ---------- */
  toys.top = { enter() { if (!film) ham.do("wave", 900); } };
  async function opening() {
    const sel = $("#h1-sel"); film = true; ham.full(.1); ham.lookTo = [-.9, -.2]; wake();
    const gone = new Promise(r => { for (const e of ["wheel", "pointerdown", "keydown", "touchstart"]) addEventListener(e, r, { once: true, passive: true }); });
    const beat = ms => Promise.race([wait(ms), gone]);
    await beat(650); sel.classList.add("on"); await beat(850);
    const r = sel.getBoundingClientRect(), p = take("Everything you copy", { left: r.left + r.width * .3, top: r.top, width: r.width * .6, height: r.height * .5 });
    await beat(260); sel.classList.remove("on"); await p; ham.full(.75); ham.lookTo = [0, 0]; film = false; ham.blinkNow(); stir();
  }

  layout(); goal = pos = 0; aim();
  if (goal) { pos = goal; here = null; } $("#ham").classList.add("up");
  if (!reduced.matches && scrollY < 80 && !location.hash) opening(); else { stir(); wake(); }
  addEventListener("scroll", () => { stir(); aim(); }, { passive: true });
  let rt = 0, rw = innerWidth; const again = () => { clearTimeout(rt); rt = setTimeout(() => { layout(); aim(); pos = goal; wake(); }, 120); };
  addEventListener("resize", () => { if (innerWidth !== rw || innerWidth > 820) { rw = innerWidth; again(); } });
  document.fonts?.ready.then(again); for (const d of $$("details")) d.addEventListener("toggle", again);
})();
