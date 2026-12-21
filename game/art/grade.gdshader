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
uniform vec4 win_bounds = vec4(0.0);   // union of the boxes (+ halo reach): one test skips the loop for most pixels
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
// which no key can match in either mode (a pixel below it skips the key loop: most of the screen at night).
uniform vec3 key_ch[6];
uniform float key_l[6];
uniform float key_floor_x = 0.0;    // exact mode
uniform float key_floor_s = 0.0;    // chroma + luma window
// Where a keyed colour may glow (game/key_mask.gd): 1 = on a keyed pixel, 0.5 = halo reach, 0 = nothing lit here (sand
// and brass pass the colour window below 1x). White until one is set. key_org = its corner in viewport px, key_inv = 1 / size.
uniform sampler2D key_mask : hint_default_white, filter_nearest, repeat_disable;
uniform vec2 key_org = vec2(0.0);
uniform vec2 key_inv = vec2(0.0);
varying vec2 v_px;

void vertex() {
	v_px = VERTEX;
}

// 0..1: how much a raw world colour looks like lit window glass (FIRE[2..4], any brightness >= ~0.4).
float glass(vec3 c) {
	vec3 n = c / max(c.r, 0.05);
	float d = min(min(distance(n, win_key0.rgb / win_key0.r), distance(n, win_key1.rgb / win_key1.r)),
		distance(n, win_key2.rgb / win_key2.r));
	return (1.0 - smoothstep(win_tol * 0.6, win_tol, d)) * smoothstep(0.30, 0.55, c.r);
}

// 0..1: how much c is one of the KEYED colours; kc = that key.
float keyed(vec3 c, out vec3 kc) {
	kc = vec3(0.0);
	float mx = max(c.r, max(c.g, c.b));
	if (key_exact > 0.5) {
		if (mx < key_floor_x) {
			return 0.0;
		}
		for (int i = 0; i < 6; i++) {
			if (distance(c, keys[i]) < 0.025) {
				kc = keys[i];
				return 1.0;
			}
		}
		return 0.0;
	}
	if (mx < key_floor_s) {
		return 0.0;
	}
	float lc = dot(c, vec3(0.299, 0.587, 0.114));
	vec3 cc = c / max(lc, 0.05);
	float best = 0.0;
	for (int i = 0; i < 6; i++) {
		float dl = abs(lc - key_l[i]);
		if (dl >= 0.18) {
			continue;
		}
		float m = (1.0 - smoothstep(0.05, 0.09, distance(cc, key_ch[i]))) * (1.0 - smoothstep(0.10, 0.18, dl));
		if (m > best) {
			best = m;
			kc = keys[i];
		}
	}
	return best;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec3 c = texture(screen, SCREEN_UV).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	// warm grade: warmer mids/highs, plum-tinted shadows, a touch more saturation
	vec3 g = mix(c, c * vec3(1.045, 1.0, 0.9) + vec3(0.015, 0.006, 0.0), warmth);
	g += (1.0 - smoothstep(0.0, 0.42, l)) * vec3(0.035, 0.0, 0.05) * warmth;
	g = mix(vec3(l), g, 1.0 + 0.14 * warmth);
	g *= tint.rgb;
	// point lights
	float lit = 0.0;
	for (int i = 0; i < 32; i++) {
		if (i >= light_count) break;
		vec4 L = lights[i];
		float d = length(v_px - L.xy) / L.z;
		float a = clamp(1.0 - d, 0.0, 1.0);
		lit += a * a * L.w;
	}
	lit = clamp(lit, 0.0, 1.0);
	float emis = 0.0;
	float halo = 0.0;
	if (window_count > 0 && v_px.x >= win_bounds.x && v_px.y >= win_bounds.y && v_px.x < win_bounds.z && v_px.y < win_bounds.w) {
		float reach = 4.0 * win_px;
		for (int i = 0; i < 24; i++) {
			if (i >= window_count) break;
			vec4 W = windows[i];
			if (v_px.x >= W.x - reach && v_px.y >= W.y - reach && v_px.x < W.z + reach && v_px.y < W.w + reach) {
				emis = glass(c);
				if (emis < 0.5) {
					// soft glow spilling round the glass: 8 taps at 2 and 4 art px
					float n = 0.0;
					for (int k = 0; k < 8; k++) {
						float ang = float(k) * 0.785398;
						float r = (k % 2 == 0 ? 2.0 : 4.0) * win_px;
						vec2 o = vec2(cos(ang), sin(ang)) * r;
						n += glass(texture(screen, SCREEN_UV + o * SCREEN_PIXEL_SIZE).rgb) * (k % 2 == 0 ? 1.0 : 0.6);
					}
					halo = clamp(n / 4.0, 0.0, 1.0);
				}
				break;
			}
		}
	}
	float kem = 0.0;
	vec3 khalo = vec3(0.0);
	float kz = keyed_on > 0 ? textureLod(key_mask, (v_px - key_org) * key_inv, 0.0).r : 0.0;
	if (kz > 0.25) {
		vec3 kc;
		kem = kz > 0.75 ? keyed(c, kc) : 0.0;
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
				float m = keyed(texture(screen, SCREEN_UV + o * SCREEN_PIXEL_SIZE).rgb, nk);
				n += m;
				khalo += nk * m;
			}
			khalo = n > 0.0 ? khalo / n * clamp(n / 2.0, 0.0, 1.0) : vec3(0.0);
		}
	}
	// night: darker, bluer, less saturated; lights cut through the dark; window glass glows through it
	float dk = darkness * (1.0 - 0.92 * lit) * (1.0 - max(emis, kem)) * (1.0 - 0.45 * max(halo, length(khalo) * 0.6));
	float gl = dot(g, vec3(0.299, 0.587, 0.114));
	vec3 night = mix(vec3(gl), g, 0.5) * night_col.rgb * 1.25;
	g = mix(g, night, dk);
	g += light_col.rgb * lit * lit * (0.06 + 0.42 * darkness);
	g = mix(g, c * vec3(1.18, 1.10, 0.96) + light_col.rgb * 0.20 * darkness, emis);
	g += light_col.rgb * halo * darkness * 0.40;
	g = mix(g, min(c * 1.12 + c * c * 0.10 * darkness, vec3(1.0)), kem);   // KEYED: its own colour, never warmed
	g += khalo * darkness * 0.42;
	if (rain > 0.001) {
		// storm: greyer, dimmer, then falling streaks (wind-slanted, two speeds)
		float rl = dot(g, vec3(0.299, 0.587, 0.114));
		g = mix(g, vec3(rl) * vec3(0.80, 0.87, 0.98), 0.38 * rain) * (1.0 - 0.18 * rain);
		vec2 p = v_px / rain_scale;
		p.x += p.y * 0.35;
		float colx = floor(p.x / 7.0);
		float h = hash(vec2(colx, 3.0));
		float y = p.y + TIME * (950.0 + h * 450.0) / rain_scale + h * 997.0;
		float on = step(0.55, hash(vec2(colx, floor(y / 70.0))));
		float streak = on * step(0.8, fract(y / 70.0)) * step(fract(p.x / 7.0), 0.16);
		g = mix(g, vec3(0.80, 0.86, 0.96), streak * 0.45 * rain);
	}
	vec2 v = v_px / view_size - 0.5;
	g *= 1.0 - vignette * (0.7 + darkness) * dot(v, v) * 1.6;
	COLOR = vec4(g, 1.0);
}
