// Entry used when the Worker is deployed without the embedded asset bundle
// (see README "Deploying without Workers static assets"). Static files are read
// from web/public at a pinned commit of chandrasekar-r/Routivio and cached at the edge.
import { handle } from "./api.js";

const TYPES = {
  ".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8", ".txt": "text/plain; charset=utf-8",
  ".png": "image/png", ".webp": "image/webp", ".svg": "image/svg+xml", ".ico": "image/x-icon",
};
const KNOWN = new Set([
  "/index.html", "/404.html", "/styles.css", "/app.js",
  "/assets/berlin.webp", "/assets/vienna.webp", "/assets/mark.png", "/assets/apple-touch-icon.png",
  "/vendor/maplibre-gl.js", "/vendor/maplibre-gl.css", "/vendor/MAPLIBRE-LICENSE.txt",
]);

async function serveStatic(request, url, env) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method not allowed", { status: 405, headers: { allow: "GET, HEAD" } });
  }
  let path = decodeURIComponent(url.pathname);
  if (path.endsWith("/")) path += "index.html";
  else if (!KNOWN.has(path) && KNOWN.has(path + ".html")) path += ".html";
  const found = KNOWN.has(path);
  const file = found ? path : "/404.html";
  const ref = env.STATIC_REF;
  const origin = "https://raw.githubusercontent.com/chandrasekar-r/Routivio/" + ref + "/web/public" + file;
  const cache = caches.default;
  const key = new Request("https://routivio-static.internal" + file + "?ref=" + ref);
  let upstream = await cache.match(key);
  if (!upstream) {
    const res = await fetch(origin, { cf: { cacheTtl: 86400, cacheEverything: true } });
    if (!res.ok) return new Response("Static asset unavailable", { status: 502 });
    upstream = new Response(res.body, { headers: { "cache-control": "public, max-age=86400" } });
    await cache.put(key, upstream.clone());
  }
  const ext = file.slice(file.lastIndexOf("."));
  const immutable = file.startsWith("/vendor/") || file.startsWith("/assets/");
  return new Response(request.method === "HEAD" ? null : upstream.body, {
    status: found ? 200 : 404,
    headers: {
      "content-type": TYPES[ext] || "application/octet-stream",
      "cache-control": found && immutable ? "public, max-age=86400" : "public, max-age=300",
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
