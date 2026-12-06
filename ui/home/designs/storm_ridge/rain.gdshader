shader_type canvas_item;
// Driving rain in art pixels: three layers of 1 px streaks slanting downwind. Streaks live in
// columns of a skewed grid; each layer falls a whole multiple of 64 cells per loop and drops are
// identified by (column, row mod 64), so the pattern after one loop is identical: no seam.
// `storm` (0..1) sets the density (drops fade in/out, never pop) and gust sheets sweep across.

uniform vec2 size = vec2(640.0, 360.0);
uniform float loop_u = 0.0;
uniform float storm = 1.0;
uniform float flash = 0.0;

float h21(vec2 p) {
	p = fract(p * vec2(233.34, 851.73));
	p += dot(p, p + 23.45);
	return fract(p.x * p.y);
}

// returns streak alpha (0..1) for pixel p
float layer(vec2 p, float cw, float ch, float slant, float cycles, float len, float dens, float sd) {
	float u = p.x - p.y * slant;
	float col = floor(u / cw);
	float in_col = u - col * cw;
	if (in_col >= 1.0) { return 0.0; }
	float y = p.y - loop_u * cycles * ch + h21(vec2(col, sd)) * ch;
	float row = floor(y / ch);
	float within = y - row * ch;
	float id = mod(row, 64.0);
	float r = h21(vec2(col * 1.37 + sd, id * 2.11));
	float vis = clamp((dens - r) / 0.08, 0.0, 1.0);
	float l = len * (0.7 + 0.6 * h21(vec2(id, col + sd)));
	float off = h21(vec2(col + 3.1, id + sd)) * (ch - l);
	float s = (within - off) / l;
	if (s < 0.0 || s > 1.0) { return 0.0; }
	return vis * (0.45 + 0.55 * s);
}

void fragment() {
	vec2 p = floor(UV * size);
	float g = 0.5 + 0.5 * sin((p.x * 0.8 - p.y * 0.55) / 70.0 - loop_u * 6.2831853 * 40.0);
	float gust = mix(0.75, 1.25, g);
	float d = storm * gust;
	float a_far = layer(p, 3.0, 36.0, 0.42, 448.0, 4.0, d * 0.85, 1.0);
	float a_mid = layer(p, 4.0, 48.0, 0.5, 576.0, 7.0, d * 0.75, 7.0);
	float a_near = layer(p, 7.0, 64.0, 0.58, 640.0, 11.0, d * 0.55, 13.0);
	vec3 c = vec3(0.0);
	float a = 0.0;
	if (a_far > 0.0) { c = vec3(0.45, 0.55, 0.72); a = a_far * 0.32; }
	if (a_mid > 0.0) { c = vec3(0.6, 0.72, 0.86); a = a_mid * 0.45; }
	if (a_near > 0.0) { c = vec3(0.75, 0.86, 0.95); a = a_near * 0.6; }
	c += flash * 0.25 * step(0.001, a);
	// a thin gusting veil of spray in heavy rain
	float veil = storm * storm * 0.10 * g;
	vec3 vc = vec3(0.3, 0.36, 0.5);
	c = mix(vc, c, a / max(a + veil * (1.0 - a), 0.001));
	a = a + veil * (1.0 - a);
	COLOR = vec4(c, a);
}
