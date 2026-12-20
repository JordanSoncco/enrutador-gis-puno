/* ==========================================================================
   PunoMaps — Motor de Presentación Offline (GSAP + SVG + Canvas)
   Navegación Keynote (←, →, Espacio, F11) + Animaciones con Propósito
   ========================================================================== */
(function () {
  'use strict';

  const slides = Array.from(document.querySelectorAll('.slide'));
  const total = slides.length;
  const counterEl = document.getElementById('hud-counter');
  const progressFill = document.getElementById('progress-fill');
  const liveRegion = document.getElementById('slide-announcer');
  const btnPrev = document.getElementById('btn-prev');
  const btnNext = document.getElementById('btn-next');
  const btnFs = document.getElementById('btn-fullscreen');
  const btnMotion = document.getElementById('btn-motion');

  const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let motionPaused = prefersReducedMotion.matches;
  let current = 0;
  let activeTimeline = null;

  function pad2(n) {
    return String(n).padStart(2, '0');
  }

  /* ------------------------------------------------------------------------
     Fondo <canvas> sutil de red vial con nodos conectados y respuesta leve
     ------------------------------------------------------------------------ */
  const canvas = document.getElementById('bg-network');
  const ctx = canvas ? canvas.getContext('2d') : null;
  let cw = 0;
  let ch = 0;
  let nodes = [];
  let pointer = { x: -9999, y: -9999, tx: -9999, ty: -9999 };
  let rafId = 0;

  function initNetwork() {
    if (!canvas || !ctx) return;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    cw = window.innerWidth;
    ch = window.innerHeight;
    canvas.width = Math.floor(cw * dpr);
    canvas.height = Math.floor(ch * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

    const count = Math.min(46, Math.max(26, Math.floor((cw * ch) / 36000)));
    nodes = [];
    for (let i = 0; i < count; i++) {
      nodes.push({
        x: Math.random() * cw,
        y: Math.random() * ch,
        vx: (Math.random() - 0.5) * 0.28,
        vy: (Math.random() - 0.5) * 0.28,
        r: 1.6 + Math.random() * 1.8,
        phase: Math.random() * Math.PI * 2,
        accent: i % 5 === 0 ? 'green' : 'blue'
      });
    }
  }

  function drawNetwork(time) {
    if (!ctx) return;
    ctx.clearRect(0, 0, cw, ch);

    pointer.x += (pointer.tx - pointer.x) * 0.08;
    pointer.y += (pointer.ty - pointer.y) * 0.08;

    const maxDist = Math.min(185, cw * 0.14);

    for (let i = 0; i < nodes.length; i++) {
      const a = nodes[i];
      if (!motionPaused) {
        a.x += a.vx;
        a.y += a.vy;
        if (a.x < -20) a.x = cw + 20;
        if (a.x > cw + 20) a.x = -20;
        if (a.y < -20) a.y = ch + 20;
        if (a.y > ch + 20) a.y = -20;
      }

      const pdx = pointer.x - a.x;
      const pdy = pointer.y - a.y;
      const pDist = Math.hypot(pdx, pdy);
      const nearPointer = pDist < 170 ? 1 - pDist / 170 : 0;

      for (let j = i + 1; j < nodes.length; j++) {
        const b = nodes[j];
        const dist = Math.hypot(a.x - b.x, a.y - b.y);
        if (dist < maxDist) {
          const alpha = (1 - dist / maxDist) * (0.16 + nearPointer * 0.22);
          ctx.strokeStyle =
            a.accent === 'green' || b.accent === 'green'
              ? `rgba(59, 178, 115, ${alpha.toFixed(3)})`
              : `rgba(56, 189, 248, ${alpha.toFixed(3)})`;
          ctx.lineWidth = nearPointer > 0.2 ? 1.2 : 0.8;
          ctx.beginPath();
          ctx.moveTo(a.x, a.y);
          ctx.lineTo(b.x, b.y);
          ctx.stroke();
        }
      }

      const pulse = 0.65 + 0.35 * Math.sin((time || 0) * 0.0018 + a.phase);
      const radius = a.r + nearPointer * 1.8;
      ctx.fillStyle =
        a.accent === 'green'
          ? `rgba(74, 222, 128, ${(0.35 + pulse * 0.45).toFixed(3)})`
          : `rgba(56, 189, 248, ${(0.28 + pulse * 0.42).toFixed(3)})`;
      ctx.beginPath();
      ctx.arc(a.x, a.y, radius, 0, Math.PI * 2);
      ctx.fill();
    }

    if (!motionPaused && !document.hidden) {
      rafId = window.requestAnimationFrame(drawNetwork);
    }
  }

  function startCanvas() {
    window.cancelAnimationFrame(rafId);
    if (!ctx) return;
    if (motionPaused) {
      drawNetwork(0);
    } else {
      rafId = window.requestAnimationFrame(drawNetwork);
    }
  }

  window.addEventListener('pointermove', (e) => {
    pointer.tx = e.clientX;
    pointer.ty = e.clientY;
  }, { passive: true });

  window.addEventListener('pointerleave', () => {
    pointer.tx = -9999;
    pointer.ty = -9999;
  });

  window.addEventListener('resize', () => {
    initNetwork();
    startCanvas();
  });

  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) startCanvas();
    else window.cancelAnimationFrame(rafId);
  });

  /* ------------------------------------------------------------------------
     Formateo de contadores numéricos animados
     ------------------------------------------------------------------------ */
  function formatCounter(val, el) {
    const decimals = Number(el.dataset.decimals || 0);
    const prefix = el.dataset.prefix || '';
    const suffix = el.dataset.suffix || '';
    const formatted = val.toLocaleString('en-US', {
      minimumFractionDigits: decimals,
      maximumFractionDigits: decimals
    });
    return `${prefix}${formatted}${suffix}`;
  }

  function animateCounters(slide, tl) {
    const counters = slide.querySelectorAll('[data-count-to]');
    counters.forEach((el) => {
      const target = parseFloat(el.dataset.countTo);
      if (Number.isNaN(target)) return;
      if (motionPaused || typeof window.gsap === 'undefined') {
        el.textContent = formatCounter(target, el);
        return;
      }
      const proxy = { val: 0 };
      tl.fromTo(
        proxy,
        { val: 0 },
        {
          val: target,
          duration: 0.85,
          ease: 'power2.out',
          onUpdate: () => {
            el.textContent = formatCounter(proxy.val, el);
          }
        },
        0.15
      );
    });
  }

  function animateBars(slide, tl) {
    const bars = slide.querySelectorAll('.bench-fill');
    if (!bars.length) return;
    if (motionPaused || typeof window.gsap === 'undefined') {
      bars.forEach((b) => {
        b.style.transform = 'scaleX(1)';
      });
      return;
    }
    tl.fromTo(
      bars,
      { scaleX: 0 },
      { scaleX: 1, duration: 0.75, stagger: 0.12, ease: 'power3.out' },
      0.22
    );
  }

  function animateSvgPaths(slide, tl) {
    const paths = slide.querySelectorAll('.svg-draw');
    paths.forEach((path, idx) => {
      const len = typeof path.getTotalLength === 'function' ? path.getTotalLength() : 260;
      path.style.strokeDasharray = `${len}`;
      if (motionPaused || typeof window.gsap === 'undefined') {
        path.style.strokeDashoffset = '0';
        return;
      }
      const delay = Number(path.dataset.drawDelay || 0.2 + idx * 0.14);
      const dur = Number(path.dataset.drawDuration || 0.85);
      tl.fromTo(
        path,
        { strokeDashoffset: len },
        { strokeDashoffset: 0, duration: dur, ease: 'power2.inOut' },
        delay
      );
    });
  }

  function animateSlideSpecific(slide, idx, tl) {
    if (motionPaused || typeof window.gsap === 'undefined') return;

    // Slide 07: Bloqueo rojo aparece y dispara el desvío verde
    if (idx === 6) {
      const blockBadge = slide.querySelector('.svg-block-badge');
      if (blockBadge) {
        tl.fromTo(
          blockBadge,
          { scale: 0.4, opacity: 0, transformOrigin: 'center center' },
          { scale: 1, opacity: 1, duration: 0.5, ease: 'back.out(1.7)' },
          0.25
        );
      }
    }

    // Slide 11: Encendido secuencial de bits Bloom + descenso Raíz -> Interno -> Hoja
    if (idx === 10) {
      const litBits = slide.querySelectorAll('.b-bit.is-lit');
      if (litBits.length) {
        tl.fromTo(
          litBits,
          { scale: 0.72, opacity: 0.25 },
          { scale: 1, opacity: 1, duration: 0.35, stagger: 0.06, ease: 'back.out(1.6)' },
          0.18
        );
      }
      const bplusSteps = slide.querySelectorAll('.bplus-step');
      if (bplusSteps.length) {
        tl.fromTo(
          bplusSteps,
          { opacity: 0.35, y: 4 },
          { opacity: 1, y: 0, duration: 0.4, stagger: 0.14, ease: 'power2.out' },
          0.42
        );
      }
    }
  }

  /* ------------------------------------------------------------------------
     Cambio de Diapositiva con GSAP (seguro ante navegación rápida)
     ------------------------------------------------------------------------ */
  function goToSlide(nextIdx, updateHash) {
    const clamped = Math.max(0, Math.min(total - 1, nextIdx));
    current = clamped;

    if (activeTimeline) {
      activeTimeline.kill();
      activeTimeline = null;
    }

    slides.forEach((s, i) => {
      const active = i === current;
      s.classList.toggle('is-active', active);
      s.setAttribute('aria-hidden', active ? 'false' : 'true');
    });

    document.body.classList.toggle('is-interior', current > 0);

    const activeSlide = slides[current];
    const numStr = `${pad2(current + 1)} / ${pad2(total)}`;
    if (counterEl) counterEl.textContent = numStr;
    if (progressFill) progressFill.style.inlineSize = `${((current + 1) / total) * 100}%`;

    const slideTitle = activeSlide.getAttribute('aria-label') || `Diapositiva ${current + 1}`;
    document.title = `${pad2(current + 1)}/${pad2(total)} · ${slideTitle} — PunoMaps`;
    if (liveRegion) liveRegion.textContent = `Diapositiva ${current + 1} de ${total}: ${slideTitle}`;

    if (updateHash !== false) {
      const hash = `#slide-${pad2(current + 1)}`;
      if (window.location.hash !== hash) {
        try {
          window.history.replaceState(null, '', hash);
        } catch (_) {}
      }
    }

    const animTargets = activeSlide.querySelectorAll('.anim-in');
    const phoneTargets = activeSlide.querySelectorAll('.device-phone');

    if (typeof window.gsap !== 'undefined') {
      window.gsap.killTweensOf(animTargets);
      window.gsap.killTweensOf(phoneTargets);
    }

    if (motionPaused || typeof window.gsap === 'undefined') {
      animTargets.forEach((el) => {
        el.style.opacity = '1';
        el.style.transform = 'none';
      });
      phoneTargets.forEach((el) => {
        el.style.opacity = '1';
        el.style.transform = 'none';
      });
      animateCounters(activeSlide, null);
      animateBars(activeSlide, null);
      animateSvgPaths(activeSlide, null);
      return;
    }

    const tl = window.gsap.timeline();
    activeTimeline = tl;

    if (animTargets.length) {
      tl.fromTo(
        animTargets,
        { opacity: 0, y: 16 },
        { opacity: 1, y: 0, duration: 0.58, stagger: 0.06, ease: 'power3.out', clearProps: 'transform' },
        0
      );
    }

    if (phoneTargets.length) {
      tl.fromTo(
        phoneTargets,
        { opacity: 0, y: 20, scale: 0.96 },
        { opacity: 1, y: 0, scale: 1, duration: 0.68, stagger: 0.07, ease: 'power3.out', clearProps: 'transform' },
        0.1
      );
    }

    animateCounters(activeSlide, tl);
    animateBars(activeSlide, tl);
    animateSvgPaths(activeSlide, tl);
    animateSlideSpecific(activeSlide, current, tl);
  }

  function nextSlide() {
    if (current < total - 1) goToSlide(current + 1);
  }

  function prevSlide() {
    if (current > 0) goToSlide(current - 1);
  }

  function toggleFullscreen() {
    if (!document.fullscreenElement) {
      document.documentElement.requestFullscreen?.().catch(() => {});
    } else {
      document.exitFullscreen?.().catch(() => {});
    }
  }

  function syncMotionButton() {
    if (!btnMotion) return;
    btnMotion.textContent = motionPaused ? 'Reanudar fondo' : 'Pausar fondo';
  }

  /* ------------------------------------------------------------------------
     Eventos de Teclado, Botones y Gestos Táctiles
     ------------------------------------------------------------------------ */
  document.addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    switch (e.key) {
      case 'ArrowRight':
      case 'ArrowDown':
      case 'PageDown':
      case ' ':
        e.preventDefault();
        nextSlide();
        break;
      case 'ArrowLeft':
      case 'ArrowUp':
      case 'PageUp':
        e.preventDefault();
        prevSlide();
        break;
      case 'Home':
        e.preventDefault();
        goToSlide(0);
        break;
      case 'End':
        e.preventDefault();
        goToSlide(total - 1);
        break;
      case 'f':
      case 'F':
        e.preventDefault();
        toggleFullscreen();
        break;
    }
  });

  if (btnPrev) btnPrev.addEventListener('click', prevSlide);
  if (btnNext) btnNext.addEventListener('click', nextSlide);
  if (btnFs) btnFs.addEventListener('click', toggleFullscreen);
  if (btnMotion) {
    btnMotion.addEventListener('click', () => {
      motionPaused = !motionPaused;
      syncMotionButton();
      startCanvas();
    });
  }

  let touchStartX = 0;
  document.addEventListener('touchstart', (e) => {
    touchStartX = e.changedTouches[0]?.clientX || 0;
  }, { passive: true });

  document.addEventListener('touchend', (e) => {
    const dx = (e.changedTouches[0]?.clientX || 0) - touchStartX;
    if (Math.abs(dx) > 48) {
      if (dx < 0) nextSlide();
      else prevSlide();
    }
  }, { passive: true });

  window.addEventListener('hashchange', () => {
    const m = /^#slide-(\d+)$/.exec(window.location.hash);
    if (m) goToSlide(parseInt(m[1], 10) - 1, false);
  });

  /* ------------------------------------------------------------------------
     Arranque Inicial
     ------------------------------------------------------------------------ */
  initNetwork();
  syncMotionButton();
  startCanvas();

  const initialMatch = /^#slide-(\d+)$/.exec(window.location.hash);
  const startIdx = initialMatch ? parseInt(initialMatch[1], 10) - 1 : 0;
  goToSlide(startIdx, false);
})();
