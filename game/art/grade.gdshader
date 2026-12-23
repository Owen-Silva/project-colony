shader_type canvas_item;
// Full-screen colour pass over the world (under the HUD): Stardew-style warm grade, the day/night
// tint, darkness with warm point lights (campfires) cutting through it, and a soft vignette.
// Storm: rain streaks + a grey, dimmer look. Driven by game/night_overlay.gd in the game (one pass:
// grade + night + lights + rain) and by game/art/grade.gd in the art sample. Works in viewport px
// (a full-rect ColorRect at the origin).

uniform sampler2D screen : hint_screen_texture, filter_nearest;
uniform vec4 tint : source_color = vec4(1.0);
uniform float darkness = 0.0;
uniform vec4 night_col : source_color = vec4(0.29, 0.35, 0.60, 1.0);
uniform float warmth = 1.0;
uniform float vignette = 0.22;
uniform int light_count = 0;
uniform vec4 lights[32];            // xy = viewport px, z = radius px, w = strength 0..1
uniform vec4 light_col : source_color = vec4(1.0, 0.71, 0.35, 1.0);
uniform vec2 view_size = vec2(1280.0, 720.0);
uniform float rain = 0.0;           // 0..1 storm strength
uniform float rain_scale = 1.0;     // streak size (ui scale: 1 at 720p)
// Lit windows: boxes (viewport px: x0, y0, x1, y1) around the window glass of lit buildings. Inside a box,
// pixels whose colour matches the glass (the FIRE[2..4] ramp; compared as chromaticity, so mip-blended
// glass at 0.5x still matches) are emissive: they skip the night darkening and glow warm. Anything in
// front of a window (a canopy, a colonist) has other colours and stays dark, so occlusion is exact.
uniform int window_count = 0;
uniform vec4 windows[24];
// Night tiles (game/night_overlay.gd tile_masks): the view is cut into TILES_X x TILES_Y tiles, and each has one bit per light
// (x) and per window box (y) that can reach it, so a pixel only looks at those. A bit too many costs time, never the picture:
// the tests below still decide. tiles_on 0 (by day, and the art sample): every light and every box, one after the other.
const int TILES_X = 16;
const int TILES_Y = 9;
uniform int tiles_on = 0;
uniform ivec2 tile_mask[144];       // TILES_X * TILES_Y, row by row
uniform vec4 win_key0 : source_color = vec4(0.949, 0.525, 0.180, 1.0);
uniform vec4 win_key1 : source_color = vec4(1.0, 0.788, 0.290, 1.0);
uniform vec4 win_key2 : source_color = vec4(1.0, 0.953, 0.722, 1.0);
uniform float win_tol = 0.07;       // chromaticity distance that still counts as glass (wider below 1x)
uniform float win_px = 2.0;         // screen px per art px (the zoom): halo reach
// v0.2.4 LV-E: the level art's KEYED colours (palette.gd KEYED: lit glass, neon, grow lights, beacons) are emissive
// ANYWHERE on screen at night, no boxes: no other sprite uses them (tests/test_levels_art.gd checks), so the key is
// exact at >= 1x (nearest sampling) and a chroma + luma window below 1x (mip-blended). Around a keyed pixel, 4 taps
// at 2 art px give a halo in the key's own colour. keyed_on = 0 (day, or no level sprite drawn) skips it all.
uniform int keyed_on = 0;
uniform vec3 keys[6];
uniform float key_exact = 1.0;      // 1: exact colour match (>= 1x zoom); 0: chroma + luma window (below 1x)
// Precomputed by grade.gd set_keys(): each key's chroma (k / luma) and luma, and the brightest-channel floor under
// which no key can match in either mode.
uniform vec3 key_ch[6];
uniform float key_l[6];
uniform float key_floor_x = 0.0;    // exact mode
uniform float key_floor_s = 0.0;    // chroma + luma window
// Where a keyed colour may glow (game/key_mask.gd): 1 = on a keyed pixel, 0.5 = halo reach, 0 = nothing lit here (sand
// and brass pass the colour window below 1x). White until one is set. key_org = its corner in viewport px, key_inv = 1 / size.
uniform sampler2D key_mask : hint_default_white, filter_nearest, repeat_disable;
uniform vec2 key_org = vec2(0.0);
uniform vec2 key_inv = vec2(0.0);
// lane sun-l5: the real sun. sun_edge 1: the screen's left / right edges have their own darkness and tint (local time
// differs across a wide view); blended left -> centre -> right. sun_edge 0: one darkness / tint (the old pass exactly).
uniform float sun_edge = 0.0;
uniform vec2 darkness_lr = vec2(0.0);
uniform vec4 tint_l : source_color = vec4(1.0);
uniform vec4 tint_r : source_color = vec4(1.0);
// lane sun-l5: local weather (game/weather_view.gd). Each block is skipped when its strength is ~0, like rain.
uniform float wind_tilt = 0.35;     // rain / snow slant, x per y (0.35 = today's rain, falling left; < 0 falls right)
uniform float snow = 0.0;           // 0..1 flakes + a cold, paler look
uniform float fog = 0.0;            // 0..1 a drifting veil, thicker toward the screen edges
uniform vec4 fog_col : source_color = vec4(0.86, 0.88, 0.90, 1.0);
uniform vec2 edge_dir = vec2(0.0);  // screen direction of the edge a storm is coming from (unit)
uniform float edge_amt = 0.0;       // 0..1 how much haze builds on that edge
varying vec2 v_px;
varying flat vec2 win_dir[8];

void vertex() {
	v_px = VERTEX;
	// Keep the original angle rounding for nearest screen taps.
	for (int k = 0; k < 8; k++) {
		float ang = float(k) * 0.785398;
		win_dir[k] = vec2(cos(ang), sin(ang));
	}
}

// 0..1: how much a raw world colour looks like lit window glass (FIRE[2..4], any brightness >= ~0.4).
float glass(vec3 c) {
	vec3 n = c / max(c.r, 0.05);
	float d = min(min(distance(n, win_key0.rgb / win_key0.r), distance(n, win_key1.rgb / win_key1.r)),
		distance(n, win_key2.rgb / win_key2.r));
	return (1.0 - smoothstep(win_tol * 0.6, win_tol, d)) * smoothstep(0.30, 0.55, c.r);
}

// Each split clears the full match radius of both sides (test_key_mask.gd).
// KEYED order: glass, highlight, neon, bright neon, grow light, beacon.
int rgb_key(vec3 c) {
	return c.g < 0.68 ? (c.g < 0.49 ? 5 : 4) :
		(c.g < 0.85 ? 0 : (c.r < 0.60 ? 2 : (c.r < 0.91 ? 3 : 1)));
}

int chroma_key(vec3 c) {
	return c.b < 0.726 ? (c.r < 1.46 ? 0 : 5) :
		(c.b < 0.93 ? 1 : (c.r < 0.68 ? 2 : (c.r < 1.12 ? 3 : 4)));
}

// 0..1: how much c is one of the KEYED colours; kc = that key.
float keyed(vec3 c, float lc, out vec3 kc) {
	kc = vec3(0.0);
	float mx = max(c.r, max(c.g, c.b));
	if (key_exact > 0.5) {
		if (mx < key_floor_x) {
			return 0.0;
		}
		kc = keys[rgb_key(c)];
		return distance(c, kc) < 0.025 ? 1.0 : 0.0;
	}
	if (mx < key_floor_s) {
		return 0.0;
	}
	vec3 cc = c / max(lc, 0.05);
	int i = chroma_key(cc);
	kc = keys[i];
	float dl = abs(lc - key_l[i]);
	return (1.0 - smoothstep(0.05, 0.09, distance(cc, key_ch[i]))) * (1.0 - smoothstep(0.10, 0.18, dl));
}

// Bits 0 .. n - 1 set (n = 32: all of them).
int all_bits(int n) {
	return n > 31 ? -1 : (1 << n) - 1;
}

// Which bit is set in b (one bit only, 0 .. 31): read from the float's exponent, exact for a power of two.
int bit_index(int b) {
	return ((floatBitsToInt(float(b)) >> 23) & 255) - 127;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// lane sun-l5: snow and fog hash every pixel of the screen, so theirs has no sin() (after Brian Sharpe's FAST32).
// It repeats every 71 cells: wider than a 16:9 screen for the smallest flakes.
vec2 wx_hash2(vec2 cell, vec2 o) {
	vec2 p = cell - floor(cell * (1.0 / 71.0)) * 71.0 + o;
	p *= p;
	return fract(p.x * p.y * vec2(1.0 / 951.135664, 1.0 / 642.949883));
}

float wx_noise(vec2 q) {
	vec2 i = floor(q);
	vec2 f = q - i;
	f = f * f * (3.0 - 2.0 * f);
	vec4 p = vec4(i, i + 1.0);
	p = p - floor(p * (1.0 / 71.0)) * 71.0 + vec4(26.0, 161.0, 26.0, 161.0);
	p *= p;
	vec4 h = fract(p.xzxz * p.yyww * (1.0 / 951.135664));   // corners (0,0) (1,0) (0,1) (1,1)
	vec2 m = mix(h.xy, h.zw, f.y);
	return mix(m.x, m.y, f.x);
}

// lane sun-l5 snow: square pixel flakes in two layers (big near / small far), drifting with the wind, swaying.
vec3 wx_snow(vec3 g, vec2 px, float dark) {
	float sl = dot(g, vec3(0.299, 0.587, 0.114));
	g = mix(g, vec3(sl) * vec3(0.93, 0.96, 1.0) + vec3(0.04, 0.05, 0.07), 0.30 * snow);
	float f = 0.0;
	for (int k = 0; k < 2; k++) {
		float cs = k == 0 ? 34.0 : 22.0;          // cell px (one flake a cell at most)
		float sp = k == 0 ? 62.0 : 38.0;          // fall speed px / s
		float r = k == 0 ? 1.5 : 1.0;             // half size px
		vec2 p = px / rain_scale;
		p.y -= TIME * sp;
		p.x += TIME * sp * wind_tilt * 0.8 + sin(TIME * 1.1 + p.y * 0.018 + float(k) * 2.3) * 5.0;
		vec2 cell = floor(p / cs);
		vec2 h = wx_hash2(cell, k == 0 ? vec2(26.0, 161.0) : vec2(43.0, 118.0));
		vec2 o = abs(p - (cell + h * 0.7 + 0.15) * cs);
		f = max(f, step(max(o.x, o.y), r) * step(1.0 - snow * 0.75, h.y));
	}
	return mix(g, vec3(0.97, 0.98, 1.0) * (1.0 - 0.55 * dark), f * 0.9);
}

// lane sun-l5 fog: a slow two-octave veil in the fog colour (dimmed by the night), thicker toward the edges.
vec3 wx_fog(vec3 g, vec2 px, vec2 v, vec3 tn, float dark) {
	vec2 q = px / (190.0 * rain_scale) + vec2(TIME * 0.035, TIME * 0.01);
	float n = wx_noise(q) * 0.65 + 0.35 * wx_noise(q * 2.3 + vec2(-TIME * 0.05, 3.7));
	float a = fog * clamp(0.30 + 0.30 * n + 0.9 * dot(v, v), 0.0, 0.85);
	vec3 fc = fog_col.rgb * tn * (1.0 - 0.72 * dark);
	float gl = dot(g, vec3(0.299, 0.587, 0.114));
	return mix(mix(g, vec3(gl), 0.25 * fog), fc, a);
}

// lane sun-l5 edge haze: a storm on its way darkens and greys the screen edge it comes from.
vec3 wx_edge(vec3 g, vec2 v) {
	float e = smoothstep(0.15, 0.95, dot(v * 2.0, edge_dir)) * edge_amt;
	float gl = dot(g, vec3(0.299, 0.587, 0.114));
	return mix(g, vec3(gl) * vec3(0.72, 0.78, 0.88), 0.55 * e);
}

// lane sun-l5 LK7 day grade: bright and clean, a little warmth kept (was x(1.045,1,0.9), sat x1.14:
// the ground read olive). Plum-tinted shadows stay; a soft mid lift by day that never clips highlights.
vec3 day_grade(vec3 c, float l, float dark) {
	vec3 g = mix(c, c * vec3(1.03, 1.0, 0.96) + vec3(0.008, 0.004, 0.0), warmth);
	g += (1.0 - smoothstep(0.0, 0.42, l)) * vec3(0.028, 0.0, 0.04) * warmth;
	g = mix(vec3(l), g, 1.0 + 0.08 * warmth);
	return g + 0.12 * g * (1.0 - g) * (1.0 - dark) * warmth;
}

void fragment() {
	vec3 c = texture(screen, SCREEN_UV).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	float dark = darkness;
	vec3 tn = tint.rgb;
	if (sun_edge > 0.5) {
		float u = clamp(v_px.x / view_size.x, 0.0, 1.0) * 2.0;
		dark = u < 1.0 ? mix(darkness_lr.x, darkness, u) : mix(darkness, darkness_lr.y, u - 1.0);
		tn = u < 1.0 ? mix(tint_l.rgb, tint.rgb, u) : mix(tint.rgb, tint_r.rgb, u - 1.0);
	}
	vec3 g = day_grade(c, l, dark);
	g *= tn;
	// point lights
	float lit = 0.0;
	ivec2 near = ivec2(0);              // the lights and boxes that can reach this pixel's tile
	if (tiles_on > 0) {
		ivec2 tl = clamp(ivec2(v_px / view_size * vec2(float(TILES_X), float(TILES_Y))), ivec2(0), ivec2(TILES_X - 1, TILES_Y - 1));
		near = tile_mask[tl.y * TILES_X + tl.x];
		for (int m = near.x; m != 0; m &= m - 1) {      // lowest bit first: the same order, so the same sum
			vec4 L = lights[bit_index(m & -m)];
			float d = length(v_px - L.xy) / L.z;
			float a = clamp(1.0 - d, 0.0, 1.0);
			lit += a * a * L.w;
		}
	} else {
		for (int i = 0; i < 32; i++) {
			if (i >= light_count) break;
			vec4 L = lights[i];
			float d = length(v_px - L.xy) / L.z;
			float a = clamp(1.0 - d, 0.0, 1.0);
			lit += a * a * L.w;
		}
	}
	lit = clamp(lit, 0.0, 1.0);
	float emis = 0.0;
	float halo = 0.0;
	bool glow = dark >= 0.006;
	bool boxed = false;                 // inside a box or its halo reach (which box does not matter)
	if (glow && window_count > 0) {
		if (tiles_on == 0) near.y = all_bits(window_count);
		float reach = 4.0 * win_px;
		for (int m = near.y; m != 0; m &= m - 1) {
			vec4 W = windows[bit_index(m & -m)];
			if (v_px.x >= W.x - reach && v_px.y >= W.y - reach && v_px.x < W.z + reach && v_px.y < W.w + reach) {
				boxed = true;
				break;
			}
		}
	}
	if (boxed) {
		emis = glass(c);
		if (emis < 0.5) {
			// soft glow spilling round the glass: 8 taps at 2 and 4 art px
			float n = 0.0;
			for (int k = 0; k < 8; k++) {
				float r = (k % 2 == 0 ? 2.0 : 4.0) * win_px;
				vec2 o = win_dir[k] * r;
				n += glass(texture(screen, SCREEN_UV + o * SCREEN_PIXEL_SIZE).rgb) * (k % 2 == 0 ? 1.0 : 0.6);
			}
			halo = clamp(n / 4.0, 0.0, 1.0);
		}
	}
	float kem = 0.0;
	vec3 khalo = vec3(0.0);
	float kz = 0.0;
	if (glow && keyed_on > 0) {
		kz = textureLod(key_mask, (v_px - key_org) * key_inv, 0.0).r;
	}
	if (kz > 0.25) {
		vec3 kc;
		kem = kz > 0.75 ? keyed(c, l, kc) : 0.0;
		// below 0.5x the halo's reach (2 art px) is under one screen px: the mip-blended pixel is its own glow, skip the taps
		if (kem < 0.5 && win_px >= 0.5) {
			float r = 2.0 * win_px;
			float n = 0.0;
			for (int k = 0; k < 4; k++) {
				vec2 o = vec2(k == 0 ? r : (k == 1 ? -r : 0.0), k == 2 ? r : (k == 3 ? -r : 0.0));
				if (textureLod(key_mask, (v_px + o - key_org) * key_inv, 0.0).r < 0.75) {
					continue;
				}
				vec3 nk;
				vec3 tap = texture(screen, SCREEN_UV + o * SCREEN_PIXEL_SIZE).rgb;
				float m = keyed(tap, dot(tap, vec3(0.299, 0.587, 0.114)), nk);
				n += m;
				khalo += nk * m;
			}
			khalo = n > 0.0 ? khalo / n * clamp(n / 2.0, 0.0, 1.0) : vec3(0.0);
		}
	}
	// night: darker, bluer, less saturated; lights cut through the dark; window glass glows through it
	float dk = dark * (1.0 - 0.92 * lit) * (1.0 - max(emis, kem)) * (1.0 - 0.45 * max(halo, length(khalo) * 0.6));
	float gl = dot(g, vec3(0.299, 0.587, 0.114));
	vec3 night = mix(vec3(gl), g, 0.5) * night_col.rgb * 1.25;
	g = mix(g, night, dk);
	g += light_col.rgb * lit * lit * (0.06 + 0.42 * dark);
	g = mix(g, c * vec3(1.18, 1.10, 0.96) + light_col.rgb * 0.20 * dark, emis);
	g += light_col.rgb * halo * dark * 0.40;
	g = mix(g, min(c * 1.12 + c * c * 0.10 * dark, vec3(1.0)), kem);   // KEYED: its own colour, never warmed
	g += khalo * dark * 0.42;
	if (rain > 0.001) {
		// storm: greyer, dimmer, then falling streaks (wind-slanted, two speeds). The dimming fades out as the night
		// comes (none left at night_overlay.gd MAX_DARK): stacked on the night it turned the ground nearly black.
		float rl = dot(g, vec3(0.299, 0.587, 0.114));
		g = mix(g, vec3(rl) * vec3(0.80, 0.87, 0.98), 0.38 * rain) * (1.0 - 0.18 * rain * max(0.0, 1.0 - dark / 0.65));
		vec2 p = v_px / rain_scale;
		p.x += p.y * wind_tilt;
		float colx = floor(p.x / 7.0);
		float h = hash(vec2(colx, 3.0));
		float y = p.y - TIME * (950.0 + h * 450.0) / rain_scale - h * 997.0;   // lane sun-l5: was +TIME (the streaks rose); both terms fall, or the columns line up in rows at TIME ~2 s
		float on = step(0.55, hash(vec2(colx, floor(y / 70.0))));
		float streak = on * step(0.8, fract(y / 70.0)) * step(fract(p.x / 7.0), 0.16);
		g = mix(g, vec3(0.80, 0.86, 0.96), streak * 0.45 * rain);
	}
	vec2 v = v_px / view_size - 0.5;
	if (snow > 0.001) {
		g = wx_snow(g, v_px, dark);
	}
	if (fog > 0.001) {
		g = wx_fog(g, v_px, v, tn, dark);
	}
	if (edge_amt > 0.001) {
		g = wx_edge(g, v);
	}
	g *= 1.0 - vignette * (0.7 + dark) * dot(v, v) * 1.6;
	COLOR = vec4(g, 1.0);
}
