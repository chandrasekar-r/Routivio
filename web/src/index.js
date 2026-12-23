// Entry for wrangler deploy: serves the static files embedded from public/.
import ASSETS from "./assets.generated.js";
import { handle } from "./api.js";

export default {
  fetch(request, env, ctx) {
    return handle(request, env, ctx, serveStatic);
  },
};

async function serveStatic(request, url, env) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method not allowed", { status: 405, headers: { allow: "GET, HEAD" } });
  }
  let path = decodeURIComponent(url.pathname);
  if (path.endsWith("/")) path += "index.html";
  else if (!ASSETS[path] && ASSETS[path + "/index.html"]) path += "/index.html";
  else if (!ASSETS[path] && ASSETS[path + ".html"]) path += ".html";
  const file = ASSETS[path];
  const entry = file || ASSETS["/404.html"];
  let body;
  if (entry.b64 !== undefined) {
    const bin = atob(entry.b64);
    body = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) body[i] = bin.charCodeAt(i);
  } else {
    body = entry.text;
  }
  const immutable = path.startsWith("/vendor/") || path.startsWith("/assets/");
  return new Response(request.method === "HEAD" ? null : body, {
    status: file ? 200 : 404,
    headers: {
      "content-type": entry.type,
      "cache-control": file && immutable ? "public, max-age=86400" : "public, max-age=300",
      "x-content-type-options": "nosniff",
      "referrer-policy": "strict-origin-when-cross-origin",
    },
  });
}
