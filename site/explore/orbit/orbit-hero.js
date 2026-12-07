/* Project Colony, the Orbit page's hero: the game's "From Orbit" title screen drawn LIVE, frame for frame
   at the game's own speed (1x), seamless forever. A WebGL2 port of res://ui/home/designs/from_orbit/:
     design.gd        layout (_layout), the loop clock (state_at, LOOP_SECONDS = 240), the ship's orbit (_place_ship)
     space.gdshader   sky gradient, sun glare, nebula veils, three star layers   (GLSL kept verbatim below)
     globe.gdshader   the pixel-art planet: terrain, clouds, terminator, beacon  (GLSL kept verbatim below)
     ship.gd          the colony ship's views, lights and flame (_draw)
   What the game builds once at start-up is baked from the real game, bit-exact, by
   tools/orbit_port/orbit_ref.gd: orbit-surface.png (planet_map.gd: the world generator, seed 77),
   orbit-sky.png (R = planet_map.gd cloud cover, G/B = design.gd's FastNoiseLite nebula) and
   orbit-ship.png (ship.gd's three sprites). The shader colours are the design's own parameters.
   The scene is the game in a window the size of the hero in device px, at the game's pixel scale
   (k = floor(height / 360), GameTheme.scale_for), never narrower than 16:9; CSS object-fit crops it
   exactly like the clip it replaces. Runs only while the hero is on screen, the tab is visible and
   motion is on (html.still = one still frame). No WebGL2 or any failure: the <video> loads as before. */
(function () {
'use strict';

var LOOP = 240, SPIN_TURNS = 2, CLOUD_A_TURNS = 3, CLOUD_B_TURNS = 1, ORBITS = 2, SUN_SWINGS = 1;
var HALO = 14, TAU = Math.PI * 2;
var SIDE = 0, NOSE = 1, TAIL = 2;

/* design.gd's shader parameters and the ship's palette colours (game/art/palette.gd), as the game sets them */
var C = {
  ink: [0.113725491, 0.0901960805, 0.156862751, 1], atmo: [0.337254912, 0.701960802, 0.811764717],
  atmo_hi: [0.65882355, 0.90196079, 0.894117653], day_tint: [1, 0.964705884, 0.90196079],
  dusk_tint: [1, 0.690196096, 0.478431374], night_tint: [0.290196091, 0.352941185, 0.603921592],
  cloud_hi: [1, 0.972549021, 0.917647063], cloud_lo: [0.817647099, 0.852941155, 0.819607854],
  shadow_col: [0.159999996, 0.0900000036, 0.239999995], silhouette: [0.164705887, 0.149019614, 0.219607845],
  ember: [1, 0.603921592, 0.235294119], glint: [1, 0.972549021, 0.917647063], beacon: [0.62, -0.18],
  sky_top: [0.0705882385, 0.0549019612, 0.121568628], sky_bot: [0.164705887, 0.121568628, 0.270588249],
  neb_a: [0.298039228, 0.227450982, 0.470588237], neb_b: [0.141176477, 0.372549027, 0.431372553],
  glow: [1, 0.70588237, 0.352941185], star_hi: [1, 0.972549021, 0.917647063],
  star_warm: [1, 0.847058833, 0.41960785], star_cool: [0.623529434, 0.847058833, 1],
  FIRE2: [0.949019611, 0.525490224, 0.180392161], FIRE3: [1, 0.788235307, 0.290196091],
  FIRE4: [1, 0.952941179, 0.721568644], HEALTH3: [1, 0.541176498, 0.525490224],
  STAMINA3: [0.650980413, 0.890196085, 0.603921592], WHITE: [1, 0.972549021, 0.917647063]
};

var VS = '#version 300 es\n' +
  'in vec2 p;\n' +
  'uniform vec4 r;\n' +       // target rect in px, y down: x, y, w, h
  'uniform vec2 vp;\n' +      // target size in px
  'uniform vec4 uvr;\n' +     // uv at the rect's top-left (xy) and bottom-right (zw)
  'out vec2 uv;\n' +
  'void main() {\n' +
  '  uv = mix(uvr.xy, uvr.zw, p);\n' +
  '  vec2 q = (r.xy + p * r.zw) / vp;\n' +
  '  gl_Position = vec4(q.x * 2.0 - 1.0, 1.0 - q.y * 2.0, 0.0, 1.0);\n' +
  '}\n';

var HEAD = '#version 300 es\nprecision highp float;\nprecision highp int;\n' +
  '#define PI 3.1415926535897932384626433833\n#define TAU 6.2831853071795864769252867666\n' +
  'out vec4 frag_out;\n' +
  'const float B[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);\n' +
  'float bayer(vec2 a) {\n\tivec2 i = ivec2(mod(a, 4.0));\n\treturn (B[i.y * 4 + i.x] + 0.5) / 16.0;\n}\n';

/* space.gdshader, verbatim apart from: UV * rect_px -> the fragment's pixel centre (y down), the
   colour uniforms are vec3, and the nebula's R/G live in orbit-sky.png's G/B */
var SPACE_FS = HEAD +
  'uniform sampler2D nebula;\n' +
  'uniform vec2 rect_px;\nuniform float k;\nuniform float loop_t;\n' +
  'const float period = 768.0;\nconst vec2 neb_size = vec2(256.0, 128.0);\n' +
  'uniform vec3 sky_top;\nuniform vec3 sky_bot;\nuniform vec3 neb_a;\nuniform vec3 neb_b;\nuniform vec3 glow;\n' +
  'uniform vec3 star_hi;\nuniform vec3 star_warm;\nuniform vec3 star_cool;\n' +
  'float h21(vec2 c) { return fract(sin(dot(c, vec2(127.1, 311.7))) * 43758.5453); }\n' +
  'vec2 h22(vec2 c) { return fract(sin(vec2(dot(c, vec2(127.1, 311.7)), dot(c, vec2(269.5, 183.3)))) * 43758.5453); }\n' +
  'vec4 stars(vec2 spx, float turns, float cell, float dens, float big, float salt) {\n' +
  '\tfloat off = floor(fract(loop_t * turns) * period * k + 0.5);\n' +
  '\tvec2 a = vec2(mod(floor((spx.x + off) / k), period), floor(spx.y / k));\n' +
  '\tvec2 c = floor(a / cell);\n' +
  '\tfloat h = h21(c + salt);\n' +
  '\tif (h > dens) return vec4(0.0);\n' +
  '\tvec2 sp = floor(h22(c + salt * 1.7) * (cell - 4.0)) + 2.0;\n' +
  '\tvec2 dd = abs(a - c * cell - sp);\n' +
  '\tfloat m = dd.x + dd.y;\n' +
  '\tfloat hh = h21(c * 1.31 + salt + 7.0);\n' +
  '\tfloat tw = 0.6 + 0.4 * sin(TAU * (loop_t * floor(20.0 + hh * 40.0)) + hh * TAU);\n' +
  '\tvec3 col = hh < 0.2 ? star_warm : (hh > 0.8 ? star_cool : star_hi);\n' +
  '\tif (m < 0.5) return vec4(col, 0.45 + 0.55 * tw * (0.6 + 0.4 * big));\n' +
  '\tif (big > 0.5 && m < 1.5 && hh > 0.55) return vec4(col, 0.4 * tw);\n' +
  '\tif (big > 0.5 && hh > 0.9 && (dd.x < 0.5 || dd.y < 0.5) && m < 2.5) return vec4(col, 0.2 * tw * tw);\n' +
  '\treturn vec4(0.0);\n' +
  '}\n' +
  'void main() {\n' +
  '\tvec2 spx = vec2(gl_FragCoord.x, rect_px.y - gl_FragCoord.y);\n' +
  '\tvec2 a = floor(spx / k);\n' +
  '\tfloat canvas_h = rect_px.y / k;\n' +
  '\tfloat dith = bayer(a);\n' +
  '\tfloat g = clamp(a.y / canvas_h, 0.0, 1.0) * 5.0 + (dith - 0.5) * 0.9;\n' +
  '\tvec3 c = mix(sky_top, sky_bot, clamp(floor(g + 0.5) / 5.0, 0.0, 1.0));\n' +
  '\tfloat sd = length((a - vec2(-0.12, -0.25) * canvas_h) / canvas_h) + (dith - 0.5) * 0.05;\n' +
  '\tif (sd < 0.55) c = mix(c, glow, 0.11);\n' +
  '\telse if (sd < 0.85) c = mix(c, glow, 0.065);\n' +
  '\telse if (sd < 1.2) c = mix(c, glow, 0.03);\n' +
  '\tfloat noff = floor(fract(loop_t) * neb_size.x * 2.0 * k + 0.5);\n' +
  '\tvec2 na = vec2(floor((spx.x + noff) / k), a.y);\n' +
  '\tvec2 nt = texture(nebula, (floor(na / 2.0) + 0.5) / neb_size).gb;\n' +
  '\tfloat ndith = bayer(floor(na / 2.0));\n' +
  '\tif (nt.r > 0.62 + ndith * 0.12) c = mix(c, neb_a, 0.42);\n' +
  '\telse if (nt.r > 0.5 + ndith * 0.12) c = mix(c, neb_a, 0.22);\n' +
  '\tif (nt.g > 0.64 + ndith * 0.12) c = mix(c, neb_b, 0.3);\n' +
  '\telse if (nt.g > 0.54 + ndith * 0.12) c = mix(c, neb_b, 0.13);\n' +
  '\tvec4 s1 = stars(spx, 1.0, 8.0, 0.28, 0.0, 1.0);\n' +
  '\tvec4 s2 = stars(spx, 2.0, 16.0, 0.42, 0.0, 17.0);\n' +
  '\tvec4 s3 = stars(spx, 3.0, 32.0, 0.36, 1.0, 41.0);\n' +
  '\tc = mix(c, s1.rgb, s1.a * 0.55);\n' +
  '\tc = mix(c, s2.rgb, s2.a * 0.8);\n' +
  '\tc = mix(c, s3.rgb, s3.a);\n' +
  '\tfrag_out = vec4(c, 1.0);\n' +
  '}\n';

/* globe.gdshader, verbatim apart from: the beacon angle (see below), floor(UV * art_px) -> the fragment's pixel (rows top-down in the
   render target), the colour uniforms are vec3 (ink vec4), the cloud cover is orbit-sky.png's R */
var GLOBE_FS = HEAD +
  'uniform sampler2D surface;\nuniform sampler2D clouds;\n' +
  'uniform float art_px;\nuniform float radius;\nuniform float spin;\nuniform float cloud_a;\nuniform float cloud_b;\n' +
  'uniform vec3 sun_dir;\nconst float tilt = 0.32;\nconst float roll = -0.18;\nuniform float reveal;\nuniform float pulse;\nuniform vec2 beacon;\n' +
  'uniform vec4 ink;\nuniform vec3 atmo;\nuniform vec3 atmo_hi;\nuniform vec3 day_tint;\nuniform vec3 dusk_tint;\nuniform vec3 night_tint;\n' +
  'uniform vec3 cloud_hi;\nuniform vec3 cloud_lo;\nuniform vec3 shadow_col;\nuniform vec3 silhouette;\nuniform vec3 ember;\nuniform vec3 glint;\n' +
  'float band(float l, float d) {\n' +
  '\tl += (d - 0.5) * 0.07;\n' +
  '\tif (l > 0.34) return 4.0;\n\tif (l > 0.12) return 3.0;\n\tif (l > -0.02) return 2.0;\n\tif (l > -0.16) return 1.0;\n\treturn 0.0;\n' +
  '}\n' +
  'vec3 light_col(vec3 c, float b) {\n' +
  '\tif (b > 3.5) return c * day_tint;\n' +
  '\tif (b > 2.5) return c * mix(day_tint, dusk_tint, 0.35) * 0.86;\n' +
  '\tif (b > 1.5) return c * dusk_tint * 0.6 + shadow_col * 0.08;\n' +
  '\tif (b > 0.5) return c * night_tint * 0.55 + night_tint * 0.04;\n' +
  '\treturn c * night_tint * 0.4 + night_tint * 0.03;\n' +
  '}\n' +
  'void main() {\n' +
  '\tvec2 a = floor(gl_FragCoord.xy);\n' +
  '\tvec2 q = a + 0.5 - art_px * 0.5;\n' +
  '\tfloat d = length(q);\n' +
  '\tfloat dith = bayer(a);\n' +
  '\tvec3 sun = normalize(sun_dir);\n' +
  '\tvec4 o = vec4(0.0);\n' +
  '\tif (d > radius) {\n' +
  '\t\tvec2 dir = q / d;\n' +
  '\t\tfloat lit = dot(vec3(dir.x, -dir.y, 0.0), sun) * 0.5 + 0.5;\n' +
  '\t\tfloat out_d = d - radius;\n' +
  '\t\tif (out_d <= 2.0) {\n\t\t\to = ink;\n\t\t} else {\n' +
  '\t\t\tfloat reach = 3.0 + 9.0 * lit;\n' +
  '\t\t\tfloat f = 1.0 - (out_d - 2.0) / reach;\n' +
  '\t\t\tf += (dith - 0.5) * 0.22;\n' +
  '\t\t\tif (f > 0.66) o = vec4(atmo_hi, 0.55 * lit + 0.1);\n' +
  '\t\t\telse if (f > 0.33) o = vec4(atmo, 0.35 * lit + 0.05);\n' +
  '\t\t\telse if (f > 0.0) o = vec4(atmo, 0.16 * lit);\n' +
  '\t\t}\n' +
  '\t} else {\n' +
  '\t\tvec2 p = q / radius;\n' +
  '\t\tfloat cr = cos(roll); float sr = sin(roll);\n' +
  '\t\tvec2 pr = vec2(p.x * cr - p.y * sr, p.x * sr + p.y * cr);\n' +
  '\t\tfloat z = sqrt(max(0.0, 1.0 - dot(p, p)));\n' +
  '\t\tvec3 nv = vec3(p.x, -p.y, z);\n' +
  '\t\tvec3 n = vec3(pr.x, -pr.y, z);\n' +
  '\t\tfloat ct = cos(tilt); float st = sin(tilt);\n' +
  '\t\tvec3 np = vec3(n.x, n.y * ct + n.z * st, -n.y * st + n.z * ct);\n' +
  '\t\tfloat lat = asin(clamp(np.y, -1.0, 1.0));\n' +
  '\t\tfloat lon = atan(np.x, np.z);\n' +
  '\t\tfloat v = 0.5 - lat / PI;\n' +
  '\t\tfloat u = lon / (2.0 * PI);\n' +
  '\t\tvec3 surf = texture(surface, vec2(u + spin, v)).rgb;\n' +
  '\t\tbool water = surf.b > surf.g && surf.b > surf.r && surf.r < 0.5;\n' +
  '\t\tfloat ca = texture(clouds, vec2(u + cloud_a, v)).r;\n' +
  '\t\tfloat cb = texture(clouds, vec2(u + cloud_b + 0.37, 1.0 - v)).r * 0.92;\n' +
  '\t\tfloat cov = max(ca, cb);\n' +
  '\t\tfloat sa = texture(clouds, vec2(u + cloud_a + 0.006, v - 0.012)).r;\n' +
  '\t\tfloat sb = texture(clouds, vec2(u + cloud_b + 0.37 + 0.006, 1.0 - v + 0.012)).r * 0.92;\n' +
  '\t\tfloat scov = max(sa, sb);\n' +
  '\t\tfloat l = dot(nv, sun);\n' +
  '\t\tfloat bd = band(l, dith);\n' +
  '\t\tvec3 c = surf;\n' +
  '\t\tif (scov > 0.5 && cov <= 0.42) c = mix(c, shadow_col, 0.38);\n' +
  '\t\tvec3 hv = normalize(sun + vec3(0.0, 0.0, 1.0));\n' +
  '\t\tfloat spec = dot(nv, hv);\n' +
  '\t\tif (water && bd > 3.5 && spec + (dith - 0.5) * 0.02 > 0.985) c = glint;\n' +
  '\t\telse if (water && bd > 3.5 && spec > 0.955 && dith > 0.5) c = mix(c, glint, 0.45);\n' +
  '\t\tif (dith > reveal) c = silhouette;\n' +
  '\t\tc = light_col(c, bd);\n' +
  '\t\tif (cov > 0.42 && dith <= reveal) {\n' +
  '\t\t\tvec3 cc = cov > 0.56 ? cloud_hi : cloud_lo;\n' +
  '\t\t\tc = light_col(cc, band(l + 0.12, dith));\n' +
  '\t\t} else if (cov > 0.36 && dith <= reveal && mod(a.x + a.y, 2.0) < 1.0) {\n' +
  '\t\t\tc = mix(c, light_col(cloud_lo, bd), 0.5);\n' +
  '\t\t}\n' +
  '\t\tfloat rim = radius - d;\n' +
  '\t\tif (rim < 2.5) {\n' +
  '\t\t\tif (bd > 2.5) c = mix(c, atmo_hi, 0.5);\n' +
  '\t\t\telse if (bd > 1.5) c = mix(c, dusk_tint, 0.35);\n' +
  '\t\t\telse c = mix(c, ink.rgb, 0.35);\n' +
  '\t\t}\n' +
  '\t\tvec2 bl = vec2((beacon.x - spin) * 2.0 * PI, -beacon.y * PI * 0.5);\n' +
  '\t\tvec3 bp = vec3(sin(bl.x) * cos(bl.y), sin(bl.y), cos(bl.x) * cos(bl.y));\n' +
  // the game's acos(clamp(dot(np, bp), -1.0, 1.0)) as the same angle in a form that stays exact near 0:
  // some GPUs (SwiftShader) round acos() near 1 so coarsely that the beacon loses its core

  '\t\tfloat ang = 2.0 * asin(min(1.0, length(np - bp) * 0.5)) * radius;\n' +
  '\t\tif (bp.z > -1.0 && dith <= reveal) {\n' +
  '\t\t\tfloat night = 1.0 - clamp((l + 0.05) / 0.25, 0.0, 1.0);\n' +
  '\t\t\tfloat core = 1.2 + 0.6 * night;\n' +
  '\t\t\tif (ang < core) c = mix(c, mix(ember, glint, 0.45 * pulse), 0.75 + 0.25 * night);\n' +
  '\t\t\telse if (ang < core + 1.6 && night > 0.2) c = mix(c, ember, (0.45 + 0.3 * pulse) * night);\n' +
  '\t\t\telse if (ang < core + 3.5 + 2.0 * pulse && night > 0.2 && dith < 0.55) c = mix(c, ember, 0.28 * night);\n' +
  '\t\t}\n' +
  '\t\to = vec4(c, 1.0);\n' +
  '\t}\n' +
  '\tfrag_out = o;\n' +
  '}\n';

/* a textured or flat quad times a colour (Godot's default canvas shader: texture * modulate) */
var SPRITE_FS = '#version 300 es\nprecision highp float;\n' +
  'uniform sampler2D tex;\nuniform vec4 col;\nuniform float use_tex;\nin vec2 uv;\nout vec4 frag_out;\n' +
  'void main() { frag_out = (use_tex > 0.5 ? texture(tex, uv) : vec4(1.0)) * col; }\n';

function fposmod(x, y) { var v = x % y; if (v < 0) v += y; return v; }
function clampf(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }   // Godot's clampf (min tested first)

/* design.gd state_at(): every animated value at loop time t (seconds) */
function stateAt(t) {
  var f = fposmod(t, LOOP) / LOOP;
  var az = -80 * Math.PI / 180 + 0.5 * Math.sin(TAU * f * SUN_SWINGS);
  var sx = Math.fround(Math.sin(az)), sy = Math.fround(0.36), sz = Math.fround(Math.cos(az));
  var sl = Math.sqrt(sx * sx + sy * sy + sz * sz);
  return {
    f: f, spin: fposmod(f * SPIN_TURNS, 1), cloud_a: fposmod(f * CLOUD_A_TURNS, 1), cloud_b: fposmod(-f * CLOUD_B_TURNS, 1),
    sun: [Math.fround(sx / sl), Math.fround(sy / sl), Math.fround(sz / sl)],
    orbit: TAU * f * ORBITS + 0.6, pulse: 0.5 + 0.5 * Math.sin(TAU * f * 60)
  };
}

/* design.gd _layout() for a window of W x H screen px (the bar, buttons, logo and callout are not drawn) */
function layout(W, H) {
  var k = Math.min(8, Math.max(1, Math.floor(H / 360)));     // GameTheme.scale_for
  var cw = Math.floor(W / k), ch = Math.floor(H / k);
  var top = 10, bottom = ch - 44 - 6;
  var r = Math.trunc(Math.min((bottom - top) / 2 - HALO * 0.5, cw * 0.27));
  var cy = Math.floor((top + bottom) / 2);
  var cx = Math.floor(clampf(cw * 0.655, cw * 0.5, cw - r - HALO - 46));
  var side = (r + HALO) * 2;
  return { W: W, H: H, k: k, r: r, side: side, cx: cx * k, cy: cy * k, gx: (cx - r - HALO) * k, gy: (cy - r - HALO) * k };
}

/* design.gd _place_ship(): where the ship is, which view, and how deep in the planet's shadow */
function placeShip(L, th, sun, f) {
  var a = L.r * 1.3, inc = 0.27, tilt = 0.2;
  var ox = Math.cos(th) * a, oy = Math.sin(th) * a * Math.sin(inc);
  var depth = Math.sin(th) * Math.cos(inc);
  var vx = -Math.sin(th), vy = Math.cos(th) * Math.sin(inc);
  var ct = Math.cos(tilt), st = Math.sin(tilt);
  var rx = ox * ct - oy * st, ry = ox * st + oy * ct;
  var wx = vx * ct - vy * st;
  var s = { x: Math.round(Math.fround(L.cx + rx * L.k)), y: Math.round(Math.fround(L.cy + ry * L.k)), phase: f, facing: 1, view: SIDE };
  if (Math.abs(Math.sin(th)) > 0.3) { s.view = SIDE; s.facing = wx > 0 ? 1 : -1; }
  else s.view = Math.cos(th) > 0 ? NOSE : TAIL;
  var p3 = [rx, -ry, depth * a];
  var along = p3[0] * sun[0] + p3[1] * sun[1] + p3[2] * sun[2];
  var ex = p3[0] - sun[0] * along, ey = p3[1] - sun[1] * along, ez = p3[2] - sun[2] * along;
  var perp = Math.sqrt(ex * ex + ey * ey + ez * ez);
  s.shade = along < 0 ? clampf((L.r + 6 - perp) / 12, 0, 1) : 0;
  s.front = depth > 0;
  return s;
}

function program(gl, fs) {
  function sh(type, src) {
    var s = gl.createShader(type);
    gl.shaderSource(s, src);
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
    return s;
  }
  var p = gl.createProgram();
  gl.attachShader(p, sh(gl.VERTEX_SHADER, VS));
  gl.attachShader(p, sh(gl.FRAGMENT_SHADER, fs));
  gl.bindAttribLocation(p, 0, 'p');
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
  var u = {}, n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
  for (var i = 0; i < n; i++) { var nm = gl.getActiveUniform(p, i).name; u[nm] = gl.getUniformLocation(p, nm); }
  return { p: p, u: u };
}

function texture(gl, img, filter, wrap) {
  var t = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, t);
  gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
  gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
  if (img) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, img);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, filter);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, filter);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, wrap);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, wrap);
  return t;
}

/* The scene on a WebGL2 context. imgs = [orbit-surface.png, orbit-sky.png, orbit-ship.png].
   draw(W, H, t) renders loop time t into the W x H drawing buffer. */
function makeScene(gl, imgs) {
  var space = program(gl, SPACE_FS), globe = program(gl, GLOBE_FS), sprite = program(gl, SPRITE_FS);
  var surf = texture(gl, imgs[0], gl.NEAREST, gl.REPEAT);                  // filter_nearest, repeat_enable
  var sky = texture(gl, imgs[1], gl.LINEAR, gl.REPEAT);                    // clouds: filter_linear
  var ship = texture(gl, imgs[2], gl.NEAREST, gl.CLAMP_TO_EDGE);
  var gtex = texture(gl, null, gl.NEAREST, gl.CLAMP_TO_EDGE), gside = 0;    // the globe at art resolution (SubViewport)
  var fb = gl.createFramebuffer();
  var nearest = gl.createSampler();                                         // the nebula: filter_nearest, repeat_enable
  gl.samplerParameteri(nearest, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
  gl.samplerParameteri(nearest, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
  gl.samplerParameteri(nearest, gl.TEXTURE_WRAP_S, gl.REPEAT);
  gl.samplerParameteri(nearest, gl.TEXTURE_WRAP_T, gl.REPEAT);
  var vbuf = gl.createBuffer();
  gl.bindBuffer(gl.ARRAY_BUFFER, vbuf);
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([0, 0, 1, 0, 0, 1, 1, 1]), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(0);
  gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
  var L = null, VW = 0, VH = 0, cur = null;

  function use(pr) { if (cur !== pr) { gl.useProgram(pr.p); cur = pr; } return pr.u; }
  function quad(u, x, y, w, h, u0, v0, u1, v1) {
    gl.uniform4f(u.r, x, y, w, h);
    gl.uniform2f(u.vp, VW, VH);
    if (u.uvr) gl.uniform4f(u.uvr, u0 || 0, v0 || 0, u1 === undefined ? 1 : u1, v1 === undefined ? 1 : v1);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  }
  function c3(u, name) { var c = C[name]; gl.uniform3f(u[name], c[0], c[1], c[2]); }

  function setup(W, H) {
    L = layout(W, H);
    if (gside !== L.side) {
      gside = L.side;
      gl.bindTexture(gl.TEXTURE_2D, gtex);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gside, gside, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, gtex, 0);
    }
    var u = use(space);
    gl.uniform1i(u.nebula, 0);
    ['sky_top', 'sky_bot', 'neb_a', 'neb_b', 'glow', 'star_hi', 'star_warm', 'star_cool'].forEach(function (n) { c3(u, n); });
    u = use(globe);
    gl.uniform1i(u.surface, 0); gl.uniform1i(u.clouds, 1);
    ['atmo', 'atmo_hi', 'day_tint', 'dusk_tint', 'night_tint', 'cloud_hi', 'cloud_lo', 'shadow_col', 'silhouette', 'ember', 'glint']
      .forEach(function (n) { c3(u, n); });
    gl.uniform4f(u.ink, C.ink[0], C.ink[1], C.ink[2], 1);
    gl.uniform2f(u.beacon, C.beacon[0], C.beacon[1]);
    gl.uniform1f(u.reveal, 1);                    // the map is on the globe from the first frame
    gl.uniform1f(u.art_px, L.side);
    gl.uniform1f(u.radius, L.r);
    u = use(sprite);
    gl.uniform1i(u.tex, 0);
  }

  /* ship.gd _draw(), at the ship's screen position; SIDE flips with facing (draw_set_transform scale (facing, 1)) */
  function drawShip(s) {
    var k = L.k, u = use(sprite);
    gl.enable(gl.BLEND);
    gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    var fx = s.view === SIDE ? s.facing : 1;
    function rect(x, y, w, h, c, alpha) {                    // ship-local rect, mirrored when fx = -1
      gl.uniform1f(u.use_tex, 0);
      gl.uniform4f(u.col, c[0], c[1], c[2], alpha);
      quad(u, fx > 0 ? s.x + x : s.x - x - w, s.y + y, w, h);
    }
    var tn = C.night_tint, sh = s.shade;
    var dim = [1 + (tn[0] * 0.75 - 1) * sh, 1 + (tn[1] * 0.75 - 1) * sh, 1 + (tn[2] * 0.75 - 1) * sh];
    var ph = s.phase;
    var nav = 0.55 + 0.45 * Math.sin(TAU * ph * 120);
    var flick = 0.5 + 0.3 * Math.sin(TAU * ph * 300) + 0.2 * Math.sin(TAU * ph * 470);
    var strobe = fposmod(ph * 160, 1) < 0.06;
    var W = s.view === SIDE ? 40 : 22, ox = -(s.view === SIDE ? 22 : 11) * k, oy = -10 * k;
    var ax = s.view === SIDE ? 0 : (s.view === NOSE ? 40 : 62);
    gl.bindTexture(gl.TEXTURE_2D, ship);
    gl.uniform1f(u.use_tex, 1);
    gl.uniform4f(u.col, dim[0], dim[1], dim[2], 1);
    var x0 = fx > 0 ? s.x + ox : s.x - ox - W * k;
    quad(u, x0, s.y + oy, W * k, 18 * k, (fx > 0 ? ax : ax + W) / 84, 0, (fx > 0 ? ax + W : ax) / 84, 1);
    if (s.view === SIDE) {
      var flame = 2 + Math.round(flick * 2);
      for (var i = 0; i < flame; i++) {
        var c = i === 0 ? C.FIRE4 : (i === 1 ? C.FIRE3 : C.FIRE2);
        var hgt = i < 2 ? 3 : 1;
        rect(ox + (2 - i) * k, oy + (11 - (hgt - 1) / 2 - 0.5) * k, k, hgt * k, c, 1);
      }
      rect(ox + 8 * k, oy + 3 * k, k, k, C.HEALTH3, nav);
      rect(ox + 10 * k, oy + 16 * k, k, k, C.STAMINA3, 1 - nav * 0.6);
      if (strobe) {
        rect(ox + 36 * k, oy + 8 * k, k * 3, k * 3, C.WHITE, 0.35);
        rect(ox + 37 * k, oy + 9 * k, k, k, C.WHITE, 1);
      }
    } else {
      if (s.view === TAIL) {
        var r = flick < 0.55 ? 1 : 2;
        rect(ox + (11 - r) * k, oy + (10 - r) * k + k * 0.5, r * 2 * k, r * 2 * k, C.FIRE3, 1);
        rect(ox + 10 * k, oy + 9.5 * k, 2 * k, 2 * k, C.FIRE4, 1);
      } else if (strobe) {
        rect(ox + 9 * k, oy + 9 * k, k * 4, k * 4, C.WHITE, 0.35);
        rect(ox + 10 * k, oy + 10 * k, k * 2, k * 2, C.WHITE, 1);
      }
      var lc = s.view === TAIL ? C.HEALTH3 : C.STAMINA3, rc = s.view === TAIL ? C.STAMINA3 : C.HEALTH3;
      rect(ox + 1 * k, oy + 2 * k, k, k, lc, nav);
      rect(ox + 20 * k, oy + 2 * k, k, k, rc, 1 - nav * 0.6);
    }
  }

  function draw(W, H, t) {
    if (!L || L.W !== W || L.H !== H) setup(W, H);
    var st = stateAt(t), u;
    // the globe, one shader pixel per art pixel, into its transparent viewport (premultiplied by the blend)
    gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
    VW = VH = gside;
    gl.viewport(0, 0, gside, gside);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.enable(gl.BLEND);
    gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    u = use(globe);
    gl.uniform1f(u.spin, st.spin); gl.uniform1f(u.cloud_a, st.cloud_a); gl.uniform1f(u.cloud_b, st.cloud_b);
    gl.uniform3f(u.sun_dir, st.sun[0], st.sun[1], st.sun[2]);
    gl.uniform1f(u.pulse, st.pulse);
    gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, sky);
    gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, surf);
    quad(u, 0, 0, gside, gside);
    // the window: space, the ship behind or in front of the globe
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    VW = W; VH = H;
    gl.viewport(0, 0, W, H);
    gl.disable(gl.BLEND);
    u = use(space);
    gl.uniform2f(u.rect_px, W, H); gl.uniform1f(u.k, L.k); gl.uniform1f(u.loop_t, st.f);
    gl.bindTexture(gl.TEXTURE_2D, sky);
    gl.bindSampler(0, nearest);
    quad(u, 0, 0, W, H);
    gl.bindSampler(0, null);
    var s = placeShip(L, st.orbit, st.sun, st.f);
    if (!s.front) drawShip(s);
    u = use(sprite);
    gl.enable(gl.BLEND);
    gl.blendFuncSeparate(gl.ONE, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);   // BLEND_MODE_PREMULT_ALPHA
    gl.bindTexture(gl.TEXTURE_2D, gtex);
    gl.uniform1f(u.use_tex, 1);
    gl.uniform4f(u.col, 1, 1, 1, 1);
    quad(u, L.gx, L.gy, gside * L.k, gside * L.k);
    if (s.front) drawShip(s);
    return s;
  }
  return { draw: draw, layout: function () { return L; } };
}

function loadImages(base) {
  return Promise.all(['orbit-surface.png', 'orbit-sky.png', 'orbit-ship.png'].map(function (n) {
    return new Promise(function (ok, fail) {
      var im = new Image();
      im.onload = function () { ok(im); };
      im.onerror = function () { fail(new Error(n)); };
      im.src = new URL(n, base).href;
    });
  }));
}

var OrbitHero = { LOOP: LOOP, makeScene: makeScene, layout: layout, stateAt: stateAt, placeShip: placeShip, loadImages: loadImages,
  stats: { frames: 0, ms: 0 } };
window.OrbitHero = OrbitHero;

/* ---- the page: replace the hero clip with the live scene ---- */
var script = document.currentScript;
var video = document.querySelector('.hero__video[data-loaded="live"]');
if (!video || !script) return;
var root = document.documentElement;
var hero = video.parentNode;
var canvas = document.createElement('canvas');
canvas.className = 'hero__video hero__live';
canvas.setAttribute('aria-hidden', 'true');
canvas.style.display = 'none';
hero.insertBefore(canvas, video.nextSibling);
var gl = null, scene = null, imgs = null, shown = false, failed = false;
var t = 0, last = -1, drawn = -1e9, raf = 0, onScreen = true;
var MAX_FPS = 60;                                      // the fastest things move ~12 art px a second (ship), so 30 would also read smooth

function fallback() {                                  // the clip, exactly as the page loaded it before
  if (failed) return;
  failed = true;
  if (raf) cancelAnimationFrame(raf);
  raf = 0;
  if (canvas.parentNode) canvas.parentNode.removeChild(canvas);
  video.style.display = '';
  if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  video.setAttribute('data-loaded', '1');
  video.querySelectorAll('source[data-src]').forEach(function (s) { s.src = s.getAttribute('data-src'); });
  video.load();
  if (!root.classList.contains('still')) { var p = video.play(); if (p && p.catch) p.catch(function () {}); }
}

function size() {                                      // device px of the hero box, never narrower than 16:9
  var r = (shown ? canvas : video).getBoundingClientRect(), dpr = window.devicePixelRatio || 1;
  var H = Math.max(8, Math.round(r.height * dpr)), W = Math.max(8, Math.round(r.width * dpr), Math.round(H * 16 / 9));
  if (canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; }
}

function render() {
  if (!scene || failed) return;
  try {
    var t0 = performance.now();
    scene.draw(gl.drawingBufferWidth, gl.drawingBufferHeight, t);
    OrbitHero.stats.ms += performance.now() - t0;
    OrbitHero.stats.frames++;
  } catch (e) { fallback(); return; }
  if (!shown) { shown = true; canvas.style.display = ''; video.style.display = 'none'; }
}

function running() { return !!scene && !failed && onScreen && !document.hidden && !root.classList.contains('still'); }

function tick(now) {
  raf = 0;
  if (!running()) return;
  if (last >= 0) t = (t + (now - last) / 1000) % LOOP;   // the game's clock: seconds since start, wrapped at 240
  last = now;
  // at most MAX_FPS frames a second (a 120/144 Hz screen draws every other refresh); the clock stays real time
  if (now - drawn >= 1000 / MAX_FPS - 4) { drawn = now; render(); }
  raf = requestAnimationFrame(tick);
}

function update() {
  if (running()) { if (!raf) { last = -1; raf = requestAnimationFrame(tick); } }
  else {
    if (raf) cancelAnimationFrame(raf);
    raf = 0;
    if (scene && !failed) { size(); render(); }        // paused: one still frame at the current time
  }
}

function start() {
  try {
    gl = gl || canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false, stencil: false,
      premultipliedAlpha: true, preserveDrawingBuffer: false, powerPreference: 'low-power' });
    if (!gl) { fallback(); return; }
    scene = makeScene(gl, imgs);
  } catch (e) { fallback(); return; }
  size();
  render();
  update();
}

canvas.addEventListener('webglcontextlost', function (e) { e.preventDefault(); scene = null; update(); });
canvas.addEventListener('webglcontextrestored', function () { start(); });
loadImages(script.src).then(function (ims) {
  imgs = ims;
  start();
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(function (es) { onScreen = es[es.length - 1].isIntersecting; update(); }).observe(hero);
  }
  if ('ResizeObserver' in window) new ResizeObserver(function () { size(); if (!running()) render(); }).observe(hero);
  window.addEventListener('resize', function () { size(); if (!running()) render(); });
  document.addEventListener('visibilitychange', update);
  new MutationObserver(update).observe(root, { attributes: true, attributeFilter: ['class'] });
}, fallback);
})();
