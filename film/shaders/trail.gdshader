// Film only. Engine exhaust trail: a quad stretched from the engine (node origin) back along the node's +Z,
// turned to face the camera around that axis, tapering, never thinner than min_px low-res px. Stepped ICE
// bands with Bayer-dithered edges; length and brightness flicker per engine. Written with alpha 0.75 so the
// compositor (pixel_comp) shows it at full colour without an INK outline.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, skip_vertex_transform, shadows_disabled, fog_disabled, blend_mix;

uniform vec4 c_core : source_color = vec4(0.93, 0.98, 0.98, 1.0);
uniform vec4 c_mid : source_color = vec4(0.75, 0.88, 0.94, 1.0);
uniform vec4 c_rim : source_color = vec4(0.55, 0.71, 0.85, 1.0);
uniform vec4 c_tail : source_color = vec4(0.36, 0.5, 0.69, 1.0);
uniform float len = 4.0;
uniform float width = 0.5;
uniform float min_px = 1.2;
uniform float vp_h = 540.0;
uniform float tan_half = 0.364;
uniform float flick = 0.12;
uniform float t = 0.0;
uniform vec4 haze_col : source_color = vec4(0.18, 0.161, 0.286, 1.0);
uniform float haze_d = 1100.0;
uniform float haze_start = 40.0;

varying float vy;
varying float fl;
varying float hz;

float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

void vertex() {
	float ph = fract(sin(dot(MODEL_MATRIX[3].xyz, vec3(12.9898, 78.233, 37.719))) * 43758.5453) * 6.2832;
	fl = 1.0 + flick * (0.6 * sin(t * 31.0 + ph) + 0.4 * sin(t * 17.0 + ph * 2.3));
	vec3 a = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 b = (MODELVIEW_MATRIX * vec4(0.0, 0.0, len * fl, 1.0)).xyz;
	float y = VERTEX.y + 0.5;          // QuadMesh y: +0.5 top -> engine end
	y = 1.0 - y;                       // 0 at the engine, 1 at the tail
	vec3 p = mix(a, b, y);
	vec3 axis = b - a;
	vec3 side = cross(axis, p);
	float sl = length(side);
	side = sl > 1e-6 ? side / sl : vec3(1.0, 0.0, 0.0);
	float depth = max(-p.z, 0.01);
	float px_world = depth * 2.0 * tan_half / vp_h;
	hz = clamp(1.0 - exp(-max(depth - haze_start, 0.0) / haze_d), 0.0, 0.8) * 0.6;
	float w = max(width * (1.0 - y * 0.65), px_world * min_px * 0.5);
	VERTEX = p + side * VERTEX.x * 2.0 * w;
	NORMAL = vec3(0.0, 0.0, 1.0);
	vy = y;
}

void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float d = bayer4(FRAGCOORD.xy) - 0.5;
	float v = (1.0 - vy) * (1.0 - x * x * 0.7) * (0.85 + 0.15 * fl) + d * 0.22;
	if (v < 0.1) discard;
	vec3 col = v > 0.72 ? c_core.rgb : (v > 0.48 ? c_mid.rgb : (v > 0.27 ? c_rim.rgb : c_tail.rgb));
	ALBEDO = mix(col, haze_col.rgb, hz);
	ALPHA = 0.75;
}
