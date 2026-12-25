// Routivio web: /api/radar proxy + request routing. Static files are served by the caller.
// Routivio web: static landing page (embedded from public/ by scripts/bundle-assets.mjs) + /api/radar proxy.
// Mirrors the app's data sources (Routivio/TransitService.swift, Routivio/EuropeTransit.swift):
// Berlin: v6.bvg.transport.rest radar, failover to v6.vbb.transport.rest.
// Outside Berlin: api.transitous.org/api/v6 map/trips, positions estimated along route shapes.

const UA = "Routivio-Web/1.0 (https://github.com/chandrasekar-r/Routivio)";
const BVG = "https://v6.bvg.transport.rest/radar";
const VBB = "https://v6.vbb.transport.rest/radar";
const MOTIS = "https://api.transitous.org/api/v6/map/trips";

export const CITIES = {
  berlin: { name: "Berlin", source: "radar", center: [13.405, 52.52], zoom: 13.2 },
  vienna: { name: "Vienna", source: "motis", center: [16.3725, 48.2085], zoom: 13.4 },
  munich: { name: "Munich", source: "motis", center: [11.5755, 48.1374], zoom: 13.2 },
  zurich: { name: "Zurich", source: "motis", center: [8.5417, 47.3769], zoom: 13.2 },
};

const CACHE_OK = 8; // seconds, like the requested 5-10 s edge cache
const CACHE_ERR = 3;

const json = (body, status = 200, extra = {}) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": status === 200 ? `public, max-age=${CACHE_OK}` : "no-store",
      "x-content-type-options": "nosniff",
      ...extra,
    },
  });

function num(v) {
  if (v === null || v === "") return NaN;
  const n = Number(v);
  return Number.isFinite(n) ? n : NaN;
}

// Validate and clamp the bounding box. Rejects huge boxes so the proxy can't be
// used to bulk-download feeds.
export function parseBox(p, city) {
  let north = num(p.get("north")), south = num(p.get("south"));
  let east = num(p.get("east")), west = num(p.get("west"));
  if ([north, south, east, west].some(Number.isNaN)) {
    const c = CITIES[city];
    const dLat = 0.03, dLon = 0.03 / Math.cos((c.center[1] * Math.PI) / 180) * 1.4;
    south = c.center[1] - dLat; north = c.center[1] + dLat;
    west = c.center[0] - dLon; east = c.center[0] + dLon;
  }
  if (south > north) [south, north] = [north, south];
  if (west > east) [west, east] = [east, west];
  if (south < -85 || north > 85 || west < -180 || east > 180) return null;
  if (north - south > 0.25 || east - west > 0.45) return null;
  const r = (x) => Math.round(x * 1000) / 1000; // ~100 m grid improves cache hits
  return { north: r(north), south: r(south), east: r(east), west: r(west) };
}

async function getJSON(url, timeoutMs) {
  const res = await fetch(url, {
    headers: { "user-agent": UA, accept: "application/json" },
    signal: AbortSignal.timeout(timeoutMs),
  });
  if (!res.ok) throw new Error(`upstream ${res.status}`);
  return res.json();
}

const MODE = {
  suburban: "suburban", subway: "subway", tram: "tram", bus: "bus", ferry: "ferry",
  regional: "regional", express: "regional",
  SUBURBAN: "suburban", SUBWAY: "subway", METRO: "subway", TRAM: "tram", BUS: "bus",
  FERRY: "ferry", REGIONAL_RAIL: "regional", REGIONAL_FAST_RAIL: "regional",
  HIGHSPEED_RAIL: "regional", LONG_DISTANCE: "regional", NIGHT_RAIL: "regional", COACH: "bus",
};

function berlinVehicles(data) {
  const out = [];
  for (const m of data.movements || []) {
    const lat = m.location?.latitude, lon = m.location?.longitude;
    if (!Number.isFinite(lat) || !Number.isFinite(lon)) continue;
    const line = m.line || {};
    const ahead = (m.nextStopovers || []).filter((s) => s.stop?.name);
    // The first radar stopover can be the stop the trip started from (no arrival).
    // The destination is the last one; it lies ahead in the direction of travel.
    const next = ahead.find((s) => s.arrival != null) || ahead[0];
    const dest = ahead.length > 1 ? ahead[ahead.length - 1] : null;
    const delay = next ? (next.departureDelay ?? next.arrivalDelay) : null;
    out.push({
      id: m.tripId || `${line.name}@${lat},${lon}`,
      tripId: m.tripId || null,
      lat, lon,
      line: line.name || line.productName || "?",
      mode: MODE[line.product] || "other",
      product: line.productName || line.product || "",
      direction: m.direction || "",
      color: line.color?.bg || null,
      textColor: line.color?.fg || null,
      nextStop: next?.stop?.name || null,
      nextLat: Number.isFinite(next?.stop?.location?.latitude) ? next.stop.location.latitude : null,
      nextLon: Number.isFinite(next?.stop?.location?.longitude) ? next.stop.location.longitude : null,
      destLat: Number.isFinite(dest?.stop?.location?.latitude) ? dest.stop.location.latitude : null,
      destLon: Number.isFinite(dest?.stop?.location?.longitude) ? dest.stop.location.longitude : null,
      delay: Number.isFinite(delay) ? delay : null,
    });
  }
  return out;
}

// Route shapes for Berlin rail vehicles, from the same /trips endpoint the iOS app
// uses to hydrate movement paths. Radar itself only returns positions. Shapes are
// cached per trip, thinned to ~4 m spacing and rounded to ~1 m.
const tripShapes = new Map(); // tripId -> [[lon, lat], ...]
const TRIP_BASE = { bvg: "https://v6.bvg.transport.rest/trips/", vbb: "https://v6.vbb.transport.rest/trips/" };

function shapePoints(polyline) {
  const pts = [];
  for (const f of polyline?.features || []) {
    if (f.geometry?.type !== "Point") continue;
    const [lon, lat] = f.geometry.coordinates || [];
    if (Number.isFinite(lat) && Number.isFinite(lon)) pts.push([lon, lat]);
  }
  const out = [];
  const kx = 111320 * Math.cos(((pts[0]?.[1] ?? 52.5) * Math.PI) / 180);
  for (const p of pts) {
    const last = out[out.length - 1];
    if (last && Math.hypot((p[0] - last[0]) * kx, (p[1] - last[1]) * 110540) < 4) continue;
    out.push(p);
  }
  const end = pts[pts.length - 1];
  if (end && out[out.length - 1] !== end) out.push(end);
  return out.map(([lon, lat]) => [Math.round(lon * 1e5) / 1e5, Math.round(lat * 1e5) / 1e5]);
}

async function attachShapes(result) {
  const rail = result.vehicles.filter((v) => v.tripId && v.mode !== "bus" && v.mode !== "ferry");
  const missing = [...new Set(rail.map((v) => v.tripId))].filter((id) => !tripShapes.has(id));
  const base = TRIP_BASE[result.source] || TRIP_BASE.bvg;
  let cursor = 0;
  const worker = async () => {
    while (cursor < missing.length && cursor < 48) {
      const id = missing[cursor++];
      try {
        const trip = await getJSON(base + encodeURIComponent(id) + "?polyline=true&stopovers=false", 4000);
        const pts = shapePoints(trip.trip?.polyline ?? trip.polyline);
        if (pts.length >= 2) tripShapes.set(id, pts);
      } catch {}
    }
  };
  await Promise.all(Array.from({ length: Math.min(8, missing.length) }, worker));
  if (tripShapes.size > 3000) tripShapes.clear();
  for (const v of rail) {
    const pts = tripShapes.get(v.tripId);
    if (pts) v.path = pts;
  }
}

// Google encoded polyline decoder (precision 5), as in EuropeTransit.swift shape().
export function decodePolyline(str, scale = 1e5) {
  const pts = [];
  let i = 0, lat = 0, lon = 0;
  const delta = () => {
    let result = 0, shift = 0, b;
    do {
      b = str.charCodeAt(i++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20 && i <= str.length);
    return result & 1 ? ~(result >> 1) : result >> 1;
  };
  while (i < str.length) {
    lat += delta();
    lon += delta();
    pts.push([lat / scale, lon / scale]);
  }
  return pts;
}

function along(pts, f) {
  if (pts.length === 1 || f <= 0) return { p: pts[0], h: pts.length > 1 ? bearing(pts[0], pts[1]) : null };
  if (f >= 1) return { p: pts[pts.length - 1], h: bearing(pts[pts.length - 2], pts[pts.length - 1]) };
  const seg = [];
  let total = 0;
  for (let k = 1; k < pts.length; k++) {
    const dy = pts[k][0] - pts[k - 1][0];
    const dx = (pts[k][1] - pts[k - 1][1]) * Math.cos((pts[k][0] * Math.PI) / 180);
    const d = Math.hypot(dx, dy);
    seg.push(d); total += d;
  }
  let target = f * total;
  for (let k = 0; k < seg.length; k++) {
    if (target <= seg[k] || k === seg.length - 1) {
      const t = seg[k] > 0 ? Math.min(1, target / seg[k]) : 0;
      const a = pts[k], b = pts[k + 1];
      return { p: [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t], h: bearing(a, b) };
    }
    target -= seg[k];
  }
  return { p: pts[pts.length - 1], h: null };
}

function bearing(a, b) {
  const toRad = Math.PI / 180;
  const y = Math.sin((b[1] - a[1]) * toRad) * Math.cos(b[0] * toRad);
  const x = Math.cos(a[0] * toRad) * Math.sin(b[0] * toRad) -
    Math.sin(a[0] * toRad) * Math.cos(b[0] * toRad) * Math.cos((b[1] - a[1]) * toRad);
  return Math.round(((Math.atan2(y, x) * 180) / Math.PI + 360) % 360);
}

export function motisVehicles(segments, nowMs) {
  const byTrip = new Map();
  for (const s of segments || []) {
    const mode = MODE[s.mode];
    if (!mode) continue; // skip airplanes etc.
    const trip = s.trips?.[0];
    if (!trip) continue;
    const dep = Date.parse(s.departure), arr = Date.parse(s.arrival);
    if (!Number.isFinite(dep) || !Number.isFinite(arr)) continue;
    // Prefer the segment the trip is currently travelling.
    const active = dep <= nowMs && nowMs <= arr;
    const prev = byTrip.get(trip.tripId);
    if (prev && !(active && !prev.active)) continue;
    if (!active && prev) continue;
    let pts = s.polyline ? decodePolyline(s.polyline) : [];
    if (pts.length < 2) {
      if (!s.from || !s.to) continue;
      pts = [[s.from.lat, s.from.lon], [s.to.lat, s.to.lon]];
    }
    byTrip.set(trip.tripId, { s, trip, dep, arr, pts, active, mode });
  }
  const out = [];
  for (const [id, t] of byTrip) {
    const f = t.arr > t.dep ? (nowMs - t.dep) / (t.arr - t.dep) : 1;
    const { p, h } = along(t.pts, Math.max(0, Math.min(1, f)));
    const sched = Date.parse(t.s.scheduledArrival);
    const delay = Number.isFinite(sched) ? Math.round((t.arr - sched) / 1000) : null;
    out.push({
      id,
      lat: Math.round(p[0] * 1e6) / 1e6,
      lon: Math.round(p[1] * 1e6) / 1e6,
      heading: h,
      path: t.pts.length > 1 ? t.pts.map(([lat, lon]) => [Math.round(lon * 1e5) / 1e5, Math.round(lat * 1e5) / 1e5]) : undefined,
      line: t.trip.displayName || "?",
      mode: t.mode,
      product: t.s.mode,
      direction: "",
      nextStop: t.s.to?.name || null,
      fromStop: t.s.from?.name || null,
      color: t.s.routeColor ? `#${String(t.s.routeColor).replace("#", "")}` : null,
      textColor: t.s.routeTextColor ? `#${String(t.s.routeTextColor).replace("#", "")}` : null,
      delay: t.s.realTime ? delay : null,
      realTime: !!t.s.realTime,
    });
  }
  return out;
}

async function berlin(box) {
  const q = `?north=${box.north}&west=${box.west}&south=${box.south}&east=${box.east}&results=256&duration=30&frames=0&polylines=false&language=en&pretty=false`;
  const errors = [];
  // Same order and timeouts as the app: BVG (8 s), then VBB (6 s).
  for (const [source, base, timeout] of [["bvg", BVG, 8000], ["vbb", VBB, 6000]]) {
    try {
      const data = await getJSON(base + q, timeout);
      const updated = data.realtimeDataUpdatedAt;
      if (Number.isFinite(updated)) {
        const age = Date.now() / 1000 - updated;
        if (age > 300 || age < -60) throw new Error("stale realtime data");
      }
      const result = {
        ok: true, city: "berlin", source, estimated: false,
        label: source === "bvg" ? "Live BVG" : "Live VBB",
        updatedAt: Number.isFinite(updated) ? new Date(updated * 1000).toISOString() : null,
        vehicles: berlinVehicles(data),
        failover: errors.length ? errors : undefined,
      };
      await attachShapes(result);
      return result;
    } catch (e) {
      errors.push(`${source}: ${e.name === "TimeoutError" ? "timeout" : e.message}`);
    }
  }
  return { ok: false, city: "berlin", source: null, label: "Offline", errors, vehicles: [] };
}

async function europe(city, box) {
  const now = Date.now();
  const end = new Date(Math.ceil((now + 90000) / 60000) * 60000).toISOString();
  const zoom = box.north - box.south > 0.06 ? 13 : 16;
  const url = `${MOTIS}?min=${box.south},${box.west}&max=${box.north},${box.east}&zoom=${zoom}&precision=5&startTime=${new Date(now).toISOString()}&endTime=${end}`;
  try {
    const segments = await getJSON(url, 10000);
    if (!Array.isArray(segments)) throw new Error("unexpected response");
    return {
      ok: true, city, source: "transitous", estimated: true, label: "Estimated",
      updatedAt: new Date(now).toISOString(),
      vehicles: motisVehicles(segments, now).filter(
        (v) => v.lat >= box.south && v.lat <= box.north && v.lon >= box.west && v.lon <= box.east,
      ),
    };
  } catch (e) {
    return { ok: false, city, source: null, label: "Offline", errors: [`transitous: ${e.name === "TimeoutError" ? "timeout" : e.message}`], vehicles: [] };
  }
}

async function radar(request, ctx, url) {
  const city = (url.searchParams.get("city") || "berlin").toLowerCase();
  if (!CITIES[city]) return json({ ok: false, error: "unknown city", cities: Object.keys(CITIES) }, 400);
  const box = parseBox(url.searchParams, city);
  if (!box) return json({ ok: false, error: "invalid or too large bounding box" }, 400);

  const key = new URL(`https://routivio-cache.internal/api/radar?city=${city}&n=${box.north}&s=${box.south}&e=${box.east}&w=${box.west}`);
  const cache = caches.default;
  const hit = await cache.match(key);
  if (hit) {
    const r = new Response(hit.body, hit);
    r.headers.set("x-routivio-cache", "hit");
    return r;
  }
  const result = CITIES[city].source === "radar" ? await berlin(box) : await europe(city, box);
  result.bbox = box;
  result.count = result.vehicles.length;
  result.fetchedAt = new Date().toISOString();
  const res = json(result, result.ok ? 200 : 502, {
    "cache-control": `public, max-age=${result.ok ? CACHE_OK : CACHE_ERR}`,
    "x-routivio-cache": "miss",
  });
  if (result.ok) ctx.waitUntil(cache.put(key, res.clone()));
  return res;
}

export async function sharedTransit(params, fetchData = fetch) {
  const kind = params.get("view");
  const id = params.get("id") || "";
  if (!["stop", "trip", "vehicle"].includes(kind) || !id || id.length > 300 ||
      /[\u0000-\u001f\u007f]/.test(id) || id === "." || id === "..") {
    return json({ error: "Invalid share link" }, 400);
  }
  const european = id.startsWith("eu:");
  const bvg = kind !== "stop" && id.startsWith("bvg:");
  const key = european ? id.slice(3) : bvg ? id.slice(4) : id;
  if (!key || key === "." || key === ".." || (kind === "stop" && !european && !/^900[0-9]{6}$/.test(key))) {
    return json({ error: "Unsupported transit ID" }, 400);
  }
  const url = european
    ? new URL(kind === "stop" ? "https://api.transitous.org/api/v6/stoptimes" : "https://api.transitous.org/api/v6/trip")
    : new URL(kind === "stop"
      ? "https://v6.vbb.transport.rest/stops/" + encodeURIComponent(key) + "/departures"
      : "https://v6." + (bvg ? "bvg" : "vbb") + ".transport.rest/trips/" + encodeURIComponent(key));
  if (european) url.searchParams.set(kind === "stop" ? "stopId" : "tripId", key);
  if (kind === "stop") url.searchParams.set(european ? "n" : "results", "15");
  else if (!european) url.searchParams.set("stopovers", "true");
  try {
    const response = await fetchData(url, {
      signal: AbortSignal.timeout(8000),
      headers: { "User-Agent": "Routivio (https://github.com/chandrasekar-r/Routivio)", Accept: "application/json" }
    });
    if (!response.ok) return json({ error: "Transit data unavailable" }, 502);
    const data = await response.json();
    if (kind === "stop") {
      const events = (european ? data.stopTimes : data.departures) ?? [];
      return json({
        title: events[0]?.stop?.name ?? events[0]?.place?.name ?? "Departures",
        rows: events.map(event => {
          const cancelled = !!(event.cancelled || event.tripCancelled || event.place?.cancelled);
          const live = event.when ?? event.place?.departure;
          const planned = event.plannedWhen ?? event.place?.scheduledDeparture;
          return {
            text: [event.line?.name ?? event.displayName, event.direction ?? event.headsign].filter(Boolean).join(" · "),
            time: cancelled ? planned ?? live : live ?? planned,
            cancelled
          };
        })
      });
    }
    const trip = european ? data.legs?.[0] : data.trip;
    if (!trip) return json({ error: "Trip unavailable" }, 404);
    const position = trip.currentLocation;
    const stops = european ? [trip.from, ...(trip.intermediateStops ?? []), trip.to] : trip.stopovers ?? [];
    return json({
      title: [trip.line?.name ?? trip.displayName, trip.direction ?? trip.headsign].filter(Boolean).join(" · ") || "Trip",
      position: Number.isFinite(position?.latitude) && Number.isFinite(position?.longitude)
        ? { lat: position.latitude, lon: position.longitude } : null,
      rows: stops.filter(Boolean).slice(0, 100).map(stop => ({
        text: stop.stop?.name ?? stop.name ?? "Stop",
        time: stop.departure ?? stop.arrival ?? stop.plannedDeparture ?? stop.scheduledDeparture,
        cancelled: !!(stop.cancelled || trip.cancelled)
      }))
    });
  } catch {
    return json({ error: "Transit data unavailable" }, 502);
  }
}

export async function handle(request, env, ctx, serveStatic) {
  const url = new URL(request.url);
    if (url.pathname === "/api/radar") {
      if (request.method !== "GET" && request.method !== "HEAD") return json({ ok: false, error: "method not allowed" }, 405);
      return radar(request, ctx, url);
    }
    if (url.pathname === "/api/shared") {
      if (request.method !== "GET") return json({error: "Method not allowed"}, 405);
      return sharedTransit(url.searchParams);
    }
    if (url.pathname === "/api/cities") {
      return json(Object.entries(CITIES).map(([id, c]) => ({ id, ...c })));
    }
    if (url.pathname.startsWith("/api/")) return json({ ok: false, error: "not found" }, 404);
    return serveStatic(request, url, env);
}
