import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import worker from "../src/index.js";

const fetchPath = path => worker.fetch(new Request("https://routivio.rclabs.in" + path), {}, { waitUntil() {} });
const response = await fetchPath("/");
assert.equal(response.status, 200);
const html = await response.text();
assert.equal(html, await readFile(new URL("../public/index.html", import.meta.url), "utf8"), "embedded HTML must match public HTML");
for (const id of ["map", "livemap", "status", "status-text", "count", "mapnote", "detail", "detail-close", "devices", "data"]) {
  assert.equal((html.match(new RegExp('id="' + id + '"', "g")) || []).length, 1, id + " must be present and unique");
}
assert.ok(html.indexOf('id="map"') < html.indexOf('id="devices"'), "interactive map comes before app showcase");
assert.deepEqual([...html.matchAll(/data-city="([^"]+)"/g)].map(m=>m[1]), ["berlin", "vienna", "munich", "zurich"]);
assert.deepEqual([...html.matchAll(/data-mode="([^"]+)"/g)].map(m=>m[1]), ["suburban", "subway", "tram", "bus", "regional", "ferry"]);
assert.match(html, /Positions are approximate/);
assert.match(html, /Actual iOS simulator screenshots/);
assert.doesNotMatch(html, /launch\.js|showcase-.*\.mp4|class="grad"/);
for (const path of ["/styles.css", "/app.js", "/vendor/maplibre-gl.js", "/vendor/maplibre-gl.css", "/assets/mark.png", "/assets/berlin.webp", "/assets/vienna.webp"]) {
  const served = await fetchPath(path);
  assert.equal(served.status, 200, path);
  const bytes = new Uint8Array(await served.arrayBuffer());
  const source = await readFile(new URL("../public" + path, import.meta.url));
  assert.deepEqual(Buffer.from(bytes), source, path + " embedded content is current");
}
assert.equal((await fetchPath("/absent")).status, 404);
console.log("Landing page, map hooks, static assets and embedded Worker responses passed.");
