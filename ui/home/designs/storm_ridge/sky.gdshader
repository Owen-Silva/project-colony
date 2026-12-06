shader_type canvas_item;
// Storm sky in art pixels: banded dusk gradient (ordered dither at band edges), a pale storm light
// low on the horizon, and two scrolling cel-shaded cloud decks (periodic value noise: each deck pans
// a whole number of periods per loop, so the loop has no seam). Lightning lights the clouds near
// the strike (`flash`, `flash_x`) and sheet lightning glows inside them (`sheet`, `sheet_x`).

uniform vec2 size = vec2(640.0, 360.0);
uniform float loop_u = 0.0;
uniform float storm = 1.0;
uniform float flash = 0.0;
uniform float flash_x = 320.0;
uniform float sheet = 0.0;
uniform float sheet_x = 320.0;
uniform float bright = 1.0;

const vec3 SKY_TOP = vec3(0.13, 0.145, 0.24);
const vec3 SKY_MID = vec3(0.2, 0.23, 0.35);
const vec3 SKY_LOW = vec3(0.3, 0.34, 0.46);
const vec3 SKY_PALE = vec3(0.42, 0.47, 0.52);
const vec3 CL_DEEP = vec3(0.055, 0.06, 0.105);
const vec3 CL_MID = vec3(0.095, 0.105, 0.175);
const vec3 CL_LIT = vec3(0.19, 0.21, 0.32);
const vec3 CL_RIM = vec3(0.29, 0.32, 0.44);
const vec3 FL_A = vec3(0.553, 0.706, 0.855);
const vec3 FL_B = vec3(0.933, 0.976, 0.984);

float bayer4(vec2 p) {
	int x = int(mod(p.x, 4.0));
	int y = int(mod(p.y, 4.0));
	int i = x + y * 4;
	int b[16] = int[](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
	return (float(b[i]) + 0.5) / 16.0;
}

float h21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p, float period) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float x0 = mod(i.x, period);
	float x1 = mod(i.x + 1.0, period);
	float a = h21(vec2(x0, i.y));
	float b = h21(vec2(x1, i.y));
	float c = h21(vec2(x0, i.y + 1.0));
	float d = h21(vec2(x1, i.y + 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p, float period) {
	float v = 0.0;
	float a = 0.5;
	for (int o = 0; o < 3; o++) {
		v += a * vnoise(p, period);
		p *= 2.0;
		period *= 2.0;
		a *= 0.5;
	}
	return v;
}

// cloud deck density at pixel p; `cell` px lattice, period 640 px, `off` px pan, `base` cloud base y.
// > 0 inside a cloud. `cov` = how much the deck closes up where it is thickest.
float deck(vec2 p, float cell, float off, float base, float soft, float cov) {
	float n = fbm(vec2((p.x + off) / cell, p.y / (cell * 0.45)), 640.0 / cell);
	float shape = 1.0 - smoothstep(base - soft, base + soft, p.y);
	return n + shape * cov - 0.8;
}

void fragment() {
	vec2 p = floor(UV * size);
	float H = size.y;
	// base gradient in 14 dithered bands
	float t = p.y / (H * 0.72);
	float q = t * 14.0;
	float band = floor(q) + (fract(q) > bayer4(p) ? 1.0 : 0.0);
	float tb = clamp(band / 14.0, 0.0, 1.0);
	vec3 col = tb < 0.5 ? mix(SKY_TOP, SKY_MID, tb * 2.0) : mix(SKY_MID, SKY_LOW, tb * 2.0 - 1.0);
	// pale storm light behind the far range
	float hz = 1.0 - abs(p.y - (H - 228.0)) / 40.0;
	if (hz > 0.0) {
		float g = floor(hz * 3.0 + bayer4(p) * 0.9) / 3.0;
		col = mix(col, SKY_PALE, g * (0.75 - 0.3 * storm));
	}
	vec2 rp = p + vec2(size.x * 0.0, 0.0);
	// high deck: slow (1 period per loop); scud: low and fast (4 periods per loop)
	float offA = loop_u * 640.0;
	float offB = loop_u * 4.0 * 640.0;
	float base_a = H * (0.30 + 0.10 * storm);
	float covA = 0.38 + 0.2 * storm;
	float dA = deck(rp, 128.0, offA, base_a, H * 0.18, covA);
	float dAl = deck(rp + vec2(-3.0, -5.0), 128.0, offA, base_a, H * 0.18, covA);
	// scud: a ragged band under the deck (shape = 1 above its base, so mask the top off)
	float sband = smoothstep(H * 0.16, H * 0.3, p.y);
	float covB = (0.3 + 0.18 * storm) * sband;
	float baseB = H * (0.46 + 0.06 * storm);
	float dB = deck(rp + vec2(0.0, 17.0), 80.0, offB, baseB, H * 0.06, covB);
	float dBl = deck(rp + vec2(-3.0, 13.0), 80.0, offB, baseB, H * 0.06, covB);
	float lightA = 0.0;
	float lightB = 0.0;
	// lightning: clouds near the strike light up (posterised), sheet glow inside the decks
	float fl = flash * exp(-abs(p.x - flash_x) / 170.0) * (1.0 - smoothstep(H * 0.2, H * 0.75, p.y) * 0.6);
	vec2 sd = (p - vec2(sheet_x, H * 0.2)) / vec2(150.0, 70.0);
	float sh = sheet * exp(-dot(sd, sd));
	float lull = 1.0 - storm;
	if (dA > 0.0) {
		vec3 c = dA > 0.12 ? CL_DEEP : CL_MID;
		c = mix(c, c * 1.5 + vec3(0.02, 0.025, 0.04), lull * 0.7);    // thinner, greyer in the lull
		if (dAl < 0.0 && dA > 0.025) { c = dA > 0.08 ? CL_LIT : CL_RIM; }   // lit rim, top-left edge
		// light follows the cloud's own density: thin parts glow, thick cores stay darker
		float L = (fl + sh * 0.9) * clamp(1.25 - dA * 2.5, 0.3, 1.25);
		if (L > 0.12) { c = mix(c, FL_A, 0.45); }
		if (L > 0.35) { c = (dAl < 0.0) ? FL_B : FL_A; }
		if (L > 0.75) { c = FL_B; }
		col = c;
	} else if (dA > -0.05 && fract((p.x + p.y) * 0.5) < 0.5) {
		col = mix(col, CL_MID, 0.6);    // checker fringe = pixel-art soft edge
	}
	if (dB > 0.0) {
		vec3 c = dB > 0.1 ? CL_DEEP * 0.9 : CL_MID * 0.85;
		c = mix(c, c * 1.5 + vec3(0.02, 0.025, 0.04), lull * 0.7);
		if (dBl < 0.0 && dB > 0.025) { c = CL_LIT * 0.95; }
		float L = (fl * 0.9 + sh * 0.5) * clamp(1.2 - dB * 2.5, 0.3, 1.2);
		if (L > 0.2) { c = FL_A * 0.85; }
		if (L > 0.6) { c = FL_B * 0.95; }
		col = c;
	}
	COLOR = vec4(col * bright, 1.0);
}
