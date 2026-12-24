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

// Route snapping and heading from the track tangent and direction of travel.
// Route runs east along lat 52.52 from lon 13.400 to 13.410, then north to 52.5230.
const route = [[13.400, 52.5200], [13.405, 52.5200], [13.410, 52.5200], [13.410, 52.5215], [13.410, 52.5230]];
const east = { lng: 13.4070, lat: 52.5200 };
// Destination east of the vehicle: travels east, heading ~90.
let rt = C.routeTrail(route, east, { lat: 52.5200, lon: 13.4095 }, 150, null);
assert.ok(rt && rt.off < 1, "vehicle snaps onto the route");
assert.equal(rt.forward, 1);
assert.ok(Math.abs(rt.headingDeg - 90) < 2, "eastbound heading " + rt.headingDeg);
// Trail behind an eastbound vehicle lies to the west (negative x).
assert.ok(rt.trail[0].x < -100 && Math.abs(rt.trail[0].y) < 1);
// Destination to the west: opposite heading ~270.
rt = C.routeTrail(route, east, { lat: 52.5200, lon: 13.4010 }, 150, null);
assert.equal(rt.forward, -1);
assert.ok(Math.abs(rt.headingDeg - 270) < 2, "westbound heading " + rt.headingDeg);
// A westbound vehicle just west of the corner: its trail back (eastwards) turns
// north around the corner onto the northbound leg.
rt = C.routeTrail(route, { lng: 13.4090, lat: 52.5200 }, { lat: 52.5200, lon: 13.4010 }, 250, null);
const oldest = rt.trail[0];
assert.ok(oldest.x > 40 && oldest.y > 100, "trail bends around the corner onto the north leg " + JSON.stringify(oldest));
// Vehicle just north of the corner heading north: heading ~0, never a default.
rt = C.routeTrail(route, { lng: 13.4100, lat: 52.5212 }, { lat: 52.5230, lon: 13.410 }, 150, null);
assert.ok(Math.min(rt.headingDeg, 360 - rt.headingDeg) < 2, "northbound heading " + rt.headingDeg);
// Off-route positions are rejected so no fake orientation is drawn from a distant shape.
assert.equal(C.routeTrail(route, { lng: 13.407, lat: 52.525 }, null, 150, null), null);
// Cars laid back along the route trail keep spacing in screen units.
const toScreen = (p) => ({ x: p.x, y: -p.y });
rt = C.routeTrail(route, { lng: 13.4090, lat: 52.5200 }, { lat: 52.5200, lon: 13.4010 }, 250, null);
const laid = C.layout(rt.trail.map(toScreen), [0, 30, 60, 90, 120], 0);
for (let k = 1; k < laid.length; k++) {
  const d = Math.hypot(laid[k].x - laid[k - 1].x, laid[k].y - laid[k - 1].y);
  // Straight chords are shorter than arc spacing only across the corner.
  assert.ok(d <= 30.5 && d > 20, "car spacing " + d);
}
console.log("PASS — route snapping, heading from track tangent and destination, curve trail and spacing");

// On-screen minimums: readable at zoom 13-17, true scale at high zoom, proportions kept.
for (const [mode, line] of [["tram", "M4"], ["tram", "12"], ["subway", "U2"], ["subway", "U8"], ["suburban", "S5"], ["regional", "RE1"]]) {
  const st = C.stockFor(mode, line, true);
  for (const z of [13, 14, 15, 16, 17]) {
    const pxPerM = 1 / C.metersPerPixel(52.52, z);
    const k = C.magnification(st, pxPerM);
    const len = st.length * pxPerM * k, w = st.width * pxPerM * k;
    assert.ok(len >= C.MIN_CAR_PX - 1e-9, mode + line + " z" + z + " car length " + len);
    assert.ok(w >= C.MIN_WIDTH_PX - 1e-9, mode + line + " z" + z + " width " + w);
    assert.ok(Math.abs(len / w - st.length / st.width) < 1e-9, "proportions kept");
  }
  const hi = 1 / C.metersPerPixel(52.52, 20);
  assert.equal(C.magnification(st, hi), 1, "true scale at zoom 20 for " + st.name);
}
console.log("PASS — minimum on-screen car size at zoom 13-17, true scale at high zoom, proportions");

// Heading: a route running north-south with the destination south must face south,
// never the default north; off-route positions beyond the snap radius are rejected.
{
  const path = [[13.4132, 52.5260], [13.4132, 52.5240], [13.4132, 52.5220], [13.4132, 52.5200], [13.4132, 52.5180]];
  const pos = { lat: 52.5225, lng: 13.41325 };
  const south = C.routeTrail(path, pos, { lat: 52.5100, lon: 13.4132 }, 120, null);
  assert.ok(south && Math.abs(south.headingDeg - 180) < 3, "southbound heading " + (south && south.headingDeg));
  const north = C.routeTrail(path, pos, { lat: 52.5350, lon: 13.4132 }, 120, null);
  assert.ok(north && (north.headingDeg < 3 || north.headingDeg > 357), "northbound heading " + (north && north.headingDeg));
  assert.ok(Math.abs(south.off) < 15, "snapped within 15 m, off=" + south.off);
  const far = C.routeTrail(path, { lat: 52.5225, lng: 13.4200 }, { lat: 52.51, lon: 13.4132 }, 120, null);
  assert.ok(!far, "position ~460 m off the route is not snapped");
}
console.log("PASS — heading follows destination (southbound not north), snapping radius");
