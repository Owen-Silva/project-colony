// Film only. Shows the low-res 3D layer at full size with nearest sampling and adds the game's 1 px INK
// outline around every silhouette (any empty pixel touching a drawn one turns INK). Exhaust trails are drawn
// with alpha 0.75 (film/shaders/trail.gdshader): shown at full colour (rgb / a) and never outlined.
shader_type canvas_item;

uniform vec2 lowres = vec2(640.0, 360.0);

void fragment() {
	vec2 lp = floor(UV * lowres);
	vec4 c = texture(TEXTURE, (lp + 0.5) / lowres);
	if (c.a > 0.985) {
		COLOR = vec4(c.rgb, 1.0);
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
