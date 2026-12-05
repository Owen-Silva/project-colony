shader_type canvas_item;
// From Orbit: deep space behind the globe. A dithered plum gradient, a faint sun glare from the
// top left (the same light that lights the globe), two drifting nebula veils and three parallax
// star layers. Every drift moves a whole number of periods per loop (loop_t 0..1), so the loop
// has no seam. Positions step by whole SCREEN px (smooth) while shapes stay on the art-px grid.

uniform sampler2D nebula : filter_nearest, repeat_enable;   // R, G = two tileable veils
uniform vec2 rect_px = vec2(1280.0, 720.0);  // rect size in screen px
uniform float k = 2.0;                       // screen px per art px
uniform float loop_t = 0.0;
uniform float period = 768.0;                // star field period in art px (multiple of every cell)
uniform vec2 neb_size = vec2(256.0, 128.0);  // nebula texels; one texel = 2 art px

uniform vec4 sky_top : source_color = vec4(0.09, 0.07, 0.15, 1.0);
uniform vec4 sky_bot : source_color = vec4(0.18, 0.13, 0.29, 1.0);
uniform vec4 neb_a : source_color = vec4(0.298, 0.227, 0.471, 1.0);
uniform vec4 neb_b : source_color = vec4(0.141, 0.373, 0.431, 1.0);
uniform vec4 glow : source_color = vec4(1.0, 0.706, 0.353, 1.0);
uniform vec4 star_hi : source_color = vec4(1.0, 0.973, 0.918, 1.0);
uniform vec4 star_warm : source_color = vec4(1.0, 0.847, 0.42, 1.0);
uniform vec4 star_cool : source_color = vec4(0.624, 0.847, 1.0, 1.0);

const float B[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);

float bayer(vec2 a) {
	ivec2 i = ivec2(mod(a, 4.0));
	return (B[i.y * 4 + i.x] + 0.5) / 16.0;
}
float h21(vec2 c) { return fract(sin(dot(c, vec2(127.1, 311.7))) * 43758.5453); }
vec2 h22(vec2 c) { return fract(sin(vec2(dot(c, vec2(127.1, 311.7)), dot(c, vec2(269.5, 183.3)))) * 43758.5453); }

// One star layer. Returns rgb in .xyz and coverage in .w.
vec4 stars(vec2 spx, float turns, float cell, float dens, float big, float salt) {
	float off = floor(fract(loop_t * turns) * period * k + 0.5);    // whole screen px
	vec2 a = vec2(mod(floor((spx.x + off) / k), period), floor(spx.y / k));
	vec2 c = floor(a / cell);
	float h = h21(c + salt);
	if (h > dens) return vec4(0.0);
	vec2 sp = floor(h22(c + salt * 1.7) * (cell - 4.0)) + 2.0;
	vec2 dd = abs(a - c * cell - sp);
	float m = dd.x + dd.y;
	float hh = h21(c * 1.31 + salt + 7.0);
	float tw = 0.6 + 0.4 * sin(TAU * (loop_t * floor(20.0 + hh * 40.0)) + hh * TAU);   // whole cycles per loop
	vec3 col = hh < 0.2 ? star_warm.rgb : (hh > 0.8 ? star_cool.rgb : star_hi.rgb);
	if (m < 0.5) return vec4(col, 0.45 + 0.55 * tw * (0.6 + 0.4 * big));
	if (big > 0.5 && m < 1.5 && hh > 0.55) return vec4(col, 0.4 * tw);                     // plus-shaped sparkle
	if (big > 0.5 && hh > 0.9 && (dd.x < 0.5 || dd.y < 0.5) && m < 2.5) return vec4(col, 0.2 * tw * tw);
	return vec4(0.0);
}

void fragment() {
	vec2 spx = UV * rect_px;
	vec2 a = floor(spx / k);
	float canvas_h = rect_px.y / k;
	float dith = bayer(a);
	// Gradient in 6 dithered bands.
	float g = clamp(a.y / canvas_h, 0.0, 1.0) * 5.0 + (dith - 0.5) * 0.9;
	vec3 c = mix(sky_top.rgb, sky_bot.rgb, clamp(floor(g + 0.5) / 5.0, 0.0, 1.0));
	// Sun glare from beyond the top-left corner: three faint rings.
	float sd = length((a - vec2(-0.12, -0.25) * canvas_h) / canvas_h) + (dith - 0.5) * 0.05;
	if (sd < 0.55) c = mix(c, glow.rgb, 0.11);
	else if (sd < 0.85) c = mix(c, glow.rgb, 0.065);
	else if (sd < 1.2) c = mix(c, glow.rgb, 0.03);
	// Nebula veils: one texel = 2 art px; they drift a whole tile per loop (far = slowest).
	float noff = floor(fract(loop_t) * neb_size.x * 2.0 * k + 0.5);
	vec2 na = vec2(floor((spx.x + noff) / k), a.y);
	vec2 nt = texture(nebula, (floor(na / 2.0) + 0.5) / neb_size).rg;
	float ndith = bayer(floor(na / 2.0));
	if (nt.r > 0.62 + ndith * 0.12) c = mix(c, neb_a.rgb, 0.42);
	else if (nt.r > 0.5 + ndith * 0.12) c = mix(c, neb_a.rgb, 0.22);
	if (nt.g > 0.64 + ndith * 0.12) c = mix(c, neb_b.rgb, 0.3);
	else if (nt.g > 0.54 + ndith * 0.12) c = mix(c, neb_b.rgb, 0.13);
	// Stars: far (dense, dim, slow), mid, near (sparse, sparkling, fastest).
	vec4 s1 = stars(spx, 1.0, 8.0, 0.28, 0.0, 1.0);
	vec4 s2 = stars(spx, 2.0, 16.0, 0.42, 0.0, 17.0);
	vec4 s3 = stars(spx, 3.0, 32.0, 0.36, 1.0, 41.0);
	c = mix(c, s1.rgb, s1.a * 0.55);
	c = mix(c, s2.rgb, s2.a * 0.8);
	c = mix(c, s3.rgb, s3.a);
	COLOR = vec4(c, 1.0);
}
