// Film only. Engine glow: camera-facing quad that never shrinks below min_px low-res pixels,
// so distant ships stay visible as steady points instead of flickering away. Stepped colour rings.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, skip_vertex_transform, shadows_disabled, fog_disabled;

uniform vec4 core : source_color = vec4(1.0, 0.97, 0.92, 1.0);
uniform vec4 mid : source_color = vec4(0.93, 0.98, 0.98, 1.0);
uniform vec4 rim : source_color = vec4(0.55, 0.71, 0.85, 1.0);
uniform float radius = 0.6;
uniform float min_px = 1.0;
uniform float vp_h = 360.0;
uniform float tan_half = 0.364;
uniform float flick = 0.0;   // thruster flicker amount (v2); 0 = steady
uniform float t = 0.0;
uniform vec4 haze_col : source_color = vec4(0.18, 0.161, 0.286, 1.0);
uniform float haze_d = 1100.0;
uniform float haze_start = 40.0;

varying float minned;
varying float hz;

float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

void vertex() {
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float depth = max(-c.z, 0.01);
	float px_world = depth * 2.0 * tan_half / vp_h;
	hz = clamp(1.0 - exp(-max(depth - haze_start, 0.0) / haze_d), 0.0, 0.8) * 0.5;
	float ph = fract(sin(dot(MODEL_MATRIX[3].xyz, vec3(12.9898, 78.233, 37.719))) * 43758.5453) * 6.2832;
	float rr = radius * (1.0 + flick * (0.55 * sin(t * 29.0 + ph) + 0.45 * sin(t * 13.0 + ph * 2.3)));
	float r = max(rr, px_world * min_px);
	minned = rr < px_world * min_px * 1.5 ? 1.0 : 0.0;
	VERTEX = c.xyz + vec3(VERTEX.xy * 2.0 * r, r * 0.6);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec2 uv = UV * 2.0 - 1.0;
	float r = length(uv);
	if (r > 1.0) discard;
	vec3 col;
	if (minned > 0.5) {
		col = core.rgb;
	} else {
		float d = bayer4(FRAGCOORD.xy) - 0.5;
		float q = r + d * 0.25;
		col = q < 0.4 ? core.rgb : (q < 0.72 ? mid.rgb : rim.rgb);
	}
	ALBEDO = mix(col, haze_col.rgb, hz);
}
