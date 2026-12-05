shader_type canvas_item;
// The time-lapse grade, drawn on the TextureRect that shows the world SubViewport (so it works inside
// any host, no screen texture). Same look as game/art/grade.gdshader (warm grade, day/night tint,
// warm point lights through the dark, vignette) plus racing cloud shadows and a rewind wash.
// All maths in ART px (the SubViewport's pixels), so light edges stay on the pixel grid.

uniform vec4 tint : source_color = vec4(1.0);
uniform float darkness = 0.0;
uniform vec4 night_col : source_color = vec4(0.29, 0.35, 0.60, 1.0);
uniform float warmth = 1.0;
uniform float vignette = 0.22;
uniform int light_count = 0;
uniform vec4 lights[24];            // xy = art px, z = radius art px, w = strength 0..1
uniform vec4 light_col : source_color = vec4(1.0, 0.71, 0.35, 1.0);
uniform vec2 art_size = vec2(640.0, 360.0);
uniform float clouds = 0.0;         // cloud shadow strength (daylight)
uniform vec2 cloud_off = vec2(0.0); // art px; whole periods per loop -> seamless
uniform vec4 cloud_col : source_color = vec4(0.16, 0.09, 0.24, 1.0);
uniform float rewind = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
// value noise, periodic in cells
float vn(vec2 x, float period) {
	vec2 i = floor(x);
	vec2 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(mod(i, period));
	float b = hash(mod(i + vec2(1.0, 0.0), period));
	float c = hash(mod(i + vec2(0.0, 1.0), period));
	float d = hash(mod(i + vec2(1.0, 1.0), period));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void fragment() {
	vec2 ap = floor(UV * art_size) + 0.5;
	vec3 c = texture(TEXTURE, UV).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	vec3 g = mix(c, c * vec3(1.045, 1.0, 0.9) + vec3(0.015, 0.006, 0.0), warmth);
	g += (1.0 - smoothstep(0.0, 0.42, l)) * vec3(0.035, 0.0, 0.05) * warmth;
	g = mix(vec3(l), g, 1.0 + 0.14 * warmth);
	// cloud shadows: two periodic octaves (72 px x 16 cells, 36 px x 32 cells = 1152 px both)
	if (clouds > 0.001) {
		vec2 q = ap + cloud_off;
		float n = vn(q / 72.0, 16.0) * 0.68 + vn(q / 36.0 + vec2(5.3, 1.7), 32.0) * 0.32;
		float s = smoothstep(0.55, 0.60, n) * 0.6 + smoothstep(0.62, 0.70, n) * 0.4;
		g = mix(g, g * mix(vec3(1.0), cloud_col.rgb * 2.8, 0.42), s * clouds);
	}
	g *= tint.rgb;
	float lit = 0.0;
	for (int i = 0; i < 24; i++) {
		if (i >= light_count) break;
		vec4 L = lights[i];
		float d = length(ap - L.xy) / L.z;
		float a = clamp(1.0 - d, 0.0, 1.0);
		lit += a * a * L.w;
	}
	lit = clamp(lit, 0.0, 1.0);
	float dk = darkness * (1.0 - 0.92 * lit);
	float gl = dot(g, vec3(0.299, 0.587, 0.114));
	vec3 night = mix(vec3(gl), g, 0.5) * night_col.rgb * 1.25;
	g = mix(g, night, dk);
	g += light_col.rgb * lit * lit * (0.06 + 0.42 * darkness);
	// rewind: a warm, slightly washed-out look while time runs backwards
	float rl = dot(g, vec3(0.299, 0.587, 0.114));
	g = mix(g, vec3(rl) * vec3(1.08, 1.0, 0.86) + 0.04, rewind * 0.45);
	vec2 v = ap / art_size - 0.5;
	g *= 1.0 - vignette * (0.7 + darkness) * dot(v, v) * 1.6;
	COLOR = vec4(g, 1.0);
}
