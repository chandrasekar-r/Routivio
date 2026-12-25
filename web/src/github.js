// Entry used when the Worker is deployed without the embedded asset bundle
// (see README "Deploying without Workers static assets"). Static files are read
// from web/public at a pinned commit of chandrasekar-r/Routivio and cached at the edge.
import { handle } from "./api.js";

const RGX = /^bytes=(\d*)-(\d*)$/;

const TYPES = {
  ".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8",
  ".webmanifest": "application/manifest+json", ".js": "text/javascript; charset=utf-8", ".txt": "text/plain; charset=utf-8",
  ".png": "image/png", ".webp": "image/webp", ".svg": "image/svg+xml", ".ico": "image/x-icon", ".mp4": "video/mp4", ".webm": "video/webm",
};
const SAFE_PATH = /^\/(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9._-]+$/;

const ASSETS_404 = "<!doctype html><html lang=en><head><meta charset=utf-8><meta name=viewport content=\"width=device-width,initial-scale=1\"><title>Not found</title><style>body{margin:0;background:#05080d;color:#f4f7fb;font:16px/1.5 -apple-system,sans-serif;text-align:center;padding:80px 16px}a{color:#ccff57}</style></head><body><h1>Page not found</h1><p><a href=/>Back to Routivio</a></p></body></html>";

async function serveStatic(request, url, env) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method not allowed", { status: 405, headers: { allow: "GET, HEAD" } });
  }
  let path = decodeURIComponent(url.pathname);
  if (path.endsWith("/")) path += "index.html";
  else if (!/\.[a-z0-9]+$/i.test(path)) path += ".html";
  const found = SAFE_PATH.test(path) && !path.includes("..");
  const file = found ? path : "/404.html";
  const ref = env.STATIC_REF;
  const origin = "https://raw.githubusercontent.com/chandrasekar-r/Routivio/" + ref + "/web/public" + file;
  const cache = caches.default;
  const key = new Request("https://routivio-static.internal" + file + "?ref=" + ref);
  let upstream = await cache.match(key);
  if (!upstream) {
    const res = await fetch(origin, { cf: { cacheTtl: 86400, cacheEverything: true } });
    if (res.status === 404) return new Response(ASSETS_404, { status: 404, headers: { "content-type": "text/html; charset=utf-8" } });
    if (!res.ok) return new Response("Static asset unavailable", { status: 502 });
    upstream = new Response(res.body, { headers: { "cache-control": "public, max-age=86400" } });
    await cache.put(key, upstream.clone());
  }
  const range = found && request.headers.get("range");
  const rm = range && RGX.exec(range.trim());
  if (rm && (rm[1] || rm[2])) {
    const all = new Uint8Array(await upstream.arrayBuffer());
    const size = all.length;
    const start = rm[1] ? parseInt(rm[1], 10) : Math.max(0, size - parseInt(rm[2], 10));
    const end = rm[1] && rm[2] ? Math.min(parseInt(rm[2], 10), size - 1) : size - 1;
    const ext0 = file.slice(file.lastIndexOf(".")).toLowerCase();
    if (start >= size || start > end) {
      return new Response(null, { status: 416, headers: { "content-range": "bytes */" + size, "accept-ranges": "bytes" } });
    }
    return new Response(request.method === "HEAD" ? null : all.subarray(start, end + 1), {
      status: 206,
      headers: {
        "content-type": TYPES[ext0] || "application/octet-stream",
        "content-range": "bytes " + start + "-" + end + "/" + size,
        "accept-ranges": "bytes",
        "cache-control": "public, max-age=86400",
        "x-content-type-options": "nosniff",
      },
    });
  }
  const ext = file.slice(file.lastIndexOf("."));
  const immutable = file.startsWith("/vendor/") || file.startsWith("/assets/");
  const type = TYPES[ext.toLowerCase()] || "application/octet-stream";
  return new Response(request.method === "HEAD" ? null : upstream.body, {
    status: found ? 200 : 404,
    headers: {
      "content-type": type,
      "cache-control": found && immutable ? "public, max-age=86400" : "public, max-age=300",
      "accept-ranges": "bytes",
      "x-content-type-options": "nosniff",
      "referrer-policy": "strict-origin-when-cross-origin",
    },
  });
}

export default {
  fetch(request, env, ctx) {
    return handle(request, env, ctx, serveStatic);
  },
};
