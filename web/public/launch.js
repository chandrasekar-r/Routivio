/* Routivio launch page: scroll-scrubbed showcase, reveals, device tilt. */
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
      const centers = [0.10, 0.42, 0.71, 0.93];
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
