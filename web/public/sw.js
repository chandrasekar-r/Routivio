const shell = "routivio-shell-v1";
const assets = ["/", "/styles.css", "/app.js", "/consists.js", "/shared.js",
  "/vendor/maplibre-gl.js", "/vendor/maplibre-gl.css", "/manifest.webmanifest"];
self.addEventListener("install", event => {
  event.waitUntil(caches.open(shell).then(cache => cache.addAll(assets)));
});
self.addEventListener("activate", event => {
  event.waitUntil(caches.keys().then(keys => Promise.all(keys
    .filter(key => key.startsWith("routivio-shell-") && key !== shell)
    .map(key => caches.delete(key)))));
});
self.addEventListener("fetch", event => {
  const url = new URL(event.request.url);
  if (event.request.method !== "GET" || url.origin !== self.location.origin ||
      (!assets.includes(url.pathname) && event.request.mode !== "navigate")) return;
  event.respondWith(fetch(event.request).then(response => {
    if (response.ok && !url.search && assets.includes(url.pathname)) {
      const copy = response.clone();
      event.waitUntil(caches.open(shell).then(cache => cache.put(url.pathname, copy)));
    }
    return response;
  }).catch(async () => (await caches.match(event.request.mode === "navigate" ? "/" : url.pathname))
    ?? new Response("Offline", {status: 503})));
});
