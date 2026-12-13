// Film only. Engine glow (clean look, film-a6): a camera-facing quad with a smooth white core, an ICE body and a
// soft halo (a mild bloom), never smaller than min_px output px so distant ships stay visible as steady points.
// Drawn as additive light (premultiplied blend with alpha 0): it brightens what is behind it and leaves the
// layer's alpha (hull coverage) untouched, so the compositor never outlines it. burn (0..1) is the fleet
// opening its throttles after the flash: bigger, brighter engines.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, skip_vertex_transform, shadows_disabled, fog_disabled, blend_premul_alpha;

uniform vec4 core : source_color = vec4(1.0, 0.97, 0.92, 1.0);
uniform vec4 mid : source_color = vec4(0.93, 0.98, 0.98, 1.0);
uniform vec4 rim : source_color = vec4(0.55, 0.71, 0.85, 1.0);
uniform float radius = 0.6;
uniform float min_px = 1.8;
uniform float vp_h = 1080.0;
uniform float tan_half = 0.364;
uniform float flick = 0.0;   // thruster flicker amount; 0 = steady
uniform float burn = 0.0;
uniform float t = 0.0;
uniform vec4 haze_col : source_color = vec4(0.18, 0.161, 0.286, 1.0);
uniform float haze_d = 1100.0;
uniform float haze_start = 40.0;

const float HALO = 1.9;      // the quad reaches HALO * r (the halo beyond the body)

varying float hz;

void vertex() {
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float depth = max(-c.z, 0.01);
	float px_world = depth * 2.0 * tan_half / vp_h;
	hz = clamp(1.0 - exp(-max(depth - haze_start, 0.0) / haze_d), 0.0, 0.8) * 0.5;
	float ph = fract(sin(dot(MODEL_MATRIX[3].xyz, vec3(12.9898, 78.233, 37.719))) * 43758.5453) * 6.2832;
	float rr = radius * (1.0 + flick * (0.55 * sin(t * 29.0 + ph) + 0.45 * sin(t * 13.0 + ph * 2.3))) * (1.0 + 0.22 * burn);
	float r = max(rr, px_world * min_px);
	VERTEX = c.xyz + vec3(VERTEX.xy * 2.0 * r * HALO, r * 0.6);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float d = length(UV * 2.0 - 1.0) * HALO;   // in units of the glow radius
	if (d > HALO) discard;
	vec3 col = mix(rim.rgb, mid.rgb, 1.0 - smoothstep(0.55, 0.95, d));
	col = mix(col, core.rgb, 1.0 - smoothstep(0.28, 0.5, d));
	float body = 1.0 - smoothstep(0.78, 1.02, d);
	float halo = 1.0 - d / HALO;
	float inten = max(body, halo * halo * (0.42 + 0.2 * burn));
	ALBEDO = mix(col, haze_col.rgb, hz) * inten * (1.0 - hz * 0.6);
	ALPHA = 0.0;
}
