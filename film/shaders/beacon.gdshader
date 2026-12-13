// Film only. Blinking running light (clean look, film-a6): a soft round camera-facing dot, at least min_px output px
// across, on for `duty` of each 1/rate s cycle. The phase comes from the light's world position, so lights blink
// out of step. Drawn as additive light (blend_add) in the light-only viewport (shot_a.gd fxvp), never outlined.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, skip_vertex_transform, shadows_disabled, fog_disabled, blend_add;

uniform vec4 col : source_color = vec4(0.79, 0.25, 0.25, 1.0);
uniform vec4 core : source_color = vec4(1.0, 0.97, 0.92, 1.0);
uniform float radius = 0.2;
uniform float min_px = 2.6;
uniform float vp_h = 1080.0;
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
	float r = max(radius, px_world * min_px * 0.5) * on * 1.5;
	big = radius > px_world * 3.0 ? 1.0 : 0.0;
	VERTEX = c.xyz + vec3(VERTEX.xy * 2.0 * r, r * 0.5);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float d = length(UV * 2.0 - 1.0) * 1.5;   // 1.0 = the light's radius; the rest is a soft halo
	vec3 c = mix(col.rgb, core.rgb, big * (1.0 - smoothstep(0.25, 0.55, d)));
	float inten = max(1.0 - smoothstep(0.7, 1.0, d), 0.35 * pow(max(1.0 - d / 1.5, 0.0), 2.0));
	ALBEDO = c * inten;
	ALPHA = 1.0;
}
