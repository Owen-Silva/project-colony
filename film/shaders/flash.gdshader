// Film only. The weapon flash far BEHIND the fleet (screen right, where the engines point), drawn behind the ships
// so hulls silhouette against it: a smooth FIRE glow ramping to a white core, a four-point flare, and a warm wash
// over the sky (clean look, film-a6: continuous, no dither). Sizes are in 960-wide layout units.
shader_type canvas_item;

uniform vec2 res = vec2(1920.0, 1080.0);
uniform vec2 fpos = vec2(-4000.0, -4000.0);   // output px
uniform float amt = 0.0;
uniform float rad = 1.0;                      // 960 units
uniform float wash = 0.0;
uniform float wash_r = 630.0;                 // 960 units

vec3 ramp(float v) {
	vec3 c = vec3(0.290, 0.090, 0.188);                                       // CLOTH_RED0 #4a1730
	c = mix(c, vec3(0.478, 0.122, 0.165), smoothstep(0.15, 0.3, v));          // FIRE0 #7a1f2a
	c = mix(c, vec3(0.831, 0.263, 0.173), smoothstep(0.3, 0.5, v));           // FIRE1 #d4432c
	c = mix(c, vec3(0.949, 0.525, 0.180), smoothstep(0.5, 0.8, v));           // FIRE2 #f2862e
	c = mix(c, vec3(1.0, 0.788, 0.290), smoothstep(0.8, 1.35, v));            // FIRE3 #ffc94a
	c = mix(c, vec3(1.0, 0.953, 0.722), smoothstep(1.35, 2.4, v));            // FIRE4 #fff3b8
	c = mix(c, vec3(1.0, 0.973, 0.918), smoothstep(2.4, 3.6, v));             // WHITE #fff8ea
	return c;
}

void fragment() {
	vec2 dv = (UV * res - fpos) * (540.0 / res.y);
	float r = length(dv);
	float g = amt * pow(rad / (r + 0.6), 1.35);
	// four-point flare: a thin horizontal streak and a shorter vertical one, both tapering to nothing a few radii out
	float tx = clamp(1.0 - abs(dv.x) / (rad * 7.0 + 24.0), 0.0, 1.0);
	float ty = clamp(1.0 - abs(dv.y) / (rad * 4.5 + 12.0), 0.0, 1.0);
	float hx = amt * max(0.0, 1.0 - abs(dv.y) / ((0.6 + rad * 0.05) * (0.35 + 0.65 * tx))) * rad * 3.2 / (abs(dv.x) + 2.0) * tx;
	float vy = amt * max(0.0, 1.0 - abs(dv.x) / ((0.6 + rad * 0.035) * (0.35 + 0.65 * ty))) * rad * 2.0 / (abs(dv.y) + 2.0) * ty;
	float v = max(g, max(hx, vy));
	float wr = clamp(1.0 - r / wash_r, 0.0, 1.0);
	v += wash * wr * wr * 0.3;
	COLOR = vec4(ramp(v), smoothstep(0.07, 0.26, v));
}
