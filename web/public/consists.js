/* Routivio web: true-to-scale multi-car consists for trains and trams.
   The radar API returns positions only, so each train keeps a short trail of the
   positions it has actually been drawn at and lays its trailing cars back along
   that trail. On a curve the trail bends, so the cars bend with it. Before a
   vehicle has moved far enough, the missing length continues straight behind
   its heading. Pure geometry lives in RoutivioConsists.layout for testing. */
(function (root) {
  "use strict";

  /* Real rolling-stock dimensions in metres. Sources are noted per entry; cities or
     modes without a verified spec use a clearly named generic default. */
  const STOCK = {
    // Bombardier Flexity Berlin, strassenbahn-online.de "Technische Daten: Bombardier -
    // FLEXITY Berlin": 5-part F6E/F6Z length (car body) 30,800 mm, 7-part F8E/F8Z
    // 40,000 mm, width 2,400 mm. MetroTram lines (M1-M17) mostly run 7-part cars.
    tramBerlinMetro: { name: "Flexity Berlin 7-part", cars: 7, length: 40.0 / 7, width: 2.4, gap: 0.5, joint: "articulation" },
    tramBerlin: { name: "Flexity Berlin 5-part", cars: 5, length: 30.8 / 5, width: 2.4, gap: 0.5, joint: "articulation" },
    // Small profile (Kleinprofil, U1-U4): BVG Class HK, Wikipedia "BVG Class HK":
    // width 2.3 m, car length 12.63 m (13.165 m end cars), 4 cars per set; two sets coupled.
    subwaySmall: { name: "U-Bahn Kleinprofil (HK)", cars: 8, length: 12.63, width: 2.3, gap: 0.6, joint: "coupling" },
    // Large profile (Grossprofil, U5-U9): BVG Class H, Wikipedia "BVG Class H":
    // width 2.65 m, car length 16.45 m (16.47 m end cars), 6 cars per set.
    subwayLarge: { name: "U-Bahn Grossprofil (H)", cars: 6, length: 16.46, width: 2.65, gap: 0.6, joint: "coupling" },
    // Berlin S-Bahn DB Class 481/482, Wikipedia "DBAG Class 481": quarter train (2 cars)
    // 36.8 m, width 3,000 mm (outer frame); two half-trains form an 8-car Vollzug.
    // Class 483/484: 2-car unit 36.8 m, 4-car unit 73.6 m.
    suburbanBerlin: { name: "S-Bahn BR 481/483/484", cars: 8, length: 18.4, width: 3.0, gap: 0.8, joint: "coupling" },
    // Regional double-deck coaches: Bombardier double-deck coach, CFL fleet data
    // "Doppelstockwagen": overall length 26.80 m, width 2.784 m.
    regionalBerlin: { name: "Regional double-deck coach", cars: 5, length: 26.8, width: 2.784, gap: 0.9, joint: "coupling" },
    // Generic defaults for Transitous cities without a verified spec (placeholders).
    tram: { name: "Generic tram (default)", cars: 5, length: 6.6, width: 2.4, gap: 0.5, joint: "articulation" },
    subway: { name: "Generic metro (default)", cars: 6, length: 16.0, width: 2.65, gap: 0.6, joint: "coupling" },
    suburban: { name: "Generic suburban train (default)", cars: 6, length: 20.0, width: 3.0, gap: 0.8, joint: "coupling" },
    regional: { name: "Generic regional train (default)", cars: 5, length: 26.4, width: 2.8, gap: 0.9, joint: "coupling" },
    other: { name: "Generic regional train (default)", cars: 5, length: 26.4, width: 2.8, gap: 0.9, joint: "coupling" },
  };

  function stockFor(mode, line, berlin) {
    if (mode === "tram") return berlin ? (/^M/i.test(line || "") ? STOCK.tramBerlinMetro : STOCK.tramBerlin) : STOCK.tram;
    if (mode === "subway") {
      if (!berlin) return STOCK.subway;
      const n = String(line || "").toUpperCase().replace(/^U/, "").match(/^\d/);
      return n && "1234".includes(n[0]) ? STOCK.subwaySmall : STOCK.subwayLarge;
    }
    if (mode === "suburban") return berlin ? STOCK.suburbanBerlin : STOCK.suburban;
    if (mode === "regional" || mode === "other") return berlin ? STOCK.regionalBerlin : STOCK.regional;
    return null; // buses, ferries stay single badges
  }

  function carsFor(mode) { const s = stockFor(mode, "", false); return s ? s.cars : 1; }

  // Distance from the centre of the lead car to the centre of car k, metres.
  function offsetOf(stock, k) { return k * (stock.length + stock.gap); }

  // Minimum drawn car length in CSS pixels; below it the consist is enlarged
  // uniformly so proportions between modes stay true.
  const MIN_CAR_PX = 11;
  const MIN_ZOOM = 13.5;
  const TRAIL_M = 420;

  function dist(a, b) { return Math.hypot(b.x - a.x, b.y - a.y); }

  /* Lay out cars along a trail.
     trail: screen points ordered oldest -> newest; the last point is the lead.
     offsets: distance of each car behind the lead, same units, lead first (0).
     heading: fallback direction of travel in radians (screen, 0 = up/north, clockwise).
     Returns [{x, y, angle}] lead first; angle is the car's direction of travel. */
  function layout(trail, offsets, heading) {
    const lead = trail[trail.length - 1];
    const pts = [];
    for (let i = trail.length - 1; i >= 0; i--) {
      const p = trail[i];
      if (pts.length && dist(pts[pts.length - 1].p, p) < 0.01) continue;
      pts.push({ p, d: pts.length ? pts[pts.length - 1].d + dist(pts[pts.length - 1].p, p) : 0 });
    }
    let dir = heading;
    if (pts.length > 1) {
      const a = pts[1].p, b = pts[0].p;
      dir = Math.atan2(b.x - a.x, a.y - b.y);
    }
    if (dir == null) dir = 0;
    const out = [{ x: lead.x, y: lead.y, angle: dir }];
    const total = pts.length ? pts[pts.length - 1].d : 0;
    for (let k = 1; k < offsets.length; k++) {
      const target = offsets[k];
      if (target <= total && pts.length > 1) {
        let j = 1;
        while (j < pts.length - 1 && pts[j].d < target) j++;
        const a = pts[j - 1], b = pts[j];
        const f = b.d > a.d ? (target - a.d) / (b.d - a.d) : 0;
        out.push({ x: a.p.x + (b.p.x - a.p.x) * f, y: a.p.y + (b.p.y - a.p.y) * f,
                   angle: Math.atan2(a.p.x - b.p.x, b.p.y - a.p.y) });
      } else {
        const oldest = pts.length ? pts[pts.length - 1] : { p: lead, d: 0 };
        let back = dir;
        if (pts.length > 1) {
          const a = oldest.p, b = pts[pts.length - 2].p;
          back = Math.atan2(b.x - a.x, a.y - b.y);
        }
        const over = target - oldest.d;
        // Behind the direction of travel: opposite of (sin, -cos).
        out.push({ x: oldest.p.x - Math.sin(back) * over, y: oldest.p.y + Math.cos(back) * over, angle: back });
      }
    }
    return out;
  }

  // Metres per CSS pixel at a latitude and zoom for Web Mercator 512 px tiles (MapLibre).
  function metersPerPixel(lat, zoom) {
    return (78271.51696 * Math.cos((lat * Math.PI) / 180)) / Math.pow(2, zoom);
  }

  /* SVG drawing of one car, top view, nose pointing up. Units: pixels. */
  function carSVG(stock, mode, berlin, k, count, w, len, detail) {
    const articulated = stock.joint === "articulation";
    const frontCab = k === 0;
    const rearCab = k === count - 1;
    const livery = liveryFor(mode, berlin);
    const W = 100, L = Math.max(40, Math.round(100 * len / w));
    const taper = Math.min(L * 0.2, 42), nose = 26;
    const f = frontCab ? nose : 0, r = rearCab ? nose : 0;
    const ft = frontCab ? taper : 6, rt = rearCab ? taper : 6;
    const path = "M" + f + ",0 L" + (W - f) + ",0 Q" + W + ",0 " + W + "," + ft +
      " L" + W + "," + (L - rt) + " Q" + W + "," + L + " " + (W - r) + "," + L +
      " L" + r + "," + L + " Q0," + L + " 0," + (L - rt) +
      " L0," + ft + " Q0,0 " + f + ",0 Z";
    let inner = '<path d="' + path + '" fill="' + livery.body + '" stroke="#0b0f14" stroke-width="4" stroke-linejoin="round"/>';
    // Livery band along the lower body sides.
    if (detail) {
      const top = frontCab ? taper + 6 : 8, bottom = rearCab ? L - taper - 6 : L - 8;
      const span = Math.max(10, bottom - top);
      const n = Math.max(2, Math.round(span / 34));
      const step = span / n;
      for (let i = 0; i < n; i++) {
        const y = top + i * step + step * 0.18;
        inner += '<rect x="7" y="' + y.toFixed(1) + '" width="13" height="' + (step * 0.62).toFixed(1) + '" rx="3" fill="#0b1622"/>';
        inner += '<rect x="80" y="' + y.toFixed(1) + '" width="13" height="' + (step * 0.62).toFixed(1) + '" rx="3" fill="#0b1622"/>';
      }
      if (mode === "regional" || mode === "other") {
        for (let i = 0; i < n; i++) {
          const y = top + i * step + step * 0.18;
          inner += '<rect x="30" y="' + y.toFixed(1) + '" width="40" height="' + (step * 0.62).toFixed(1) + '" rx="3" fill="#0b1622cc"/>';
        }
      }
      if (frontCab) inner += '<path d="M' + (f + 8) + ',9 L' + (W - f - 8) + ',9 L' + (W - 14) + ',' + (taper * 0.75).toFixed(1) + ' L14,' + (taper * 0.75).toFixed(1) + ' Z" fill="#0b1622"/>';
      if (rearCab && !frontCab) inner += '<rect x="16" y="' + (L - taper * 0.75).toFixed(1) + '" width="68" height="' + (taper * 0.45).toFixed(1) + '" rx="4" fill="#0b1622"/>';
    } else if (frontCab) {
      inner += '<rect x="18" y="8" width="64" height="' + Math.max(6, taper * 0.4).toFixed(1) + '" rx="3" fill="#0b1622"/>';
    }
    return '<svg viewBox="0 0 ' + W + ' ' + L + '" width="100%" height="100%" preserveAspectRatio="none" aria-hidden="true">' + inner + '</svg>';
  }

  // Operator liveries: BVG yellow for U-Bahn and trams, S-Bahn Berlin bordeaux red
  // with ochre, DB Regio red for regional trains. Non-Berlin fleets keep their
  // mode colour from the feed where available.
  function liveryFor(mode, berlin) {
    if (mode === "suburban" && berlin) return { body: "#8c1d30", band: "#dba83f" };
    if (mode === "regional" || mode === "other") return { body: "#cc1219", band: "#e0e0e0" };
    if ((mode === "subway" || mode === "tram") && berlin) return { body: "#f7cc17", band: "#1e1e1e" };
    if (mode === "subway") return { body: "#3b7ddd", band: null };
    if (mode === "tram") return { body: "#d9534f", band: null };
    return { body: "#3f9d5a", band: null };
  }

  function create(map, cityOf) {
    const states = new WeakMap();
    let pending = false;

    function state(m) {
      let s = states.get(m);
      if (!s) { s = { trail: [], heading: null, cars: [], joints: [], sig: "" }; states.set(m, s); }
      return s;
    }

    function record(m) {
      const s = state(m);
      const ll = m.marker.getLngLat();
      const last = s.trail[s.trail.length - 1];
      if (last && Math.abs(last.lng - ll.lng) < 1e-7 && Math.abs(last.lat - ll.lat) < 1e-7) return;
      if (last) {
        const a = map.project(last), b = map.project(ll);
        const moved = Math.hypot(b.x - a.x, b.y - a.y) * metersPerPixel(ll.lat, map.getZoom());
        if (moved > 1.5) s.heading = Math.atan2(b.x - a.x, a.y - b.y);
        if (moved > 600) s.trail = [];
      }
      s.trail.push({ lng: ll.lng, lat: ll.lat });
      let length = 0;
      for (let i = s.trail.length - 1; i > 0; i--) {
        const a = map.project(s.trail[i - 1]), b = map.project(s.trail[i]);
        length += Math.hypot(b.x - a.x, b.y - a.y) * metersPerPixel(ll.lat, map.getZoom());
        if (length > TRAIL_M) { s.trail.splice(0, i - 1); break; }
      }
    }

    function clearCars(m, s) {
      for (const c of s.cars) c.remove();
      for (const c of s.joints) c.remove();
      s.cars = [];
      s.joints = [];
      if (s.lead) { s.lead.remove(); s.lead = null; }
      if (s.label) { s.label.remove(); s.label = null; m.el.textContent = m.data.line; }
      s.sig = "";
      m.el.classList.remove("consist");
    }

    function place(el, w, len) {
      el.style.width = w.toFixed(1) + "px";
      el.style.height = len.toFixed(1) + "px";
      el.style.marginLeft = (-w / 2).toFixed(1) + "px";
      el.style.marginTop = (-len / 2).toFixed(1) + "px";
    }

    function draw(m) {
      const berlin = cityOf ? cityOf() === "berlin" : true;
      const stock = stockFor(m.data.mode, m.data.line, berlin);
      const s = state(m);
      const zoom = map.getZoom();
      if (!stock || zoom < MIN_ZOOM || m.el.style.display === "none") {
        if (s.cars.length || s.lead) clearCars(m, s);
        return;
      }
      record(m);
      const ll = m.marker.getLngLat();
      const here = map.project(ll);
      const trail = s.trail.map((p) => { const q = map.project(p); return { x: q.x - here.x, y: q.y - here.y }; });
      if (!trail.length) trail.push({ x: 0, y: 0 });
      // True to scale, with a minimum drawn size when zoomed out.
      const pxPerM = 1 / metersPerPixel(ll.lat, zoom);
      const magnify = Math.max(1, MIN_CAR_PX / (stock.length * pxPerM));
      const scale = pxPerM * magnify;
      const w = stock.width * scale, len = stock.length * scale;
      const count = stock.cars;
      const offsets = [];
      for (let k = 0; k < count; k++) offsets.push(offsetOf(stock, k) * scale);
      const cars = layout(trail, offsets, s.heading);
      const bearing = (map.getBearing() * Math.PI) / 180;
      const detail = len >= 22;
      const sig = [count, w.toFixed(1), len.toFixed(1), detail, m.data.mode, berlin].join("|");
      if (sig !== s.sig || !s.lead) {
        clearCars(m, s);
        m.el.classList.add("consist");
        m.el.dataset.stock = stock.name;
        m.el.textContent = "";
        s.label = document.createElement("span");
        s.label.className = "ln";
        s.label.textContent = m.data.line;
        s.lead = document.createElement("span");
        s.lead.className = "car lead";
        s.lead.innerHTML = carSVG(stock, m.data.mode, berlin, 0, count, w, len, detail);
        place(s.lead, w, len);
        m.el.appendChild(s.lead);
        for (let k = 1; k < count; k++) {
          const car = document.createElement("span");
          car.className = "car";
          car.innerHTML = carSVG(stock, m.data.mode, berlin, k, count, w, len, detail);
          place(car, w, len);
          m.el.appendChild(car);
          s.cars.push(car);
          const joint = document.createElement("span");
          const articulated = stock.joint === "articulation";
          joint.className = "coupling" + (articulated ? " bellows" : "");
          const jw = articulated ? w * 0.8 : w * 0.3;
          const jh = Math.max(1.5, stock.gap * scale);
          joint.style.width = jw.toFixed(1) + "px";
          joint.style.height = jh.toFixed(1) + "px";
          joint.style.marginLeft = (-jw / 2).toFixed(1) + "px";
          joint.style.marginTop = (-jh / 2).toFixed(1) + "px";
          m.el.appendChild(joint);
          s.joints.push(joint);
        }
        m.el.appendChild(s.label);
        s.sig = sig;
      }
      for (let k = 1; k < count; k++) {
        const c = cars[k];
        s.cars[k - 1].style.transform = "translate(" + c.x.toFixed(1) + "px," + c.y.toFixed(1) + "px) rotate(" + (c.angle - bearing).toFixed(3) + "rad)";
        const prev = cars[k - 1];
        const ja = Math.atan2(c.x - prev.x, prev.y - c.y) - bearing;
        s.joints[k - 1].style.transform = "translate(" + ((c.x + prev.x) / 2).toFixed(1) + "px," + ((c.y + prev.y) / 2).toFixed(1) + "px) rotate(" + ja.toFixed(3) + "rad)";
      }
      s.lead.style.transform = "rotate(" + (cars[0].angle - bearing).toFixed(3) + "rad)";
      s.label.style.transform = "translate(-50%, calc(-50% - " + (len / 2 + 12).toFixed(1) + "px))";
    }

    function refreshAll(markers) {
      for (const m of markers.values()) draw(m);
    }

    function schedule(markers) {
      if (pending) return;
      pending = true;
      requestAnimationFrame(() => { pending = false; refreshAll(markers); });
    }

    return { draw, record, refreshAll, schedule, state };
  }

  const api = { stockFor, carsFor, offsetOf, layout, metersPerPixel, create, MIN_ZOOM };
  root.RoutivioConsists = api;
  globalThis.RoutivioConsists = api;
})(typeof window !== "undefined" ? window : globalThis);
