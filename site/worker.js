// Serves the static site. Three paths come here first so they always follow the newest
// GitHub release: /download (redirects to its DMG), /latest.json, and the page itself,
// which gets the version written into it.

const REPO = "kalki-kgp/stash";
const RELEASES = `https://github.com/${REPO}/releases/latest`;

// The API answers with assets, but Cloudflare's shared IPs often hit its unauthenticated
// rate limit. The releases/latest redirect isn't rate limited and names the tag; the DMG
// name then follows Scripts/make-dmg.sh (Stash-<version>.dmg).
async function fromApi() {
  const res = await fetch(`https://api.github.com/repos/${REPO}/releases/latest`, {
    headers: { "User-Agent": "stash-site", Accept: "application/vnd.github+json" },
  });
  if (!res.ok) return null;
  const release = await res.json();
  const dmg = (release.assets || []).find((a) => a.name.endsWith(".dmg"));
  if (!dmg) return null;
  return {
    version: String(release.tag_name || "").replace(/^v/, ""),
    url: dmg.browser_download_url,
    size: dmg.size,
    published: release.published_at,
  };
}

async function fromRedirect() {
  const res = await fetch(RELEASES, { method: "HEAD", redirect: "manual", headers: { "User-Agent": "stash-site" } });
  const tag = (res.headers.get("Location") || "").match(/\/releases\/tag\/([^/?#]+)$/);
  if (!tag) return null;
  const version = decodeURIComponent(tag[1]).replace(/^v/, "");
  const url = `https://github.com/${REPO}/releases/download/${tag[1]}/Stash-${version}.dmg`;
  const dmg = await fetch(url, { method: "HEAD", headers: { "User-Agent": "stash-site" } });
  return dmg.ok ? { version, url, size: Number(dmg.headers.get("Content-Length")) || null, published: null } : null;
}

async function latest(ctx) {
  const cache = caches.default;
  const key = new Request("https://stash.paperknife.app/__latest");
  const hit = await cache.match(key);
  if (hit) return hit.json();

  const info = (await fromApi().catch(() => null)) || (await fromRedirect().catch(() => null));
  if (!info) return null;
  ctx.waitUntil(cache.put(key, new Response(JSON.stringify(info), {
    headers: { "Content-Type": "application/json", "Cache-Control": "max-age=300" },
  })));
  return info;
}

// ---- Counting (D1 stash-stats). Daily totals only: no IPs, no IDs, no cookies.

const BOT = /bot|crawl|spider|slurp|facebookexternalhit|embedly|preview|curl|wget|python|httpx|go-http|node-fetch|axios|headless|lighthouse|monitor|uptime|scan/i;
const KINDS = new Set(["check", "new", "manual"]);
const clip = (v, max = 40) => String(v || "").slice(0, max);

function day() {
  return new Date().toISOString().slice(0, 10);
}

/// Host of the page that sent the visitor, unless it's this site.
function refHost(request, own) {
  try {
    const host = new URL(request.headers.get("Referer") || "").hostname.replace(/^www\./, "");
    return host && host !== own ? host : "";
  } catch {
    return "";
  }
}

function count(env, ctx, row) {
  if (!env.STATS) return;
  const r = {
    version: "", os: "", arch: "", via: "", since: "", country: "", ref: "", src: "", bot: 0, ...row,
  };
  ctx.waitUntil(
    env.STATS.prepare(
      `INSERT INTO hits (day, kind, version, os, arch, via, since, country, ref, src, bot, n)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)
       ON CONFLICT (day, kind, version, os, arch, via, since, country, ref, src, bot) DO UPDATE SET n = n + 1`
    )
      .bind(day(), r.kind, clip(r.version, 16), clip(r.os, 16), clip(r.arch, 8), clip(r.via, 8), clip(r.since, 16),
            clip(r.country, 4), clip(r.ref), clip(r.src, 60), r.bot ? 1 : 0)
      .run()
      .catch(() => {})
  );
}

// ---- Stash 1.0.3+ usage (see PRIVACY.md in the app repo for every field).

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const STEP = /^[a-z_]{2,32}$/;
const EMAIL = /^[^\s@]{1,64}@[^\s@]{1,190}\.[a-z]{2,24}$/i;

/// Keeps only small integer fields with short names, so the stored JSON stays what the app sends.
function ints(obj) {
  const out = {};
  for (const [k, v] of Object.entries(obj && typeof obj === "object" ? obj : {}).slice(0, 40)) {
    if (/^[A-Za-z]{1,24}$/.test(k) && Number.isFinite(v)) out[k] = Math.max(0, Math.min(1e7, Math.round(v)));
  }
  return JSON.stringify(out);
}

async function touchInstall(env, b, country) {
  const d = day();
  await env.STATS.prepare(
    `INSERT INTO installs (id, first_day, last_day, days_active, version, os, arch, via, since, country)
     VALUES (?1, ?2, ?2, 1, ?3, ?4, ?5, ?6, ?7, ?8)
     ON CONFLICT (id) DO UPDATE SET
       days_active = days_active + (last_day != ?2), last_day = ?2,
       version = ?3, os = ?4, arch = ?5, via = ?6, country = ?8`
  ).bind(b.id, d, clip(b.v, 16), clip(b.os, 16), clip(b.arch, 8), clip(b.via, 8), clip(b.since, 16), clip(country, 4)).run();
}

async function api(request, env, path, country) {
  if (request.method !== "POST") return new Response("POST only", { status: 405 });
  if (Number(request.headers.get("Content-Length") || 0) > 16384) return new Response("too big", { status: 413 });
  let b;
  try {
    b = await request.json();
  } catch {
    return new Response("bad json", { status: 400 });
  }
  const id = UUID.test(b.id || "") ? b.id : null;
  if (path === "usage" || path === "steps") {
    if (!id) return new Response("bad id", { status: 400 });
    await touchInstall(env, b, country);
    if (path === "usage") {
      await env.STATS.prepare(
        `INSERT INTO usage (day, id, version, counts, snapshot) VALUES (?, ?, ?, ?, ?)
         ON CONFLICT (day, id) DO UPDATE SET version = excluded.version, counts = excluded.counts, snapshot = excluded.snapshot`
      ).bind(day(), id, clip(b.v, 16), ints(b.counts), ints(b.snapshot)).run();
    } else {
      const steps = (Array.isArray(b.steps) ? b.steps : []).filter((s) => s && STEP.test(s.step || "")).slice(0, 40);
      if (steps.length) {
        await env.STATS.batch(steps.map((s) => env.STATS.prepare(
          `INSERT OR IGNORE INTO steps (id, step, at, detail, version, since) VALUES (?, ?, ?, ?, ?, ?)`
        ).bind(id, s.step, clip(s.at, 32), s.detail ? clip(s.detail, 120) : null, clip(b.v, 16), clip(b.since, 16))));
      }
    }
    return Response.json({ ok: true });
  }
  if (path === "subscribe") {
    const email = String(b.email || "").trim().toLowerCase();
    if (!EMAIL.test(email)) return new Response("bad email", { status: 400 });
    await env.STATS.prepare(
      `INSERT INTO subscribers (email, day, id, version, country) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (email) DO UPDATE SET id = coalesce(excluded.id, id), version = excluded.version`
    ).bind(email, day(), id, clip(b.v, 16), clip(country, 4)).run();
    return Response.json({ ok: true });
  }
  if (path === "feedback") {
    const text = String(b.text || "").trim().slice(0, 4000);
    if (!text) return new Response("empty", { status: 400 });
    const email = EMAIL.test(String(b.email || "")) ? String(b.email).toLowerCase() : null;
    await env.STATS.prepare(
      `INSERT INTO feedback (at, id, version, os, email, country, text) VALUES (?, ?, ?, ?, ?, ?, ?)`
    ).bind(new Date().toISOString(), id, clip(b.v, 16), clip(b.os, 16), email, clip(country, 4), text).run();
    return Response.json({ ok: true });
  }
  return new Response("not found", { status: 404 });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const country = (request.cf && request.cf.country) || "";
    const bot = BOT.test(request.headers.get("User-Agent") || "");

    if (url.pathname.startsWith("/api/")) {
      if (!env.STATS) return new Response("no database", { status: 503 });
      return api(request, env, url.pathname.slice(5), country).catch(() => new Response("error", { status: 500 }));
    }

    if (url.pathname === "/download") {
      // Links on the page carry where the visitor came from; a direct link elsewhere sends a Referer.
      const src = url.searchParams.get("src") || refHost(request, url.hostname);
      count(env, ctx, { kind: "download", country, bot, ref: url.searchParams.get("ref"), src });
      const info = await latest(ctx).catch(() => null);
      return Response.redirect(info ? info.url : RELEASES, 302);
    }

    if (url.pathname === "/latest.json") {
      // Stash 1.0.2+ asks here once a day; each of those is one install in use that day.
      const q = url.searchParams;
      if (q.get("v")) {
        const kind = KINDS.has(q.get("kind")) ? q.get("kind") : "check";
        count(env, ctx, {
          kind, country, version: q.get("v"), os: q.get("os"), arch: q.get("arch"), via: q.get("via"), since: q.get("since"),
        });
      }
      const info = await latest(ctx).catch(() => null);
      if (!info) return new Response("GitHub didn't answer", { status: 502 });
      return Response.json(info, { headers: { "Cache-Control": "public, max-age=600" } });
    }

    const page = await env.ASSETS.fetch(request);
    if (url.pathname !== "/" && url.pathname !== "/index.html") return page;
    if (!(page.headers.get("Content-Type") || "").includes("text/html")) return page;

    const ref = clip(url.searchParams.get("ref"));
    const src = refHost(request, url.hostname);
    if (request.method === "GET" && request.headers.get("Sec-Purpose") !== "prefetch") {
      count(env, ctx, { kind: "visit", country, bot, ref, src });
    }
    // Download links carry the visit's source along, so downloads can be credited to it.
    const tag = new URLSearchParams();
    if (ref) tag.set("ref", ref);
    if (src) tag.set("src", src);
    const info = await latest(ctx).catch(() => null);
    let rewriter = new HTMLRewriter();
    if (tag.size) {
      rewriter = rewriter.on('a[href="/download"]', { element(el) { el.setAttribute("href", `/download?${tag}`); } });
    }
    if (info && info.version) {
      rewriter = rewriter.on("[data-version]", { element(el) { el.setInnerContent(`Version ${info.version}`); } });
    }
    return rewriter.transform(page);
  },
};
