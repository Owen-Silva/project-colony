shader_type canvas_item;
// Whole-scene post pass on the art-res viewport: lull brightness, the lightning flash (a stark
// 4-tone white-blue posterise of the scene, blended in by `flash`), a soft weak-flash lift and a
// stepped vignette that keeps the eye on the left column and the ridge.

uniform float flash = 0.0;
uniform float lift = 0.0;
uniform float bright = 1.0;

void fragment() {
	vec3 c = texture(TEXTURE, UV).rgb * bright;
	float l = dot(c, vec3(0.3, 0.55, 0.15));
	vec3 poster = l > 0.20 ? vec3(0.93, 0.976, 0.984)
		: (l > 0.115 ? vec3(0.553, 0.706, 0.855)
		: (l > 0.06 ? vec3(0.29, 0.38, 0.6) : vec3(0.075, 0.08, 0.17)));
	float f = clamp(flash, 0.0, 1.0);
	float hard = smoothstep(0.3, 0.8, f);
	c = mix(c, poster, hard) + vec3(0.10, 0.14, 0.24) * (f * (1.0 - hard) + lift);
	// stepped vignette (3 rings), lighter towards the ridge on the right
	vec2 d = (UV - vec2(0.58, 0.46)) * vec2(1.0, 1.25);
	float r = length(d);
	float v = floor(smoothstep(0.42, 0.95, r) * 4.0) / 4.0;
	c *= 1.0 - 0.34 * v * (1.0 - hard);
	COLOR = vec4(c, 1.0);
}
