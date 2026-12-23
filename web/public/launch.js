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
    }, { rootMargin: "0px 0px -6% 0px", threshold: 0.05 });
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
    const COLORS = ["#ccff57", "#3ddc84", "#4aa8ff", "#ff5a52", "#b06cf0", "#ffb84a"];
    function build() {
      routes = [];
      const n = W < 700 ? 8 : 12;
      for (let i = 0; i < n; i++) {
        const y0 = (i + 0.5) / n * H + (Math.random() - 0.5) * H * 0.1;
        const pts = [];
        const segs = 5;
        let x = -W * 0.08, y = y0;
        pts.push([x, y]);
        for (let s = 0; s < segs; s++) {
          x += W * 1.16 / segs;
          const ny = clamp(y + (Math.random() - 0.5) * H * 0.24, H * 0.06, H * 0.94);
          const mx = x - W * 0.06;
          pts.push([mx, y]);
          pts.push([mx + Math.min(Math.abs(ny - y), W * 0.12), ny]);
          y = ny;
        }
        pts.push([W * 1.08, y]);
        const vehicles = [];
        const k = 2;
        for (let v = 0; v < k; v++) vehicles.push({ t: (v * 0.5 + Math.random() * 0.3) % 1, speed: 0.0008 + Math.random() * 0.0012 });
        routes.push({ pts, color: COLORS[i % COLORS.length], vehicles, width: 1.6 + Math.random() * 1.2 });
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
        ctx.strokeStyle = r.color; ctx.globalAlpha = 0.28; ctx.lineWidth = r.width; ctx.lineJoin = "round";
        ctx.stroke();
        for (const v of r.vehicles) {
          if (advance) { v.t += v.speed; if (v.t > 1) v.t -= 1; }
          const [x, y] = pointAt(r.pts, v.t);
          ctx.globalAlpha = 0.45;
          const [tx, ty] = pointAt(r.pts, Math.max(0, v.t - 0.06));
          ctx.beginPath(); ctx.moveTo(tx, ty); ctx.lineTo(x, y); ctx.lineWidth = 3.2; ctx.strokeStyle = r.color; ctx.stroke();
          ctx.globalAlpha = 0.95;
          ctx.shadowColor = r.color; ctx.shadowBlur = 16;
          ctx.fillStyle = r.color;
          ctx.beginPath(); ctx.arc(x, y, 3.6, 0, Math.PI * 2); ctx.fill();
          ctx.shadowBlur = 0;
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
      const isMob = window.innerWidth < 640;
      for (const ph of phones) {
        const r = ph.getBoundingClientRect();
        const center = r.top + r.height / 2;
        const p = clamp((center - vh / 2) / vh, -1, 1);
        const depth = Number(ph.dataset.depth || 1);
        const frame = ph.querySelector(".phone-frame");
        const shift = isMob ? 12 : 24;
        ph.style.transform = "translateY(" + (-p * shift * depth).toFixed(1) + "px)";
        frame.style.transform = "rotateY(" + (p * 7 * depth).toFixed(2) + "deg) rotateX(" + (-p * 5).toFixed(2) + "deg)";
      }
    }
    const req = () => { if (!ticking) { ticking = true; requestAnimationFrame(update); } };
    window.addEventListener("scroll", req, { passive: true });
    window.addEventListener("resize", req);
    if (window.matchMedia("(hover:hover) and (pointer:fine)").matches && !reduce) {
      for (const ph of phones) {
        const frame = ph.querySelector(".phone-frame");
        ph.addEventListener("pointermove", (e) => {
          const r = ph.getBoundingClientRect();
          const x = (e.clientX - r.left) / r.width - 0.5, y = (e.clientY - r.top) / r.height - 0.5;
          frame.style.transform = "rotateY(" + (x * 14).toFixed(2) + "deg) rotateX(" + (-y * 10).toFixed(2) + "deg) scale(1.02)";
        });
        ph.addEventListener("pointerleave", req);
      }
    }
    update();
  })();

  /* ---------- scroll-scrubbed showcase ---------- */
  (function showcase() {
    const section = document.getElementById("showcase");
    const stage = document.getElementById("stage");
    const video = document.getElementById("film");
    if (!section || !stage || !video) return;
    const beats = [...section.querySelectorAll(".beat")];
    const bar = document.getElementById("progress");
    const portrait = window.innerHeight > window.innerWidth || window.innerWidth < 768;
    const SRC = portrait ? "/assets/showcase-mobile.mp4" : "/assets/showcase-desktop.mp4";
    const POSTER = portrait ? "/assets/showcase-poster-mobile.webp" : "/assets/showcase-poster-desktop.webp";
    stage.style.backgroundImage = 'url("' + POSTER + '")';
    video.poster = POSTER;

    let target = 0, current = 0, raf = 0, duration = 0, videoReady = false, useVideo = false;
    let seeking = false, pendingTime = null;

    function progress() {
      const r = section.getBoundingClientRect();
      const total = r.height - window.innerHeight;
      if (total <= 0) return 1;
      return clamp(-r.top / total, 0, 1);
    }

    function seek(t) {
      if (!videoReady) return;
      if (seeking) { pendingTime = t; return; }
      if (Math.abs(video.currentTime - t) < 1 / 45) return;
      seeking = true;
      video.currentTime = t;
    }
    video.addEventListener("seeked", () => {
      seeking = false;
      if (pendingTime != null) { const t = pendingTime; pendingTime = null; seek(t); }
    });

    function beatsUpdate(p) {
      // 4 beats aligned to the 4 scenes: 0-25% Europe, 25-50% Berlin, 50-75% Vienna/Europe, 75-100% Native/Phones
      const centers = [0.09, 0.37, 0.64, 0.91];
      beats.forEach((b, i) => {
        const d = Math.abs(p - centers[i]);
        const width = i === 0 || i === 3 ? 0.19 : 0.15;
        let o = clamp(1 - (d - width * 0.45) / (width * 0.55), 0, 1);
        if (i === 0 && p < centers[0]) o = 1;
        if (i === 3 && p > centers[3]) o = 1;
        if (reduce) o = i === 0 ? 1 : 0;
        b.style.opacity = o.toFixed(3);
        b.style.transform = "translateY(" + ((1 - o) * 24 * (p < centers[i] ? 1 : -1)).toFixed(1) + "px)";
      });
      if (bar) bar.style.transform = "scaleX(" + p.toFixed(4) + ")";
    }

    function tick() {
      raf = 0;
      target = progress();
      const diff = target - current;
      current += reduce ? diff : diff * 0.16;
      if (Math.abs(diff) < 0.0005) current = target;
      beatsUpdate(current);
      if (useVideo && duration) seek(current * Math.max(0, duration - 0.06));
      window.__routivioShowcase = { progress: current, target, mode: useVideo ? "video" : "poster", time: useVideo ? +video.currentTime.toFixed(3) : null };
      if (current !== target) raf = requestAnimationFrame(tick);
    }
    const req = () => { if (!raf) raf = requestAnimationFrame(tick); };
    window.addEventListener("scroll", req, { passive: true });
    window.addEventListener("resize", req);

    let started = false;
    function startLoading() {
      if (started) return;
      started = true;
      if (reduce) return;
      video.src = SRC;
      video.load();
    }
    const activate = () => {
      if (!videoReady || reduce || useVideo) return;
      useVideo = true;
      video.classList.add("ready");
      req();
    };
    video.addEventListener("loadedmetadata", () => {
      duration = video.duration;
      videoReady = Number.isFinite(duration) && duration > 0;
      if (video.readyState >= 2) activate();
    });
    video.addEventListener("canplay", activate);
    video.addEventListener("loadeddata", activate);
    video.addEventListener("canplaythrough", activate);
    video.addEventListener("error", () => { useVideo = false; videoReady = false; req(); });

    if ("IntersectionObserver" in window) {
      const io = new IntersectionObserver((e) => { if (e[0].isIntersecting) { startLoading(); io.disconnect(); } }, { rootMargin: "150% 0px" });
      io.observe(section);
    } else startLoading();

    current = target = progress();
    beatsUpdate(current);
  })();
})();
