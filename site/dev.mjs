// The site on this Mac: node site/dev.mjs [port]. Serves public/ with the Worker's clean URLs; /download goes to the
// releases page instead, so trying the button here is never counted as a download.
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { extname, join, normalize } from "node:path";
const root = new URL("./public/", import.meta.url).pathname, port = +process.argv[2] || 8787;
const types = { ".html": "text/html; charset=utf-8", ".css": "text/css", ".js": "text/javascript", ".png": "image/png", ".woff2": "font/woff2", ".txt": "text/plain", ".svg": "image/svg+xml" };
createServer(async (req, res) => {
  const path = normalize(decodeURIComponent(new URL(req.url, "http://x").pathname));
  if (path === "/download") return res.writeHead(302, { Location: "https://github.com/kalki-kgp/stash/releases/latest" }).end();
  const file = path.endsWith("/") ? path + "index.html" : extname(path) ? path : path + ".html";
  try { const body = await readFile(join(root, file)); res.writeHead(200, { "Content-Type": types[extname(file)] || "application/octet-stream", "Cache-Control": "no-store" }).end(body); }
  catch { res.writeHead(404).end("not found"); }
}).listen(port, "127.0.0.1", () => console.log(`http://localhost:${port}`));
