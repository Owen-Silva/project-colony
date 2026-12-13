// Film only. Blinking running light: camera-facing square dot, at least min_px low-res px, on for `duty` of
// each 1/rate s cycle. The phase comes from the light's world position, so lights blink out of step.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, skip_vertex_transform, shadows_disabled, fog_disabled;

uniform vec4 col : source_color = vec4(0.79, 0.25, 0.25, 1.0);
uniform vec4 core : source_color = vec4(1.0, 0.97, 0.92, 1.0);
uniform float radius = 0.2;
uniform float min_px = 1.0;
uniform float vp_h = 540.0;
uniform float tan_half = 0.364;
uniform float rate = 1.0;
uniform float duty = 0.3;
uniform float t = 0.0;

varying float big;

void vertex() {
	float ph = fract(sin(dot(MODEL_MATRIX[3].xyz, vec3(41.31, 17.77, 63.11))) * 43758.5453);
	float on = fract(t * rate + ph) < duty ? 1.0 : 0.0;
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float depth = max(-c.z, 0.01);
	float px_world = depth * 2.0 * tan_half / vp_h;
	float r = max(radius, px_world * min_px * 0.5) * on;
	big = radius > px_world * 1.6 ? 1.0 : 0.0;
	VERTEX = c.xyz + vec3(VERTEX.xy * 2.0 * r, r * 0.5);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec2 uv = abs(UV * 2.0 - 1.0);
	ALBEDO = (big > 0.5 && max(uv.x, uv.y) < 0.4) ? core.rgb : col.rgb;
}
