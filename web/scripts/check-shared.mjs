import assert from "node:assert/strict";
import { sharedTransit } from "../src/api.js";

const stop = await sharedTransit(new URLSearchParams({ view: "stop", id: "900100003" }), async url => {
  assert.equal(url.hostname, "v6.vbb.transport.rest");
  return Response.json({ departures: [{ line: { name: "M4" }, stop: { name: "Alexanderplatz" },
    direction: "Berlin", cancelled: true, plannedWhen: "2026-01-01T10:00:00Z" }] });
});
assert.deepEqual(await stop.json(), { title: "Alexanderplatz",
  rows: [{ text: "M4 · Berlin", time: "2026-01-01T10:00:00Z", cancelled: true }] });
const unsupported = await sharedTransit(new URLSearchParams({ view: "stop", id: "https://example.com" }));
assert.equal(unsupported.status, 400);

const vehicle = await sharedTransit(new URLSearchParams({ view: "vehicle", id: "bvg:1|234" }), async url => {
  assert.equal(url.hostname, "v6.bvg.transport.rest");
  assert.equal(decodeURIComponent(url.pathname), "/trips/1|234");
  return Response.json({ trip: { line: { name: "U2" }, direction: "Pankow",
    currentLocation: { latitude: 52.52, longitude: 13.41 }, stopovers: [{ stop: {name: "Pankow"} }] } });
});
assert.deepEqual((await vehicle.json()).position, { lat: 52.52, lon: 13.41 });
console.log("PASS — shared stop and vehicle links, cancellations and fixed upstream hosts");
