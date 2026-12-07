/* Project Colony landing, direction "timelapse". No dependencies, no network requests beyond this site's own files. */
(function () {
  'use strict';
  var reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var hasIO = 'IntersectionObserver' in window;

  /* ---- stops: fog clears and buildings go up the first time each stop comes into view ---- */
  var stops = document.querySelectorAll('.stop');
  if (reduce || !hasIO) {
    stops.forEach(function (s) { s.classList.add('is-seen'); });
  } else {
    var seen = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (e.isIntersecting) { e.target.classList.add('is-seen'); seen.unobserve(e.target); }
      });
    }, { rootMargin: '0px 0px -12% 0px', threshold: 0 });
    stops.forEach(function (s) { seen.observe(s); });
  }

  /* ---- gameplay clips: load near the viewport, play only while on screen, never under reduced motion ---- */
  var clips = document.querySelectorAll('video[data-lazy]');
  function loadClip(v) {
    if (v.dataset.loaded) return;
    v.querySelectorAll('source[data-src]').forEach(function (s) { s.src = s.dataset.src; });
    v.dataset.loaded = '1';
    v.load();
  }
  if (!reduce && hasIO) {
    var near = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) { if (e.isIntersecting) { loadClip(e.target); near.unobserve(e.target); } });
    }, { rootMargin: '600px 0px' });
    var onScreen = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        var v = e.target;
        if (e.isIntersecting) { loadClip(v); var p = v.play(); if (p && p.catch) p.catch(function () {}); }
        else { v.pause(); }
      });
    }, { threshold: 0.1 });
    clips.forEach(function (v) { near.observe(v); onScreen.observe(v); });
  }

  /* ---- hero: pause the timelapse when it scrolls away; show the quick-download bar ---- */
  var hero = document.querySelector('.hero');
  var heroVideo = document.getElementById('hero-video');
  var bar = document.querySelector('.bar');
  if (hasIO && hero) {
    new IntersectionObserver(function (entries) {
      var visible = entries[0].isIntersecting;
      if (bar) bar.classList.toggle('is-on', !visible);
      if (heroVideo && !reduce) {
        if (visible) { var p = heroVideo.play(); if (p && p.catch) p.catch(function () {}); }
        else heroVideo.pause();
      }
    }, { threshold: 0.15 }).observe(hero);
  }

  /* ---- a settler walks the road while you scroll ---- */
  var walker = document.querySelector('.walker');
  if (walker && !reduce) {
    var idle;
    window.addEventListener('scroll', function () {
      walker.classList.add('is-walking');
      clearTimeout(idle);
      idle = setTimeout(function () { walker.classList.remove('is-walking'); }, 160);
    }, { passive: true });
  }
})();
