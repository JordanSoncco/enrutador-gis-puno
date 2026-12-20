/* ==========================================================================
   PunoMaps — Motor de Presentación Offline (GSAP + SVG + Canvas)
   Navegación Keynote, pasos data-step, contadores y respaldo PDF
   ========================================================================== */
(function () {
  'use strict';

  const hasGsap = typeof window.gsap !== 'undefined';
  const reducedMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
  let isReducedMotion = reducedMotionQuery.matches;

  const slides = Array.from(document.querySelectorAll('.slide'));
  const totalSlides = slides.length;
  const progressBar = document.getElementById('progress-bar');
  const slideCounter = document.getElementById('slide-counter');
  const btnPrev = document.getElementById('btn-prev');
  const btnNext = document.getElementById('btn-next');
  const btnTheme = document.getElementById('btn-theme');
  const btnFullscreen = document.getElementById('btn-fullscreen');
  const themeMeta = document.querySelector('meta[name="color-scheme"]');

  let currentIndex = 0;
  let currentStep = 0;
  let activeTimeline = null;
  let stepTimeline = null;
  let idleFloatTween = null;

  /* ------------------------------------------------------------------------
     Utilidades de formato numérico y rutas SVG
     ------------------------------------------------------------------------ */
  function formatMetric(value, decimals, prefix, suffix) {
    const fixed = Number(value).toFixed(decimals);
    const parts = fixed.split('.');
    parts[0] = parts[0].replace(/\B(?=(\d{3})+(?!\d))/g, ',');
    return (prefix || '') + parts.join('.') + (suffix || '');
  }

  function restoreExactCounter(el) {
    const target = parseFloat(el.dataset.countTo);
    if (Number.isNaN(target)) return;
    const decimals = parseInt(el.dataset.decimals || '0', 10);
    el.textContent = formatMetric(target, decimals, el.dataset.prefix || '', el.dataset.suffix || '');
  }

  function animateCounters(elements, tl, position) {
    elements.forEach(function (el) {
      const target = parseFloat(el.dataset.countTo);
      if (Number.isNaN(target)) return;
      const decimals = parseInt(el.dataset.decimals || '0', 10);
      const prefix = el.dataset.prefix || '';
      const suffix = el.dataset.suffix || '';

      if (isReducedMotion || !hasGsap) {
        el.textContent = formatMetric(target, decimals, prefix, suffix);
        return;
      }

      const obj = { val: 0 };
      el.textContent = formatMetric(0, decimals, prefix, suffix);
      tl.to(obj, {
        val: target,
        duration: 0.85,
        ease: 'power2.out',
        onUpdate: function () {
          el.textContent = formatMetric(obj.val, decimals, prefix, suffix);
        },
        onComplete: function () {
          el.textContent = formatMetric(target, decimals, prefix, suffix);
        }
      }, position);
    });
  }

  function getPathLen(el) {
    if (!el || typeof el.getTotalLength !== 'function') return 300;
    try {
      const len = el.getTotalLength();
      return len > 0 ? len : 300;
    } catch (e) {
      return 300;
    }
  }

  function prepStrokeHidden(el) {
    if (!el) return 0;
    const len = getPathLen(el);
    el.style.strokeDasharray = String(len);
    el.style.strokeDashoffset = String(len);
    return len;
  }

  function clearActiveTimelines() {
    if (activeTimeline) {
      activeTimeline.kill();
      activeTimeline = null;
    }
    if (stepTimeline) {
      stepTimeline.kill();
      stepTimeline = null;
    }
    if (idleFloatTween) {
      idleFloatTween.kill();
      idleFloatTween = null;
    }
  }

  function getMaxStep(slideEl) {
    const stepEls = slideEl.querySelectorAll('[data-step]');
    let max = 0;
    stepEls.forEach(function (el) {
      const n = parseInt(el.dataset.step || '0', 10);
      if (n > max) max = n;
    });
    return max;
  }

  /* ------------------------------------------------------------------------
     Preparación inicial de cada slide (reseteo limpio antes de entrar)
     ------------------------------------------------------------------------ */
  function resetSlideVisualState(slideEl, slideNum) {
    if (hasGsap) {
      gsap.killTweensOf(slideEl.querySelectorAll('*'));
    }

    // Restaurar números exactos por defecto
    slideEl.querySelectorAll('[data-count-to]').forEach(restoreExactCounter);

    // Ocultar pasos data-step pendientes (salvo en modo sin movimiento)
    slideEl.querySelectorAll('[data-step]').forEach(function (el) {
      if (isReducedMotion) {
        el.style.opacity = '1';
        el.style.transform = 'none';
      } else {
        el.style.opacity = '0';
      }
    });

    // Estados específicos de SVG
    if (slideNum === 6) {
      const primary = slideEl.querySelector('#s6-route-primary');
      const detour = slideEl.querySelector('#s6-route-detour');
      const block = slideEl.querySelector('#s6-roadblock');
      if (primary) primary.style.opacity = '1';
      if (detour) {
        prepStrokeHidden(detour);
        detour.style.opacity = isReducedMotion ? '1' : '0';
      }
      if (block) {
        block.style.opacity = isReducedMotion ? '1' : '0';
      }
      if (isReducedMotion && primary) {
        primary.style.opacity = '0.32';
        if (detour) detour.style.strokeDashoffset = '0';
      }
    }

    if (slideNum === 8) {
      const greedy = slideEl.querySelector('#s8-tsp-greedy');
      const opt = slideEl.querySelector('#s8-tsp-opt');
      if (greedy) greedy.style.opacity = isReducedMotion ? '0.30' : '1';
      if (opt) {
        prepStrokeHidden(opt);
        opt.style.opacity = isReducedMotion ? '1' : '0';
        if (isReducedMotion) opt.style.strokeDashoffset = '0';
      }
    }

    if (slideNum === 9) {
      slideEl.querySelectorAll('.bloom-bit').forEach(function (b) {
        b.classList.toggle('is-lit', isReducedMotion && b.classList.contains('is-hit'));
      });
      ['#s9-node-root', '#s9-node-mid', '#s9-node-leaf'].forEach(function (sel) {
        const node = slideEl.querySelector(sel);
        if (node) node.classList.toggle('is-active', isReducedMotion);
      });
      ['#s9-edge-1', '#s9-edge-2'].forEach(function (sel) {
        const edge = slideEl.querySelector(sel);
        if (edge) {
          if (isReducedMotion) {
            edge.style.strokeDashoffset = '0';
          } else {
            prepStrokeHidden(edge);
          }
        }
      });
    }
  }

  /* ------------------------------------------------------------------------
     Coreografías GSAP por diapositiva (0.5s – 0.85s, sin rebotes infantiles)
     ------------------------------------------------------------------------ */
  function playSlideChoreography(slideEl, slideNum) {
    clearActiveTimelines();
    resetSlideVisualState(slideEl, slideNum);

    if (!hasGsap || isReducedMotion) {
      slideEl.querySelectorAll('.bar-fill').forEach(function (b) {
        b.style.transform = 'scaleX(1)';
      });
      slideEl.querySelectorAll('.svg-path-draw').forEach(function (p) {
        p.style.strokeDashoffset = '0';
      });
      return;
    }

    const tl = gsap.timeline({ defaults: { ease: 'power3.out' } });
    activeTimeline = tl;

    // 1. Entrada limpia de encabezados y textos
    const fadeUps = slideEl.querySelectorAll('.anim-fade-up');
    if (fadeUps.length) {
      tl.fromTo(fadeUps,
        { opacity: 0, y: 18 },
        { opacity: 1, y: 0, duration: 0.55, stagger: 0.07 },
        0
      );
    }

    // 2. Entrada de tarjetas
    const cards = slideEl.querySelectorAll('.anim-card');
    if (cards.length) {
      tl.fromTo(cards,
        { opacity: 0, y: 20 },
        { opacity: 1, y: 0, duration: 0.55, stagger: 0.08 },
        0.12
      );
    }

    // 3. Barras visibles fuera de data-step
    const directBars = Array.from(slideEl.querySelectorAll('.bar-fill')).filter(function (b) {
      return !b.closest('[data-step]');
    });
    if (directBars.length) {
      tl.fromTo(directBars,
        { scaleX: 0 },
        { scaleX: 1, duration: 0.72, stagger: 0.09, ease: 'power2.out' },
        0.26
      );
    }

    // 4. Contadores fuera de data-step (y fuera de slide 8 TSP que se dispara en step 1)
    const directCounters = Array.from(slideEl.querySelectorAll('[data-count-to]')).filter(function (c) {
      if (c.closest('[data-step]')) return false;
      if (slideNum === 8 && c.dataset.countTo === '-9.61') return false;
      return true;
    });
    if (directCounters.length) {
      animateCounters(directCounters, tl, 0.25);
    }

    // 5. Coreografías dedicadas por diapositiva
    if (slideNum === 1) {
      const heroPhone = slideEl.querySelector('.anim-hero-phone');
      if (heroPhone) {
        tl.fromTo(heroPhone,
          { opacity: 0, y: 32, scale: 0.96 },
          {
            opacity: 1,
            y: 0,
            scale: 1,
            duration: 0.75,
            onComplete: function () {
              idleFloatTween = gsap.to(heroPhone, {
                y: -7,
                duration: 2.8,
                ease: 'sine.inOut',
                yoyo: true,
                repeat: -1
              });
            }
          },
          0.18
        );
      }
    }

    if (slideNum === 2) {
      const routes = slideEl.querySelectorAll('.s2-route');
      routes.forEach(function (r) {
        prepStrokeHidden(r);
        tl.to(r, { strokeDashoffset: 0, duration: 0.85, ease: 'power2.inOut' }, 0.28);
      });
      const pulses = slideEl.querySelectorAll('.s2-pulse');
      if (pulses.length) {
        tl.fromTo(pulses,
          { scale: 0.5, opacity: 0.85, transformOrigin: 'center center' },
          { scale: 1.5, opacity: 0, duration: 1.6, repeat: -1, stagger: 0.5, ease: 'power1.out' },
          0.5
        );
      }
    }

    if (slideNum === 3) {
      const cols = slideEl.querySelectorAll('.anim-col');
      if (cols.length) {
        tl.fromTo(cols,
          { opacity: 0, y: 24 },
          { opacity: 1, y: 0, duration: 0.55, stagger: 0.09 },
          0.14
        );
      }
    }

    if (slideNum === 4) {
      const layers = slideEl.querySelectorAll('.anim-layer');
      const flows = slideEl.querySelectorAll('.s4-flow');
      if (layers.length) {
        tl.fromTo(layers,
          { opacity: 0, x: 24 },
          { opacity: 1, x: 0, duration: 0.52, stagger: 0.14 },
          0.14
        );
      }
      flows.forEach(function (f, idx) {
        prepStrokeHidden(f);
        tl.to(f, { strokeDashoffset: 0, duration: 0.35, ease: 'power2.out' }, 0.32 + idx * 0.16);
      });
    }

    if (slideNum === 5) {
      const compactCells = slideEl.querySelectorAll('.s5-compact-row rect, .s5-compact-edges rect');
      if (compactCells.length) {
        tl.fromTo(compactCells,
          { opacity: 0, y: 12 },
          { opacity: 1, y: 0, duration: 0.4, stagger: 0.04 },
          0.25
        );
      }
    }

    if (slideNum === 6) {
      const primary = slideEl.querySelector('#s6-route-primary');
      if (primary) {
        prepStrokeHidden(primary);
        tl.to(primary, { strokeDashoffset: 0, duration: 0.85, ease: 'power2.inOut' }, 0.25);
      }
    }

    if (slideNum === 7) {
      const curve = slideEl.querySelector('#s7-curve');
      const area = slideEl.querySelector('.s7-area');
      const tags = slideEl.querySelectorAll('.s7-regen-tag');
      if (curve) {
        prepStrokeHidden(curve);
        tl.to(curve, { strokeDashoffset: 0, duration: 0.95, ease: 'power2.inOut' }, 0.22);
      }
      if (area) {
        tl.fromTo(area, { opacity: 0 }, { opacity: 1, duration: 0.7 }, 0.42);
      }
      if (tags.length) {
        tl.fromTo(tags,
          { opacity: 0, y: 10 },
          { opacity: 1, y: 0, duration: 0.45, stagger: 0.14 },
          0.58
        );
      }
    }

    if (slideNum === 8) {
      const greedy = slideEl.querySelector('#s8-tsp-greedy');
      if (greedy) {
        prepStrokeHidden(greedy);
        tl.to(greedy, { strokeDashoffset: 0, duration: 0.75, ease: 'power2.inOut' }, 0.26);
      }
    }

    if (slideNum === 9) {
      // Secuencia automática: 1. Bits Bloom → 2. Raíz → Interno → Hoja B+ → 3. MST
      const hitBits = slideEl.querySelectorAll('.bloom-bit.is-hit');
      hitBits.forEach(function (bit, idx) {
        tl.call(function () {
          bit.classList.add('is-lit');
        }, null, 0.22 + idx * 0.065);
      });

      const rootNode = slideEl.querySelector('#s9-node-root');
      const edge1 = slideEl.querySelector('#s9-edge-1');
      const midNode = slideEl.querySelector('#s9-node-mid');
      const edge2 = slideEl.querySelector('#s9-edge-2');
      const leafNode = slideEl.querySelector('#s9-node-leaf');

      tl.call(function () { if (rootNode) rootNode.classList.add('is-active'); }, null, 0.65);
      if (edge1) tl.to(edge1, { strokeDashoffset: 0, duration: 0.34, ease: 'power2.out' }, 0.76);
      tl.call(function () { if (midNode) midNode.classList.add('is-active'); }, null, 0.96);
      if (edge2) tl.to(edge2, { strokeDashoffset: 0, duration: 0.34, ease: 'power2.out' }, 1.06);
      tl.call(function () { if (leafNode) leafNode.classList.add('is-active'); }, null, 1.24);

      const mstEdges = slideEl.querySelectorAll('#s9-mst-edges .svg-path-draw');
      mstEdges.forEach(function (edge, idx) {
        prepStrokeHidden(edge);
        tl.to(edge, { strokeDashoffset: 0, duration: 0.42, ease: 'power2.out' }, 0.35 + idx * 0.11);
      });
    }

    if (slideNum === 10) {
      const phones = slideEl.querySelectorAll('.anim-phone');
      if (phones.length) {
        tl.fromTo(phones,
          { opacity: 0, y: 34, scale: 0.96 },
          { opacity: 1, y: 0, scale: 1, duration: 0.65, stagger: 0.11 },
          0.14
        );
      }
    }

    if (slideNum === 12) {
      const lines = slideEl.querySelectorAll('.concl-line');
      if (lines.length) {
        tl.fromTo(lines,
          { scaleX: 0 },
          { scaleX: 1, duration: 0.6, stagger: 0.12, ease: 'power2.out' },
          0.26
        );
      }
    }
  }

  /* ------------------------------------------------------------------------
     Revelado de pasos internos (data-step="1")
     ------------------------------------------------------------------------ */
  function playStep(slideEl, slideNum, stepNumber) {
    const targets = slideEl.querySelectorAll('[data-step="' + stepNumber + '"]');
    if (stepTimeline) {
      stepTimeline.kill();
      stepTimeline = null;
    }

    if (!hasGsap || isReducedMotion) {
      targets.forEach(function (t) {
        t.style.opacity = '1';
        t.style.transform = 'none';
      });
      return;
    }

    const st = gsap.timeline({ defaults: { ease: 'power3.out' } });
    stepTimeline = st;

    if (targets.length) {
      st.fromTo(targets,
        { opacity: 0, y: 22, scale: 0.97 },
        { opacity: 1, y: 0, scale: 1, duration: 0.58, stagger: 0.08 },
        0
      );
    }

    // Slide 06 Step 1: Bloqueo rojo + desvío óptimo azul
    if (slideNum === 6 && stepNumber === 1) {
      const primary = slideEl.querySelector('#s6-route-primary');
      const detour = slideEl.querySelector('#s6-route-detour');
      const block = slideEl.querySelector('#s6-roadblock');
      if (block) {
        st.fromTo(block,
          { opacity: 0, scale: 0.45, transformOrigin: 'center center' },
          { opacity: 1, scale: 1, duration: 0.42, ease: 'power3.out' },
          0
        );
      }
      if (primary) {
        st.to(primary, { opacity: 0.28, duration: 0.35 }, 0.08);
      }
      if (detour) {
        prepStrokeHidden(detour);
        detour.style.opacity = '1';
        st.to(detour, { strokeDashoffset: 0, duration: 0.78, ease: 'power2.inOut' }, 0.22);
      }
    }

    // Slide 08 Step 1: Ruta TSP óptima + barras comparativas + contador -9.61%
    if (slideNum === 8 && stepNumber === 1) {
      const greedy = slideEl.querySelector('#s8-tsp-greedy');
      const opt = slideEl.querySelector('#s8-tsp-opt');
      const stepBars = slideEl.querySelectorAll('[data-step="1"] .bar-fill');
      const tspBadge = slideEl.querySelector('[data-count-to="-9.61"]');

      if (greedy) st.to(greedy, { opacity: 0.26, duration: 0.35 }, 0);
      if (opt) {
        prepStrokeHidden(opt);
        opt.style.opacity = '1';
        st.to(opt, { strokeDashoffset: 0, duration: 0.8, ease: 'power2.inOut' }, 0.08);
      }
      if (stepBars.length) {
        st.fromTo(stepBars,
          { scaleX: 0 },
          { scaleX: 1, duration: 0.7, stagger: 0.09, ease: 'power2.out' },
          0.16
        );
      }
      if (tspBadge) {
        animateCounters([tspBadge], st, 0.16);
      }
    }
  }

  /* ------------------------------------------------------------------------
     Transición principal entre diapositivas
     ------------------------------------------------------------------------ */
  function updateHud() {
    const numStr = String(currentIndex + 1).padStart(2, '0');
    const totStr = String(totalSlides).padStart(2, '0');
    if (slideCounter) slideCounter.textContent = numStr + ' / ' + totStr;
    if (progressBar) {
      progressBar.style.width = ((currentIndex + 1) / totalSlides * 100).toFixed(2) + '%';
    }
    document.body.classList.toggle('is-interior', currentIndex > 0);
    if (history.replaceState) {
      history.replaceState(null, '', '#' + (currentIndex + 1));
    }
  }

  function goToSlide(nextIdx, direction) {
    if (nextIdx < 0 || nextIdx >= totalSlides) return;
    if (nextIdx === currentIndex && activeTimeline) return;

    const prevSlide = slides[currentIndex];
    const nextSlide = slides[nextIdx];
    const slideNum = nextIdx + 1;

    currentIndex = nextIdx;
    currentStep = 0;

    slides.forEach(function (s, i) {
      if (i !== nextIdx && s !== prevSlide) {
        s.classList.remove('is-active');
        if (hasGsap) gsap.set(s, { opacity: 0, visibility: 'hidden', x: 0 });
      }
    });

    if (prevSlide && prevSlide !== nextSlide) {
      prevSlide.classList.remove('is-active');
      if (hasGsap && !isReducedMotion) {
        gsap.to(prevSlide, {
          opacity: 0,
          x: direction >= 0 ? -24 : 24,
          duration: 0.32,
          ease: 'power2.in',
          onComplete: function () {
            gsap.set(prevSlide, { visibility: 'hidden', x: 0 });
          }
        });
      } else {
        prevSlide.style.opacity = '0';
        prevSlide.style.visibility = 'hidden';
      }
    }

    nextSlide.classList.add('is-active');
    if (hasGsap && !isReducedMotion) {
      gsap.fromTo(nextSlide,
        { opacity: 0, visibility: 'visible', x: direction >= 0 ? 24 : -24 },
        { opacity: 1, x: 0, duration: 0.42, ease: 'power3.out' }
      );
    } else {
      nextSlide.style.opacity = '1';
      nextSlide.style.visibility = 'visible';
      nextSlide.style.transform = 'none';
    }

    updateHud();
    playSlideChoreography(nextSlide, slideNum);
  }

  function nextAction() {
    const activeSlide = slides[currentIndex];
    const maxStep = getMaxStep(activeSlide);
    if (!isReducedMotion && currentStep < maxStep) {
      currentStep += 1;
      playStep(activeSlide, currentIndex + 1, currentStep);
      return;
    }
    if (currentIndex < totalSlides - 1) {
      goToSlide(currentIndex + 1, 1);
    }
  }

  function prevAction() {
    if (currentStep > 0) {
      currentStep = 0;
      playSlideChoreography(slides[currentIndex], currentIndex + 1);
      return;
    }
    if (currentIndex > 0) {
      goToSlide(currentIndex - 1, -1);
    }
  }

  /* ------------------------------------------------------------------------
     Teclado, botones y gestos táctiles
     ------------------------------------------------------------------------ */
  document.addEventListener('keydown', function (e) {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    const tag = (e.target && e.target.tagName) ? e.target.tagName.toLowerCase() : '';
    if (tag === 'input' || tag === 'textarea') return;

    if (e.key === 'ArrowRight' || e.key === ' ' || e.key === 'PageDown') {
      e.preventDefault();
      nextAction();
    } else if (e.key === 'ArrowLeft' || e.key === 'PageUp') {
      e.preventDefault();
      prevAction();
    } else if (e.key === 'Home') {
      e.preventDefault();
      goToSlide(0, -1);
    } else if (e.key === 'End') {
      e.preventDefault();
      goToSlide(totalSlides - 1, 1);
    } else if (e.key === 'f' || e.key === 'F') {
      e.preventDefault();
      toggleFullscreen();
    }
  });

  if (btnNext) btnNext.addEventListener('click', nextAction);
  if (btnPrev) btnPrev.addEventListener('click', prevAction);

  // Soporte táctil horizontal discreto
  let touchStartX = 0;
  document.addEventListener('touchstart', function (e) {
    if (e.touches.length === 1) touchStartX = e.touches[0].clientX;
  }, { passive: true });
  document.addEventListener('touchend', function (e) {
    if (e.changedTouches.length !== 1) return;
    const dx = e.changedTouches[0].clientX - touchStartX;
    if (Math.abs(dx) > 60) {
      if (dx < 0) nextAction();
      else prevAction();
    }
  }, { passive: true });

  /* ------------------------------------------------------------------------
     Tema Oscuro (por defecto) ↔ Modo Claro (respaldo proyector)
     ------------------------------------------------------------------------ */
  function getCurrentTheme() {
    return (themeMeta && themeMeta.content === 'light') ? 'light' : 'dark';
  }

  function applyTheme(mode, persist) {
    if (themeMeta) themeMeta.content = mode;
    if (persist) {
      try {
        localStorage.setItem('punomaps-deck-theme', mode);
      } catch (e) {}
    }
    drawNetworkOnce();
  }

  if (btnTheme) {
    btnTheme.addEventListener('click', function () {
      const next = getCurrentTheme() === 'dark' ? 'light' : 'dark';
      applyTheme(next, true);
    });
  }

  window.addEventListener('storage', function (e) {
    if (e.key === 'punomaps-deck-theme' && (e.newValue === 'light' || e.newValue === 'dark')) {
      applyTheme(e.newValue, false);
    }
  });

  function toggleFullscreen() {
    if (!document.fullscreenElement) {
      if (document.documentElement.requestFullscreen) {
        document.documentElement.requestFullscreen().catch(function () {});
      }
    } else if (document.exitFullscreen) {
      document.exitFullscreen().catch(function () {});
    }
  }

  if (btnFullscreen) btnFullscreen.addEventListener('click', toggleFullscreen);

  /* ------------------------------------------------------------------------
     Detección automática de capturas reales en assets/screenshots/
     ------------------------------------------------------------------------ */
  document.querySelectorAll('.phone-shot').forEach(function (img) {
    function markIfReady() {
      if (img.complete && img.naturalWidth > 0) {
        img.classList.add('is-loaded');
      }
    }
    img.addEventListener('load', markIfReady);
    img.addEventListener('error', function () {
      img.classList.remove('is-loaded');
    });
    markIfReady();
  });

  /* ------------------------------------------------------------------------
     Canvas de Fondo: Red de Grafos Viales (interactivo al cursor en Portada)
     ------------------------------------------------------------------------ */
  const canvas = document.getElementById('bg-network');
  const ctx = canvas ? canvas.getContext('2d') : null;
  let nodes = [];
  let cw = 0;
  let ch = 0;
  const pointer = { x: -9999, y: -9999 };
  let rafId = null;

  function initNetwork() {
    if (!canvas || !ctx) return;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    cw = window.innerWidth;
    ch = window.innerHeight;
    canvas.width = Math.floor(cw * dpr);
    canvas.height = Math.floor(ch * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

    const count = Math.max(36, Math.min(68, Math.floor((cw * ch) / 22000)));
    nodes = [];
    for (let i = 0; i < count; i++) {
      nodes.push({
        x: Math.random() * cw,
        y: Math.random() * ch,
        vx: (Math.random() - 0.5) * 0.34,
        vy: (Math.random() - 0.5) * 0.34,
        r: 1.6 + Math.random() * 1.9,
        phase: Math.random() * Math.PI * 2,
        accent: i % 4 === 0
      });
    }
    drawNetworkOnce();
  }

  function drawNetworkOnce() {
    if (!ctx) return;
    ctx.clearRect(0, 0, cw, ch);
    const isLight = getCurrentTheme() === 'light';
    const edgeRgb = isLight ? '30, 64, 175' : '56, 189, 248';
    const greenRgb = isLight ? '5, 150, 105' : '59, 178, 115';
    const maxDist = 165;

    for (let i = 0; i < nodes.length; i++) {
      const a = nodes[i];
      for (let j = i + 1; j < nodes.length; j++) {
        const b = nodes[j];
        const dx = a.x - b.x;
        const dy = a.y - b.y;
        const dist = Math.hypot(dx, dy);
        if (dist < maxDist) {
          const alpha = (1 - dist / maxDist) * (isLight ? 0.16 : 0.22);
          ctx.strokeStyle = 'rgba(' + (a.accent ? greenRgb : edgeRgb) + ',' + alpha.toFixed(3) + ')';
          ctx.lineWidth = 1;
          ctx.beginPath();
          ctx.moveTo(a.x, a.y);
          ctx.lineTo(b.x, b.y);
          ctx.stroke();
        }
      }
    }

    const now = performance.now() * 0.002;
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      const pulse = 0.55 + 0.45 * Math.sin(now + n.phase);
      ctx.fillStyle = n.accent
        ? 'rgba(' + greenRgb + ',' + (0.35 + pulse * 0.45).toFixed(2) + ')'
        : 'rgba(' + edgeRgb + ',' + (0.24 + pulse * 0.36).toFixed(2) + ')';
      ctx.beginPath();
      ctx.arc(n.x, n.y, n.r, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  function tickNetwork() {
    if (!ctx || isReducedMotion) return;

    // Animar suavemente en portada (más liviano en slides interiores)
    const speed = currentIndex === 0 ? 1 : 0.32;
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      n.x += n.vx * speed;
      n.y += n.vy * speed;

      if (n.x < 0 || n.x > cw) n.vx *= -1;
      if (n.y < 0 || n.y > ch) n.vy *= -1;

      if (currentIndex === 0) {
        const dx = pointer.x - n.x;
        const dy = pointer.y - n.y;
        const d = Math.hypot(dx, dy);
        if (d > 10 && d < 180) {
          n.x += (dx / d) * 0.18;
          n.y += (dy / d) * 0.18;
        }
      }
    }

    drawNetworkOnce();
    rafId = window.requestAnimationFrame(tickNetwork);
  }

  window.addEventListener('mousemove', function (e) {
    pointer.x = e.clientX;
    pointer.y = e.clientY;
  }, { passive: true });

  window.addEventListener('mouseleave', function () {
    pointer.x = -9999;
    pointer.y = -9999;
  });

  window.addEventListener('resize', initNetwork);

  reducedMotionQuery.addEventListener('change', function (e) {
    isReducedMotion = e.matches;
    if (isReducedMotion && rafId) {
      window.cancelAnimationFrame(rafId);
      rafId = null;
      drawNetworkOnce();
    } else if (!isReducedMotion && !rafId) {
      rafId = window.requestAnimationFrame(tickNetwork);
    }
  });

  /* ------------------------------------------------------------------------
     Arranque inicial
     ------------------------------------------------------------------------ */
  initNetwork();
  if (!isReducedMotion) {
    rafId = window.requestAnimationFrame(tickNetwork);
  }

  const hashNum = parseInt((window.location.hash || '').replace('#', ''), 10);
  const startIdx = (!Number.isNaN(hashNum) && hashNum >= 1 && hashNum <= totalSlides) ? hashNum - 1 : 0;

  slides.forEach(function (s, idx) {
    if (idx === startIdx) {
      s.classList.add('is-active');
      s.style.opacity = '1';
      s.style.visibility = 'visible';
    } else {
      s.classList.remove('is-active');
      s.style.opacity = '0';
      s.style.visibility = 'hidden';
    }
  });

  currentIndex = startIdx;
  currentStep = 0;
  updateHud();
  playSlideChoreography(slides[currentIndex], currentIndex + 1);
})();
