/* Routivio live map preview. Polls /api/radar and animates vehicles between updates. */
(function () {
  "use strict";
  const CITIES = {
    berlin: { center: [13.405, 52.52], zoom: 13.2, name: "Berlin" },
    vienna: { center: [16.3725, 48.2085], zoom: 13.4, name: "Vienna" },
    munich: { center: [11.5755, 48.1374], zoom: 13.2, name: "Munich" },
    zurich: { center: [8.5417, 47.3769], zoom: 13.2, name: "Zurich" },
  };
  const POLL_MS = 10000;
  const MIN_ZOOM = 11.5;
  const MODES = ["suburban", "subway", "tram", "bus", "regional", "ferry"];
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  const $ = (s) => document.querySelector(s);
  const statusEl = $("#status"), statusText = $("#status-text"), countEl = $("#count");
  const noteEl = $("#mapnote"), detail = $("#detail");

  let city = "berlin";
  const enabled = new Set(MODES);
  const markers = new Map(); // id -> {marker, el, from:[lon,lat], to:[lon,lat], t0, dur, data}
  let selected = null;
  let timer = null, inflight = null, reqSeq = 0;
  let lastGood = null; // {label, at}
  let animating = false;

  function setStatus(state, text) { statusEl.dataset.state = state; statusText.textContent = text; }
  function showNote(text) { noteEl.hidden = !text; noteEl.textContent = text || ""; }

  function unavailable(message) {
    setStatus("offline", "Map unavailable");
    showNote(message);
    countEl.textContent = "Map unavailable";
    document.querySelectorAll("[data-city], [data-mode]").forEach(b => { b.disabled = true; });
  }

  if (typeof maplibregl === "undefined") {
    unavailable("The map library could not be loaded. Reload to try again, or see the app screenshots below.");
    return;
  }

  let map;
  try {
    map = new maplibregl.Map({
      container: "livemap",
      style: "https://tiles.openfreemap.org/styles/positron",
      center: CITIES.berlin.center,
      zoom: CITIES.berlin.zoom,
      minZoom: 9,
      maxZoom: 18,
      cooperativeGestures: true,
      attributionControl: { compact: true },
    });
  } catch (error) {
    unavailable("This browser could not initialize the map. Try another browser or view the app screenshots below.");
    return;
  }
  map.addControl(new maplibregl.NavigationControl({ showCompass: false }), "top-right");
  window.__routivioMap = map; // for debugging / checks
  const consists = window.RoutivioConsists ? window.RoutivioConsists.create(map, () => city) : null;

  function boundsParam() {
    const b = map.getBounds();
    const f = (n) => n.toFixed(4);
    return "north=" + f(b.getNorth()) + "&south=" + f(b.getSouth()) + "&east=" + f(b.getEast()) + "&west=" + f(b.getWest());
  }

  function clearMarkers() {
    for (const m of markers.values()) m.marker.remove();
    markers.clear();
    const ferryControl = document.querySelector('[data-mode="ferry"]');
    if (ferryControl) ferryControl.hidden = true;
    closeDetail();
  }

  function visible(mode) { return enabled.has(mode) || (mode === "other" && enabled.has("regional")); }

  function applyFilters() {
    let shown = 0;
    for (const m of markers.values()) {
      const on = visible(m.data.mode);
      m.el.style.display = on ? "" : "none";
      if (on) shown++;
    }
    if (selected && !visible(markers.get(selected)?.data.mode)) closeDetail();
    return shown;
  }

  function fmtDelay(sec) {
    if (sec == null) return null;
    const m = Math.round(sec / 60);
    if (m === 0) return "On time";
    return m > 0 ? "+" + m + " min" : m + " min";
  }

  function openDetail(id) {
    const m = markers.get(id);
    if (!m) return;
    if (selected && markers.get(selected)) markers.get(selected).el.classList.remove("sel");
    selected = id;
    m.el.classList.add("sel");
    const d = m.data;
    const badge = $("#d-line");
    badge.textContent = d.line;
    badge.style.background = "";
    badge.style.color = "";
    badge.className = "badge " + d.mode;
    if (d.color) { badge.style.background = d.color; if (d.textColor) badge.style.color = d.textColor; }
    $("#d-product").textContent = productLabel(d);
    const dirRow = $("#d-dir-row");
    dirRow.hidden = !d.direction;
    $("#d-dir").textContent = d.direction || "";
    const nextRow = $("#d-next-row");
    nextRow.hidden = !d.nextStop;
    $("#d-next").textContent = d.nextStop || "";
    const delay = fmtDelay(d.delay);
    $("#d-delay-row").hidden = delay == null;
    $("#d-delay").textContent = delay || "";
    $("#d-src").textContent = city === "berlin"
      ? (lastGood ? lastGood.label : "") + " · approximate position supplied by the radar feed"
      : "Estimated from Transitous timetable and route shape" + (d.realTime ? " (with realtime delays)" : "");
    detail.hidden = false;
  }
  function closeDetail() {
    if (selected && markers.get(selected)) markers.get(selected).el.classList.remove("sel");
    selected = null;
    detail.hidden = true;
  }
  $("#detail-close").addEventListener("click", closeDetail);

  const PRODUCT = { suburban: "S-Bahn", subway: "U-Bahn", tram: "Tram", bus: "Bus", regional: "Regional", ferry: "Ferry" };
  function productLabel(d) {
    if (city === "berlin" && PRODUCT[d.mode]) return PRODUCT[d.mode];
    return (d.product || "").replace(/_/g, " ").toLowerCase().replace(/^\w/, (c) => c.toUpperCase()) || PRODUCT[d.mode] || "";
  }

  function makeMarker(v) {
    const el = document.createElement("button");
    el.type = "button";
    el.className = "veh " + v.mode;
    el.textContent = v.line;
    el.setAttribute("aria-label", productLabel(v) + " " + v.line + (v.direction ? " to " + v.direction : ""));
    if (v.color && /^#[0-9a-f]{3,8}$/i.test(v.color)) {
      el.style.background = v.color;
      el.style.setProperty("--veh-bg", v.color);
      if (v.textColor) { el.style.color = v.textColor; el.style.setProperty("--veh-fg", v.textColor); }
    }
    el.addEventListener("click", (e) => { e.stopPropagation(); openDetail(v.id); });
    const marker = new maplibregl.Marker({ element: el, anchor: "center" }).setLngLat([v.lon, v.lat]).addTo(map);
    return { marker, el };
  }

  function updateVehicles(list) {
    const now = performance.now();
    const seen = new Set();
    for (const v of list) {
      if (!Number.isFinite(v.lat) || !Number.isFinite(v.lon)) continue;
      seen.add(v.id);
      const to = [v.lon, v.lat];
      let m = markers.get(v.id);
      if (!m) {
        const made = makeMarker(v);
        m = { ...made, from: to, to, t0: now, dur: 0, data: v };
        markers.set(v.id, m);
      } else {
        const cur = m.marker.getLngLat();
        m.from = [cur.lng, cur.lat];
        m.to = to;
        m.t0 = now;
        m.dur = reduceMotion ? 0 : POLL_MS * 0.9;
        // Keep the route shape if a later update arrives without one.
        if (!v.path && m.data.path) v.path = m.data.path;
        if (m.data.line !== v.line) (m.el.querySelector(".ln") || m.el).textContent = v.line;
        if (m.data.mode !== v.mode) m.el.className = "veh " + v.mode + (m.el.classList.contains("sel") ? " sel" : "") + (m.el.classList.contains("consist") ? " consist" : "");
        m.data = v;
        if (m.dur === 0) m.marker.setLngLat(to);
        if (consists) consists.draw(m);
      }
    }
    for (const [id, m] of markers) {
      if (!seen.has(id)) { m.marker.remove(); markers.delete(id); if (selected === id) closeDetail(); }
    }
    if (selected && markers.has(selected)) openDetail(selected);
    const ferryControl = document.querySelector('[data-mode="ferry"]');
    if (ferryControl) ferryControl.hidden = !list.some(v => v.mode === "ferry");
    applyFilters();
    if (consists) consists.refreshAll(markers);
    if (!animating) { animating = true; requestAnimationFrame(tick); }
  }

  function tick(t) {
    let active = false;
    for (const m of markers.values()) {
      if (m.dur <= 0) continue;
      const f = Math.min(1, (t - m.t0) / m.dur);
      const e = f; // linear between reported positions
      m.marker.setLngLat([m.from[0] + (m.to[0] - m.from[0]) * e, m.from[1] + (m.to[1] - m.from[1]) * e]);
      if (consists) consists.draw(m);
      if (f >= 1) m.dur = 0; else active = true;
    }
    if (active) requestAnimationFrame(tick); else animating = false;
  }

  function schedule(ms) {
    clearTimeout(timer);
    if (document.hidden) return;
    timer = setTimeout(refresh, ms);
  }

  async function refresh() {
    if (document.hidden) return;
    if (map.getZoom() < MIN_ZOOM) {
      clearMarkers();
      setStatus("loading", "Zoom in");
      showNote("Zoom in to load vehicles.");
      countEl.textContent = "";
      schedule(POLL_MS);
      return;
    }
    const seq = ++reqSeq;
    if (inflight) inflight.abort();
    inflight = new AbortController();
    const timeout = setTimeout(() => inflight && inflight.abort(), 20000);
    const forCity = city;
    try {
      const res = await fetch("/api/radar?city=" + forCity + "&" + boundsParam(), { signal: inflight.signal, headers: { accept: "application/json" } });
      const data = await res.json().catch(() => null);
      if (seq !== reqSeq || forCity !== city) return;
      if (!res.ok || !data || !data.ok) throw new Error("upstream unavailable");
      updateVehicles(data.vehicles || []);
      showNote(data.count === 0 ? "No vehicles reported in this area right now." : "");
      if (data.source === "bvg") setStatus("bvg", "Live BVG");
      else if (data.source === "vbb") setStatus("vbb", "Live VBB · backup feed");
      else setStatus("est", "Estimated · Transitous");
      lastGood = { label: data.label, at: Date.now() };
      const shown = applyFilters();
      countEl.textContent = shown + " of " + data.count + " vehicles shown · updated " + new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" });
      window.__routivioLast = { city: forCity, source: data.source, count: data.count, label: data.label };
    } catch (e) {
      if (seq !== reqSeq) return;
      if (markers.size && lastGood) {
        setStatus("last", "Last known · " + lastGood.label);
        showNote("Refresh failed. Showing last known positions while retrying.");
      } else {
        setStatus("offline", "Offline · retrying");
        showNote("Live data is unavailable right now. Retrying shortly.");
      }
    } finally {
      clearTimeout(timeout);
      if (seq === reqSeq) schedule(POLL_MS);
    }
  }

  function selectCity(next) {
    if (!CITIES[next] || next === city) return;
    city = next;
    lastGood = null;
    document.querySelectorAll("[data-city]").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.city === city)));
    clearMarkers();
    setStatus("loading", "Loading…");
    showNote("");
    countEl.textContent = "";
    const c = CITIES[city];
    map.jumpTo({ center: c.center, zoom: c.zoom });
    refresh();
    const u = new URL(location.href);
    if (city === "berlin") u.searchParams.delete("city"); else u.searchParams.set("city", city);
    history.replaceState(null, "", u.pathname + u.search + u.hash);
  }

  document.querySelectorAll("[data-city]").forEach((b) => b.addEventListener("click", () => selectCity(b.dataset.city)));
  document.querySelectorAll("[data-mode]").forEach((b) => b.addEventListener("click", () => {
    const mode = b.dataset.mode;
    if (enabled.has(mode)) enabled.delete(mode); else enabled.add(mode);
    b.setAttribute("aria-pressed", String(enabled.has(mode)));
    const shown = applyFilters();
    if (consists) consists.refreshAll(markers);
    if (window.__routivioLast) countEl.textContent = shown + " of " + markers.size + " vehicles shown";
  }));

  let moveTimer = null;
  // Car layout is in screen pixels, so zoom, rotate and filter changes redraw consists.
  if (consists) {
    map.on("zoom", () => consists.schedule(markers));
    map.on("rotate", () => consists.schedule(markers));
  }
  map.on("moveend", () => { clearTimeout(moveTimer); moveTimer = setTimeout(refresh, 400); });
  map.on("click", closeDetail);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) refresh(); else clearTimeout(timer); });

  map.on("load", () => {
    const q = new URL(location.href).searchParams.get("city");
    if (q && CITIES[q] && q !== "berlin") selectCity(q); else refresh();
  });
  // If the style fails to load, still try to fetch data so the status reflects the feed.
  map.on("error", (e) => { if (e && e.error && /style/i.test(String(e.error.message || ""))) {
    if (!map.loaded()) setStatus("offline", "Map tiles unavailable");
    showNote("Map tiles could not be loaded. Try reloading or view the app screenshots below.");
  } });
})();
