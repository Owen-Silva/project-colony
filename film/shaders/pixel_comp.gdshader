// Film only. Shows the low-res 3D layer at full size with nearest sampling and adds the game's 1 px INK
// outline around every silhouette (any empty pixel touching a drawn one turns INK). Exhaust trails are drawn
// with alpha 0.75 (film/shaders/trail.gdshader): shown at full colour (rgb / a) and never outlined.
shader_type canvas_item;

uniform vec2 lowres = vec2(640.0, 360.0);
// rim light (pass 3): the key light comes from the upper left, so a lit hull pixel with empty space above it
// (or, weaker, to its left) catches a WHITE rim. Skipped on windows, FIRE, glows and ICE (warm or blue pixels).
uniform float rim = 0.7;

void fragment() {
	vec2 lp = floor(UV * lowres);
	vec4 c = texture(TEXTURE, (lp + 0.5) / lowres);
	if (c.a > 0.985) {
		vec3 col = c.rgb;
		float up = texture(TEXTURE, (lp + vec2(0.5, -0.5)) / lowres).a;
		float lf = texture(TEXTURE, (lp + vec2(-0.5, 0.5)) / lowres).a;
		float edge = up < 0.5 ? 1.0 : (lf < 0.5 ? 0.6 : 0.0);
		float lum = dot(col, vec3(0.299, 0.587, 0.114));
		if (edge > 0.0 && lum < 0.9 && col.b - col.r < 0.16 && col.r - col.b < 0.3) {
			col = mix(col, vec3(1.0, 0.973, 0.918), rim * edge * smoothstep(0.3, 0.75, lum));
		}
		COLOR = vec4(col, 1.0);
	} else if (c.a > 0.5) {
		COLOR = vec4(clamp(c.rgb / c.a, 0.0, 1.0), 1.0);
	} else {
		float a = step(0.985, texture(TEXTURE, (lp + vec2(1.5, 0.5)) / lowres).a)
			+ step(0.985, texture(TEXTURE, (lp + vec2(-0.5, 0.5)) / lowres).a)
			+ step(0.985, texture(TEXTURE, (lp + vec2(0.5, 1.5)) / lowres).a)
			+ step(0.985, texture(TEXTURE, (lp + vec2(0.5, -0.5)) / lowres).a);
		COLOR = a > 0.5 ? vec4(0.114, 0.090, 0.157, 1.0) : vec4(0.0);
	}
}
