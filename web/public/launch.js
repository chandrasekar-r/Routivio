/* Routivio launch page: hero motion backdrop, scroll-scrubbed showcase, reveals, device tilt. */
(function () {
  "use strict";
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const clamp = (x, a, b) => Math.max(a, Math.min(b, x));
  const lerp = (a, b, t) => a + (b - a) * t;

  /* ---------- nav ---------- */
  const nav = document.getElementById("nav");
  const onNav = () => nav.classList.toggle("scrolled", window.scrollY > 24);
  window.addEventListener("scroll", onNav, { passive: true });
  onNav();

  /* ---------- reveals ---------- */
  const reveals = document.querySelectorAll(".reveal");
  if ("IntersectionObserver" in window && !reduce) {
    const io = new IntersectionObserver((entries) => {
      for (const e of entries) if (e.isIntersecting) { e.target.classList.add("in"); io.unobserve(e.target); }
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
    reveals.forEach((el) => io.observe(el));
  } else {
    reveals.forEach((el) => el.classList.add("in"));
  }

  /* ---------- hero backdrop: glowing transit lines with moving vehicles ---------- */
  (function hero() {
    const c = document.getElementById("hero-bg");
    if (!c) return;
    const ctx = c.getContext("2d");
    let W = 0, H = 0, dpr = 1, routes = [], raf = 0, running = false, visible = true;
    const COLORS = ["#ccff57", "#4aa8ff", "#ff5a52", "#b06cf0", "#3ddc84", "#ffb84a"];
    function build() {
      routes = [];
      const n = W < 700 ? 7 : 11;
      for (let i = 0; i < n; i++) {
        const y0 = (i + 0.5) / n * H + (Math.random() - 0.5) * H * 0.12;
        const pts = [];
        const segs = 6;
        let x = -W * 0.1, y = y0;
        pts.push([x, y]);
        for (let s = 0; s < segs; s++) {
          x += W * 1.2 / segs;
          const ny = y + (Math.random() - 0.5) * H * 0.22;
          // transit-map style: straight runs joined by 45-degree bends
          const mx = x - W * 0.06;
          pts.push([mx, y]);
          pts.push([mx + Math.abs(ny - y), ny]);
          y = ny;
        }
        pts.push([W * 1.1, y]);
        const vehicles = [];
        const k = 1 + Math.floor(Math.random() * 3);
        for (let v = 0; v < k; v++) vehicles.push({ t: Math.random(), speed: 0.0009 + Math.random() * 0.0014 });
        routes.push({ pts, color: COLORS[i % COLORS.length], vehicles, width: 1.2 + Math.random() * 1.6 });
      }
    }
    function pointAt(pts, t) {
      const lens = [];
      let total = 0;
      for (let i = 1; i < pts.length; i++) { const d = Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]); lens.push(d); total += d; }
      let target = t * total;
      for (let i = 0; i < lens.length; i++) {
        if (target <= lens[i]) { const f = lens[i] ? target / lens[i] : 0; return [lerp(pts[i][0], pts[i + 1][0], f), lerp(pts[i][1], pts[i + 1][1], f)]; }
        target -= lens[i];
      }
      return pts[pts.length - 1];
    }
    function resize() {
      dpr = Math.min(window.devicePixelRatio || 1, 2);
      W = c.clientWidth; H = c.clientHeight;
      c.width = Math.round(W * dpr); c.height = Math.round(H * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      build();
      draw(false);
    }
    function draw(advance) {
      ctx.clearRect(0, 0, W, H);
      for (const r of routes) {
        ctx.beginPath();
        r.pts.forEach((p, i) => (i ? ctx.lineTo(p[0], p[1]) : ctx.moveTo(p[0], p[1])));
        ctx.strokeStyle = r.color; ctx.globalAlpha = 0.16; ctx.lineWidth = r.width; ctx.lineJoin = "round";
        ctx.stroke();
        for (const v of r.vehicles) {
          if (advance) { v.t += v.speed; if (v.t > 1) v.t -= 1; }
          const [x, y] = pointAt(r.pts, v.t);
          ctx.globalAlpha = 0.9;
          ctx.shadowColor = r.color; ctx.shadowBlur = 18;
          ctx.fillStyle = r.color;
          ctx.beginPath(); ctx.arc(x, y, 3.2, 0, Math.PI * 2); ctx.fill();
          ctx.shadowBlur = 0;
          // trail
          ctx.globalAlpha = 0.35;
          const [tx, ty] = pointAt(r.pts, Math.max(0, v.t - 0.05));
          ctx.beginPath(); ctx.moveTo(tx, ty); ctx.lineTo(x, y); ctx.lineWidth = 3; ctx.strokeStyle = r.color; ctx.stroke();
        }
      }
      ctx.globalAlpha = 1;
    }
    function loop() { if (!running) return; draw(true); raf = requestAnimationFrame(loop); }
    function start() { if (running || reduce || !visible || document.hidden) return; running = true; raf = requestAnimationFrame(loop); }
    function stop() { running = false; cancelAnimationFrame(raf); }
    window.addEventListener("resize", resize);
    document.addEventListener("visibilitychange", () => (document.hidden ? stop() : start()));
    if ("IntersectionObserver" in window) new IntersectionObserver((e) => { visible = e[0].isIntersecting; visible ? start() : stop(); }).observe(c);
    resize();
    start();
  })();

  /* ---------- device parallax + 3D tilt ---------- */
  (function devices() {
    const phones = [...document.querySelectorAll(".phone.tilt")];
    if (!phones.length) return;
    let ticking = false;
    function update() {
      ticking = false;
      if (reduce) return;
      const vh = window.innerHeight;
      for (const ph of phones) {
        const r = ph.getBoundingClientRect();
        const center = r.top + r.height / 2;
        const p = clamp((center - vh / 2) / vh, -1, 1); // -1 above, 1 below
        const depth = Number(ph.dataset.depth || 1);
        const frame = ph.querySelector(".phone-frame");
        ph.style.transform = "translateY(" + (-p * 46 * depth).toFixed(1) + "px)";
        frame.style.transform = "rotateY(" + (p * 10 * depth).toFixed(2) + "deg) rotateX(" + (-p * 8).toFixed(2) + "deg) scale(" + (1 - Math.abs(p) * 0.04).toFixed(3) + ")";
      }
    }
    const req = () => { if (!ticking) { ticking = true; requestAnimationFrame(update); } };
    window.addEventListener("scroll", req, { passive: true });
    window.addEventListener("resize", req);
    // pointer tilt on desktop
    if (window.matchMedia("(hover:hover) and (pointer:fine)").matches && !reduce) {
      for (const ph of phones) {
        const frame = ph.querySelector(".phone-frame");
        ph.addEventListener("pointermove", (e) => {
          const r = ph.getBoundingClientRect();
          const x = (e.clientX - r.left) / r.width - 0.5, y = (e.clientY - r.top) / r.height - 0.5;
          frame.style.transform = "rotateY(" + (x * 16).toFixed(2) + "deg) rotateX(" + (-y * 12).toFixed(2) + "deg) scale(1.02)";
        });
        ph.addEventListener("pointerleave", req);
      }
    }
    update();
  })();

  /* ---------- scroll-scrubbed showcase ---------- */
  (function showcase() {
    const section = document.getElementById("showcase");
    const video = document.getElementById("film");
    const canvas = document.getElementById("film-canvas");
    if (!section || !video || !canvas) return;
    const ctx = canvas.getContext("2d");
    const beats = [...section.querySelectorAll(".beat")];
    const bar = document.getElementById("progress");
    const small = window.matchMedia("(max-width: 760px)").matches || /iPhone|iPad|Android/i.test(navigator.userAgent);
    const SRC = small ? "/assets/showcase-720.mp4" : "/assets/showcase-960.mp4";

    let target = 0, current = 0, raf = 0, duration = 0, videoReady = false, useVideo = false;
    let seeking = false, pendingTime = null, lastDrawn = -1;

    function progress() {
      const r = section.getBoundingClientRect();
      const total = r.height - window.innerHeight;
      if (total <= 0) return 1;
      return clamp(-r.top / total, 0, 1);
    }

    function sizeCanvas() {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const w = canvas.clientWidth, h = canvas.clientHeight;
      if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
        canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
      }
      lastDrawn = -1;
    }

    function seek(t) {
      if (!videoReady) return;
      if (seeking) { pendingTime = t; return; }
      if (Math.abs(video.currentTime - t) < 1 / 60) return;
      seeking = true;
      video.currentTime = t;
    }
    video.addEventListener("seeked", () => {
      seeking = false;
      req();
      if (pendingTime != null) { const t = pendingTime; pendingTime = null; seek(t); }
    });

    function beatsUpdate(p) {
      // 4 beats across the track; each fades in and out around its window
      const centers = [0.08, 0.38, 0.66, 0.93];
      beats.forEach((b, i) => {
        const d = Math.abs(p - centers[i]);
        const width = i === 0 || i === 3 ? 0.2 : 0.15;
        let o = clamp(1 - (d - width * 0.45) / (width * 0.55), 0, 1);
        if (i === 0 && p < centers[0]) o = 1;
        if (i === 3 && p > centers[3]) o = 1;
        if (reduce) o = i === 0 ? 1 : 0;
        b.style.opacity = o.toFixed(3);
        b.style.transform = "translateY(" + ((1 - o) * 28 * (p < centers[i] ? 1 : -1)).toFixed(1) + "px)";
      });
      if (bar) bar.style.transform = "scaleX(" + p.toFixed(4) + ")";
    }

    function tick() {
      raf = 0;
      target = progress();
      const diff = target - current;
      current += reduce ? diff : diff * 0.14;
      if (Math.abs(diff) < 0.0004) current = target;
      beatsUpdate(current);
      if (useVideo && duration) seek(current * Math.max(0, duration - 0.04));
      window.__routivioShowcase = { progress: current, target, mode: useVideo ? "video" : "poster", time: useVideo ? +video.currentTime.toFixed(3) : null };
      if (current !== target) raf = requestAnimationFrame(tick);
    }
    const req = () => { if (!raf) raf = requestAnimationFrame(tick); };
    window.addEventListener("scroll", req, { passive: true });
    window.addEventListener("resize", () => { sizeCanvas(); req(); });

    // Load the film only when the showcase is near.
    let started = false;
    async function startLoading() {
      if (started) return;
      started = true;
      if (reduce) return; // keep the poster
      video.src = SRC;
      video.load();
    }
    video.addEventListener("loadedmetadata", () => {
      duration = video.duration;
      videoReady = Number.isFinite(duration) && duration > 0;
      if (video.readyState >= 2) activate();
    });
    // Use the video only once it can play through; canvas frames cover the rest.
    const activate = () => {
      if (!videoReady || reduce || useVideo) return;
      useVideo = true;
      video.classList.add("ready");
      canvas.classList.add("hidden");
      req();
    };
    video.addEventListener("canplay", activate);
    video.addEventListener("loadeddata", activate);
    video.addEventListener("canplaythrough", activate);
    video.addEventListener("error", () => { useVideo = false; videoReady = false; req(); });

    if ("IntersectionObserver" in window) {
      const io = new IntersectionObserver((e) => { if (e[0].isIntersecting) { startLoading(); io.disconnect(); } }, { rootMargin: "150% 0px" });
      io.observe(section);
    } else startLoading();

    sizeCanvas();
    current = target = progress();
    beatsUpdate(current);
  })();
})();
