// Film only. Engine exhaust trail (clean look, film-a6): a quad stretched from the engine (node origin) back along
// the node's +Z (toward the flash behind the fleet), turned to face the camera around that axis, tapering, never
// thinner than min_px output px. A smooth ICE gradient, white-hot at the nozzle, soft at the edges and fading to
// nothing at the tail; length and brightness flicker per engine. Drawn as additive light (premultiplied blend,
// alpha 0) so the compositor never outlines it. burn (0..1): the fleet running flat out after the flash.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, skip_vertex_transform, shadows_disabled, fog_disabled, blend_premul_alpha;

uniform vec4 c_core : source_color = vec4(0.93, 0.98, 0.98, 1.0);
uniform vec4 c_mid : source_color = vec4(0.75, 0.88, 0.94, 1.0);
uniform vec4 c_rim : source_color = vec4(0.55, 0.71, 0.85, 1.0);
uniform vec4 c_tail : source_color = vec4(0.36, 0.5, 0.69, 1.0);
uniform float len = 4.0;
uniform float width = 0.5;
uniform float min_px = 2.4;
uniform float vp_h = 1080.0;
uniform float tan_half = 0.364;
uniform float flick = 0.12;
uniform float burn = 0.0;
uniform float t = 0.0;
uniform vec4 haze_col : source_color = vec4(0.18, 0.161, 0.286, 1.0);
uniform float haze_d = 1100.0;
uniform float haze_start = 40.0;

varying float vy;
varying float fl;
varying float hz;

void vertex() {
	float ph = fract(sin(dot(MODEL_MATRIX[3].xyz, vec3(12.9898, 78.233, 37.719))) * 43758.5453) * 6.2832;
	fl = 1.0 + flick * (0.6 * sin(t * 31.0 + ph) + 0.4 * sin(t * 17.0 + ph * 2.3));
	vec3 a = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 b = (MODELVIEW_MATRIX * vec4(0.0, 0.0, len * fl * (1.0 + 0.6 * burn), 1.0)).xyz;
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
	float w = max(width * (1.0 - y * 0.6), px_world * min_px * 0.5);
	VERTEX = p + side * VERTEX.x * 2.0 * w;
	NORMAL = vec3(0.0, 0.0, 1.0);
	vy = y;
}

void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float along = 1.0 - vy;
	float v = along * (1.0 - x * x * 0.7) * (0.85 + 0.15 * fl) * (1.0 + 0.2 * burn);
	vec3 col = mix(c_tail.rgb, c_rim.rgb, smoothstep(0.12, 0.35, v));
	col = mix(col, c_mid.rgb, smoothstep(0.35, 0.55, v));
	col = mix(col, c_core.rgb, smoothstep(0.6, 0.85, v));
	float inten = smoothstep(0.0, 0.32, v) * (1.0 - smoothstep(0.55, 1.0, x)) * (0.82 + 0.18 * burn);
	ALBEDO = mix(col, haze_col.rgb, hz) * inten * (1.0 - hz * 0.6);
	ALPHA = 0.0;
}
