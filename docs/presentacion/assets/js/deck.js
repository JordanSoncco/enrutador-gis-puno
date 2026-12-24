/* ==========================================================================
   PunoMaps — Motor de Presentación Offline (14 Diapositivas · GSAP + SVG)
   Navegación Keynote (←, →, Espacio, F11) + Animaciones Sobrias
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

  const reducedMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
  let reducedMotion = reducedMotionQuery.matches;
  let current = 0;
  let activeTimeline = null;

  if (typeof reducedMotionQuery.addEventListener === 'function') {
    reducedMotionQuery.addEventListener('change', (e) => {
      reducedMotion = e.matches;
    });
  }

  function pad2(n) {
    return String(n).padStart(2, '0');
  }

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
      if (reducedMotion || typeof window.gsap === 'undefined' || !tl) {
        el.textContent = formatCounter(target, el);
        return;
      }
      const proxy = { val: 0 };
      tl.fromTo(
        proxy,
        { val: 0 },
        {
          val: target,
          duration: 0.8,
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
    if (reducedMotion || typeof window.gsap === 'undefined' || !tl) {
      bars.forEach((b) => {
        b.style.transform = 'scaleX(1)';
      });
      return;
    }
    tl.fromTo(
      bars,
      { scaleX: 0 },
      { scaleX: 1, duration: 0.72, stagger: 0.12, ease: 'power3.out' },
      0.2
    );
  }

  function animateSvgPaths(slide, tl) {
    const paths = slide.querySelectorAll('.svg-draw');
    paths.forEach((path, idx) => {
      const len = typeof path.getTotalLength === 'function' ? path.getTotalLength() : 260;
      path.style.strokeDasharray = `${len}`;
      if (reducedMotion || typeof window.gsap === 'undefined' || !tl) {
        path.style.strokeDashoffset = '0';
        return;
      }
      const delay = Number(path.dataset.drawDelay || 0.2 + idx * 0.14);
      const dur = Number(path.dataset.drawDuration || 0.8);
      tl.fromTo(
        path,
        { strokeDashoffset: len },
        { strokeDashoffset: 0, duration: dur, ease: 'power2.inOut' },
        delay
      );
    });
  }

  function animateSlideSpecific(slide, tl) {
    if (reducedMotion || typeof window.gsap === 'undefined' || !tl) return;
    const animType = slide.dataset.anim || '';

    // Cuadro de algoritmos (entrada escalonada por fila)
    if (animType === 'algo-matrix') {
      const rows = slide.querySelectorAll('.algo-table tbody tr');
      if (rows.length) {
        tl.fromTo(
          rows,
          { opacity: 0, x: -10 },
          { opacity: 1, x: 0, duration: 0.4, stagger: 0.055, ease: 'power2.out', clearProps: 'transform' },
          0.14
        );
      }
    }

    // Dijkstra: bloqueo rojo aparece y dispara el desvío verde
    if (animType === 'dijkstra-detour') {
      const blockBadge = slide.querySelector('.svg-block-badge');
      if (blockBadge) {
        tl.fromTo(
          blockBadge,
          { scale: 0.45, opacity: 0, transformOrigin: 'center center' },
          { scale: 1, opacity: 1, duration: 0.48, ease: 'back.out(1.6)' },
          0.22
        );
      }
    }

    // Búsqueda Offline: encendido secuencial de bits Bloom + descenso Árbol B+
    if (animType === 'bloom-bplus') {
      const litBits = slide.querySelectorAll('.b-bit.is-lit');
      if (litBits.length) {
        tl.fromTo(
          litBits,
          { scale: 0.75, opacity: 0.3 },
          { scale: 1, opacity: 1, duration: 0.34, stagger: 0.055, ease: 'back.out(1.5)' },
          0.16
        );
      }
      const bplusSteps = slide.querySelectorAll('.bplus-step');
      if (bplusSteps.length) {
        tl.fromTo(
          bplusSteps,
          { opacity: 0.35, y: 4 },
          { opacity: 1, y: 0, duration: 0.38, stagger: 0.12, ease: 'power2.out' },
          0.38
        );
      }
    }

    // Escalabilidad Nacional: pasos del flujo Municipalidad -> Paquete -> PunoMaps
    if (animType === 'scale-flow') {
      const steps = slide.querySelectorAll('.scale-step');
      if (steps.length) {
        tl.fromTo(
          steps,
          { opacity: 0, y: 10 },
          { opacity: 1, y: 0, duration: 0.44, stagger: 0.16, ease: 'power2.out', clearProps: 'transform' },
          0.16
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

    if (reducedMotion || typeof window.gsap === 'undefined') {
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
        { opacity: 0, y: 14 },
        { opacity: 1, y: 0, duration: 0.52, stagger: 0.055, ease: 'power3.out', clearProps: 'transform' },
        0
      );
    }

    if (phoneTargets.length) {
      tl.fromTo(
        phoneTargets,
        { opacity: 0, y: 18, scale: 0.97 },
        { opacity: 1, y: 0, scale: 1, duration: 0.62, stagger: 0.065, ease: 'power3.out', clearProps: 'transform' },
        0.08
      );
    }

    animateCounters(activeSlide, tl);
    animateBars(activeSlide, tl);
    animateSvgPaths(activeSlide, tl);
    animateSlideSpecific(activeSlide, tl);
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
  const initialMatch = /^#slide-(\d+)$/.exec(window.location.hash);
  const startIdx = initialMatch ? parseInt(initialMatch[1], 10) - 1 : 0;
  goToSlide(startIdx, false);
})();
