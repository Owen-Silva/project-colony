shader_type canvas_item;
// Full-screen colour pass over the world (under the HUD): Stardew-style warm grade, the day/night
// tint, darkness with warm point lights (campfires) cutting through it, and a soft vignette.
// Driven by game/art/grade.gd. Works in viewport px (a full-rect ColorRect at the origin).

uniform sampler2D screen : hint_screen_texture, filter_nearest;
uniform vec4 tint : source_color = vec4(1.0);
uniform float darkness = 0.0;
uniform vec4 night_col : source_color = vec4(0.29, 0.35, 0.60, 1.0);
uniform float warmth = 1.0;
uniform float vignette = 0.22;
uniform int light_count = 0;
uniform vec4 lights[24];            // xy = viewport px, z = radius px, w = strength 0..1
uniform vec4 light_col : source_color = vec4(1.0, 0.71, 0.35, 1.0);
uniform vec2 view_size = vec2(1280.0, 720.0);
varying vec2 v_px;

void vertex() {
	v_px = VERTEX;
}

void fragment() {
	vec3 c = texture(screen, SCREEN_UV).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	// warm grade: warmer mids/highs, plum-tinted shadows, a touch more saturation
	vec3 g = mix(c, c * vec3(1.045, 1.0, 0.9) + vec3(0.015, 0.006, 0.0), warmth);
	g += (1.0 - smoothstep(0.0, 0.42, l)) * vec3(0.035, 0.0, 0.05) * warmth;
	g = mix(vec3(l), g, 1.0 + 0.14 * warmth);
	g *= tint.rgb;
	// point lights
	float lit = 0.0;
	for (int i = 0; i < 24; i++) {
		if (i >= light_count) break;
		vec4 L = lights[i];
		float d = length(v_px - L.xy) / L.z;
		float a = clamp(1.0 - d, 0.0, 1.0);
		lit += a * a * L.w;
	}
	lit = clamp(lit, 0.0, 1.0);
	// night: darker, bluer, less saturated; lights cut through the dark
	float dk = darkness * (1.0 - 0.92 * lit);
	float gl = dot(g, vec3(0.299, 0.587, 0.114));
	vec3 night = mix(vec3(gl), g, 0.5) * night_col.rgb * 1.25;
	g = mix(g, night, dk);
	g += light_col.rgb * lit * lit * (0.06 + 0.42 * darkness);
	vec2 v = v_px / view_size - 0.5;
	g *= 1.0 - vignette * (0.7 + darkness) * dot(v, v) * 1.6;
	COLOR = vec4(g, 1.0);
}
