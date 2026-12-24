// Checks multi-car consist geometry and rolling-stock specs for the web map.
import assert from "node:assert/strict";
import "../public/consists.js";
const C = globalThis.RoutivioConsists;

// Specs
assert.equal(C.stockFor("tram", "M4", true).cars, 7);
assert.equal(C.stockFor("tram", "12", true).cars, 5);
assert.ok(Math.abs(C.stockFor("tram", "12", true).length * 5 - 30.8) < 1e-9);
assert.equal(C.stockFor("subway", "U2", true).width, 2.3);
assert.equal(C.stockFor("subway", "U8", true).width, 2.65);
assert.equal(C.stockFor("suburban", "S5", true).length, 18.4);
assert.equal(C.stockFor("regional", "RE7", true).length, 26.8);
assert.equal(C.stockFor("bus", "100", true), null);
assert.match(C.stockFor("tram", "D", false).name, /default/);

// L-shaped trail in screen pixels: coming from the west, then turning north. Lead at (0, -40).
const trail = [{ x: -120, y: 0 }, { x: -60, y: 0 }, { x: 0, y: 0 }, { x: 0, y: -40 }];
const spacing = 30;
const offsets = [0, 1, 2, 3, 4].map((k) => k * spacing);
const cars = C.layout(trail, offsets, 0);
assert.equal(cars.length, 5);
assert.deepEqual([cars[0].x, cars[0].y], [0, -40]);
const onLine = (p) => Math.abs(p.y) < 1e-6 && p.x <= 0 || Math.abs(p.x) < 1e-6 && p.y <= 0;
for (const c of cars) assert.ok(onLine(c), "car stays on the trail " + JSON.stringify(c));
// Arc spacing: lead is 40 px after the corner, so car 2 onwards are on the west leg.
assert.ok(Math.abs(cars[1].y - -10) < 1e-6 && Math.abs(cars[1].x) < 1e-6);
assert.ok(Math.abs(cars[2].x - -20) < 1e-6 && Math.abs(cars[2].y) < 1e-6);
assert.ok(Math.abs(cars[4].x - -80) < 1e-6);
assert.ok(Math.abs(cars[4].angle - Math.PI / 2) < 1e-6, "rear car faces east along the west leg");

// Short trail: the rest continues straight behind the oldest heading.
const short = C.layout([{ x: -10, y: 0 }, { x: 0, y: 0 }], [0, 30, 60], 0);
assert.ok(Math.abs(short[2].x - -60) < 1e-6 && Math.abs(short[2].y) < 1e-6);

// No movement yet: straight behind the heading (0 = north, so behind is south, +y).
const still = C.layout([{ x: 0, y: 0 }], [0, 25, 50], 0);
assert.ok(Math.abs(still[2].y - 50) < 1e-6 && Math.abs(still[2].x) < 1e-6);

console.log("PASS — rolling-stock specs, trail placement around a corner, spacing and heading fallback");
