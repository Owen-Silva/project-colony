shader_type canvas_item;
// Valley Dawn morning mist. TEXTURE = per-tile mist density (linear filtered, from the generator's
// elevation + the river corridor). Two drifting tileable noise layers break it into banks; the result
// is cut into 3 crisp alpha bands with a 4x4 ordered dither on the band edges (cel-shaded mist, like
// the art's 3-4 tone rule). Lit tops lean warm, the thin edges lean cool. amount 1 = thick, 0 = gone.

uniform sampler2D noise : filter_linear, repeat_enable;
uniform float amount = 1.0;
uniform float warm = 0.0;
uniform vec2 drift1 = vec2(0.0);
uniform vec2 drift2 = vec2(0.0);
uniform vec4 lit_col : source_color = vec4(0.98, 0.95, 0.85, 1.0);
uniform vec4 shade_col : source_color = vec4(0.73, 0.70, 0.78, 1.0);
uniform vec4 gold_col : source_color = vec4(1.0, 0.85, 0.55, 1.0);
varying vec2 v_wp;

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

float bayer4(vec2 p) {
	ivec2 i = ivec2(mod(floor(p), 4.0));
	int idx = i.x + i.y * 4;
	int m[16] = int[](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
	return (float(m[idx]) + 0.5) / 16.0;
}

void fragment() {
	vec2 p = floor(v_wp);
	float base = texture(TEXTURE, UV).r;
	float n1 = texture(noise, (p + drift1) / vec2(300.0, 190.0)).r;
	float n2 = texture(noise, (p + drift2) / vec2(150.0, 110.0)).r;
	float n = smoothstep(0.28, 0.72, n1 * 0.62 + n2 * 0.38);       // patchy banks, clear gaps
	float d = base * (0.15 + 1.15 * n) - (1.0 - amount) * 0.8;
	float v = clamp((d - 0.1) / 0.5, 0.0, 1.0) * 3.0;
	float band = clamp(floor(v + (bayer4(p) - 0.5) * 0.9), 0.0, 3.0);
	// lit from the top-left: the bank's upper-left rim is a band brighter
	float rim = texture(noise, (p + drift1 + vec2(3.0, 3.0)) / vec2(300.0, 190.0)).r;
	vec3 col = mix(shade_col.rgb, lit_col.rgb, clamp(band / 3.0 + step(rim, n1 - 0.01) * 0.25, 0.0, 1.0));
	col = mix(col, gold_col.rgb, warm * 0.4 * band / 3.0);
	float a = band * 0.2;
	COLOR = vec4(col, a);
}
