// Project Colony landing (P2): lazy clips, hotbar, research tree, news filters. No dependencies.
(function () {
  'use strict';
  var reduce = matchMedia('(prefers-reduced-motion: reduce)');
  var R = '../../assets/sprites/resources/1x/';

  // ---- Clips: load near the viewport, play only while on screen, never with reduced motion ----------
  var hero = document.querySelector('.hero__clip');
  function heroMotion() { if (!hero) return; if (reduce.matches) hero.pause(); else { var p = hero.play(); if (p && p.catch) p.catch(function () {}); } }
  if (reduce.addEventListener) reduce.addEventListener('change', heroMotion);

  var lazy = [].slice.call(document.querySelectorAll('video.lazy'));
  function load(v) {
    if (v.dataset.loaded) return;
    v.dataset.loaded = '1';
    [].forEach.call(v.querySelectorAll('source[data-src]'), function (s) { s.src = s.dataset.src; });
    v.load();
  }
  if (reduce.matches) {
    lazy.forEach(function (v) { v.removeAttribute('autoplay'); });
  } else if ('IntersectionObserver' in window) {
    var near = new IntersectionObserver(function (es) {
      es.forEach(function (e) { if (e.isIntersecting) { load(e.target); near.unobserve(e.target); } });
    }, { rootMargin: '600px 0px' });
    var vis = new IntersectionObserver(function (es) {
      es.forEach(function (e) {
        var v = e.target;
        if (e.isIntersecting && !reduce.matches) { load(v); var p = v.play(); if (p && p.catch) p.catch(function () {}); }
        else v.pause();
      });
    }, { threshold: 0.15 });
    lazy.forEach(function (v) { near.observe(v); vis.observe(v); });
    if (hero) new IntersectionObserver(function (es) { es.forEach(function (e) { if (e.isIntersecting) heroMotion(); else hero.pause(); }); }).observe(hero);
  } else {
    lazy.forEach(load);
  }

  // ---- Reveal panels (stepped, whole pixels) --------------------------------------------------------
  var rev = [].slice.call(document.querySelectorAll('.reveal'));
  if (!reduce.matches && 'IntersectionObserver' in window) {
    var ro = new IntersectionObserver(function (es) {
      es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('is-in'); ro.unobserve(e.target); } });
    }, { rootMargin: '0px 0px -8% 0px' });
    rev.forEach(function (el) { ro.observe(el); });
  } else rev.forEach(function (el) { el.classList.add('is-in'); });

  // ---- Hotbar = feature index. Text is the game's own (sim/defs.gd), plus one line on what it means. --
  function ico(name, n) { return { i: name, n: n || 0 }; }
  var B = {
    'shelter': { name: 'Shelter', cat: 'Housing', quote: 'Sleeps 4 colonists through cold nights and storms.',
      feature: 'Your first job after landing: get everyone under a roof before the first cold night.', recipe: null },
    'campfire': { name: 'Campfire', cat: 'Survival', quote: 'Warmth and light at night. Night creatures stay out of its light.',
      feature: 'Nights are dark, and something walks in them. Keep the fire going.', recipe: null },
    'house': { name: 'House', cat: 'Housing', quote: 'Homes 6 colonists. Free beds plus spare food bring new settlers.',
      feature: 'Settlers arrive and families grow when there is room and food to spare.', recipe: null },
    'storage': { name: 'Storage', cat: 'Storage', quote: 'Holds 300 more goods. Colonists and the hero drop goods off here.',
      feature: 'Haulers keep goods moving between storage and workshops. Lay roads and everyone walks faster.', recipe: null },
    'mill': { name: 'Mill', cat: 'Food', quote: 'Grinds wheat into flour.',
      feature: 'Farms grow the wheat, the mill grinds it and a bakery bakes it: 3 meals a loaf. Ranches add wool and meat.',
      recipe: [[ico('wheat')], [ico('flour')], [ico('bread')]] },
    'sawmill': { name: 'Sawmill', cat: 'Industry', quote: 'Saws logs into planks (1 log = 2 planks).',
      feature: 'Woodcutters chop the forest, haulers bring the logs, and planks go into nearly everything you build.',
      recipe: [[ico('logs', 1)], [ico('planks', 2)]] },
    'smelter': { name: 'Smelter', cat: 'Industry', quote: 'Smelts iron ore with coal into iron.',
      feature: 'Research mining, put a mine on an iron or coal deposit, and the smelter turns both into iron.',
      recipe: [[ico('iron-ore', 1), ico('coal', 1)], [ico('iron', 1)]] },
    'coal-generator': { name: 'Coal generator', cat: 'Power', quote: 'A stoker burns coal for 10 power. Connect it with power poles.',
      feature: 'Or put up wind turbines: free power that rises and falls with the wind, doubled in storms.',
      recipe: [[ico('coal', 1)], [{ t: '10 power' }]] },
    'machine-shop': { name: 'Machine shop', cat: 'Industry', quote: 'Makes parts from iron. Needs power.',
      feature: 'Powered machines wear down and slow; haulers bring a part to set them right.',
      recipe: [[ico('iron', 2)], [ico('parts', 1)]] }
  };
  var ALT = { 'iron-ore': 'Iron ore', 'coal': 'Coal', 'iron': 'Iron', 'parts': 'Parts', 'logs': 'Logs', 'planks': 'Planks', 'wheat': 'Wheat', 'flour': 'Flour', 'bread': 'Bread' };
  var SIZE = { 'iron-ore': [28, 30], 'coal': [28, 28], 'iron': [32, 28], 'parts': [32, 32], 'logs': [32, 30], 'planks': [32, 28], 'wheat': [30, 32], 'flour': [30, 32], 'bread': [32, 26] };
  var $ = function (id) { return document.getElementById(id); };
  function recipeHTML(r) {
    if (!r) return '';
    return r.map(function (group) {
      return group.map(function (it) {
        if (it.t) return '<span class="n">' + it.t + '</span>';
        var s = SIZE[it.i];
        return (it.n ? '<span class="n">' + it.n + '</span>' : '') + '<img src="' + R + it.i + '.png" width="' + s[0] + '" height="' + s[1] + '" alt="' + ALT[it.i] + '">';
      }).join('<span class="n" aria-hidden="true">+</span>');
    }).join('<span class="arrow" aria-hidden="true">&gt;</span>');
  }
  var slots = [].slice.call(document.querySelectorAll('.slot'));
  function pick(i) {
    var el = slots[i]; if (!el) return;
    slots.forEach(function (s) { s.setAttribute('aria-pressed', s === el ? 'true' : 'false'); });
    var b = B[el.dataset.b];
    $('strip-name').textContent = b.name; $('strip-cat').textContent = b.cat;
    $('strip-quote').textContent = b.quote; $('strip-feature').textContent = b.feature;
    $('strip-recipe').innerHTML = recipeHTML(b.recipe);
  }
  slots.forEach(function (s, i) { s.addEventListener('click', function () { pick(i); }); });
  // Number keys pick a slot while the hotbar is on screen, like the game's hotbar.
  var build = $('build'), buildOn = false;
  if (build && 'IntersectionObserver' in window) new IntersectionObserver(function (es) { buildOn = es[0].isIntersecting; }, { threshold: 0.3 }).observe(build);
  document.addEventListener('keydown', function (e) {
    if (!buildOn || e.altKey || e.ctrlKey || e.metaKey) return;
    var t = e.target.tagName; if (t === 'INPUT' || t === 'TEXTAREA') return;
    var n = parseInt(e.key, 10); if (n >= 1 && n <= slots.length) { pick(n - 1); }
  });
  if (slots.length) pick(0);

  // ---- Research tree (sim/tech.gd: the game's 16 techs, laid out by its own col/row) -----------------
  var T = [
    ['mining', 'Mining', 20, [], 'Dig iron ore and coal from deposits with mines.', 0, 0, 'Mine'],
    ['fire_safety', 'Fire safety', 25, [], 'Wells help colonists put out fires nearby.', 0, 5, 'Well'],
    ['work_orders', 'Work orders', 30, [], 'Set production targets and priorities for buildings.', 0, 3, ''],
    ['carts', 'Hand carts', 20, [], 'Haulers push hand carts: three times the load per trip off the ground, and it feels lighter.', 0, 4, ''],
    ['smelting', 'Smelting', 40, ['mining'], 'Smelt iron ore with coal into iron.', 1, 0, 'Smelter'],
    ['better_tools', 'Better tools', 40, ['mining'], 'Gathering is 25% faster.', 1, 1, ''],
    ['roads', 'Roads', 40, ['mining'], 'Build roads that everyone walks faster on.', 1, 2, ''],
    ['power', 'Power', 60, ['smelting'], 'Burn coal for power and carry it with poles.', 2, 0, 'Coal generator, power pole'],
    ['logistics', 'Logistics', 50, ['work_orders'], 'Haulers restock buildings and idle workers are assigned automatically.', 1, 3, ''],
    ['machining', 'Machining', 80, ['power'], 'Machine shops turn iron into parts.', 3, 0, 'Machine shop'],
    ['wind_power', 'Wind power', 70, ['power'], 'Wind turbines make free power that follows the wind.', 3, 1, 'Wind turbine'],
    ['deep_mining', 'Deep mining', 60, ['better_tools', 'smelting'], 'Mines dig 25% faster.', 2, 1, ''],
    ['blast_furnace', 'Blast furnace', 70, ['smelting'], 'Smelters work 25% faster.', 2, 2, ''],
    ['long_wires', 'Long wires', 50, ['power'], 'Power poles reach 50% farther.', 3, 2, ''],
    ['maintenance', 'Maintenance', 60, ['machining'], 'Machines wear out half as fast.', 4, 0, ''],
    ['big_storage', 'Big storage', 60, ['logistics'], 'Warehouses hold 50% more.', 2, 3, '']
  ];
  var tree = $('tree');
  if (tree) {
    var CW = 192, RH = 54, DX = 219, DY = 72, byId = {};
    var svg = '<svg width="1068" height="414" aria-hidden="true">';
    var ink = '', lit = '';
    function hseg(x0, x1, y) { var a = Math.min(x0, x1), w = Math.abs(x1 - x0); ink += '<rect x="' + a + '" y="' + (y - 4) + '" width="' + w + '" height="9"/>'; lit += '<rect x="' + a + '" y="' + (y - 1) + '" width="' + w + '" height="3"/>'; }
    function vseg(x, y0, y1) { var a = Math.min(y0, y1), h = Math.abs(y1 - y0); ink += '<rect x="' + (x - 4) + '" y="' + (a - 4) + '" width="9" height="' + (h + 9) + '"/>'; lit += '<rect x="' + (x - 1) + '" y="' + (a - 1) + '" width="3" height="' + (h + 3) + '"/>'; }
    T.forEach(function (t) { byId[t[0]] = t; });
    T.forEach(function (t) {
      t[3].forEach(function (rid) {
        var r = byId[rid], x0 = r[5] * DX + CW, y0 = r[6] * DY + RH / 2, x1 = t[5] * DX, y1 = t[6] * DY + RH / 2, xm = x1 - 13;
        hseg(x0, xm, y0); if (y0 !== y1) vseg(xm, y0, y1); hseg(xm, x1, y1);
      });
    });
    svg += '<g fill="#1d1728">' + ink + '</g><g fill="#d9a56c">' + lit + '</g></svg>';
    var html = svg;
    T.forEach(function (t, i) {
      html += '<button class="tech f-slot" type="button" aria-pressed="' + (i === 0 ? 'true' : 'false') + '" data-i="' + i + '" style="left:' + (t[5] * DX) + 'px;top:' + (t[6] * DY) + 'px">' + t[1] + '</button>';
    });
    tree.innerHTML = html;
    var techs = [].slice.call(tree.querySelectorAll('.tech'));
    var showTech = function (i) {
      var t = T[i];
      techs.forEach(function (b, j) { b.setAttribute('aria-pressed', j === i ? 'true' : 'false'); });
      $('tech-name').textContent = t[1];
      $('tech-desc').textContent = t[4];
      var needs = t[3].map(function (r) { return byId[r][1]; }).join(' and ');
      $('tech-meta').textContent = t[2] + ' research points' + (needs ? ' · needs ' + needs : ' · no prerequisites') + (t[7] ? ' · unlocks ' + t[7] : '');
    };
    techs.forEach(function (b) {
      var i = +b.dataset.i;
      b.addEventListener('click', function () { showTech(i); });
      b.addEventListener('mouseenter', function () { showTech(i); });
      b.addEventListener('focus', function () { showTech(i); });
    });
    showTech(0);
  }

  // ---- Top bar Download: the Mac zip on a Mac, the Windows zip everywhere else (both are in the hero) --
  var dl = document.getElementById('bar-dl');
  if (dl && /Macintosh/.test(navigator.userAgent)) dl.href = dl.dataset.mac;

  // ---- News feed filters ---------------------------------------------------------------------------
  var fbtns = [].slice.call(document.querySelectorAll('.filters .btn'));
  var rows = [].slice.call(document.querySelectorAll('.feed li'));
  fbtns.forEach(function (b) {
    b.addEventListener('click', function () {
      var g = b.dataset.g;
      fbtns.forEach(function (x) { x.setAttribute('aria-pressed', x === b ? 'true' : 'false'); });
      rows.forEach(function (r) { r.hidden = !(g === 'all' || r.dataset.g === g || r.dataset.g === 'now'); });
    });
  });
})();
