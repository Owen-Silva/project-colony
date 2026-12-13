// Film only. Shows the low-res 3D layer at full size with nearest sampling and adds the game's 1 px INK
// outline around every silhouette (any empty pixel touching a drawn one turns INK). Exhaust trails are drawn
// with alpha 0.75 (film/shaders/trail.gdshader): shown at full colour (rgb / a) and never outlined.
shader_type canvas_item;

uniform vec2 lowres = vec2(640.0, 360.0);
// rim light (pass 3): the key light comes from the upper left, so a lit hull pixel with empty space above it
// (or, weaker, to its left) catches a WHITE rim. Skipped on windows, FIRE, glows and ICE (warm or blue pixels).
uniform float rim = 0.7;
// flash rim (pass 4): while the flash burns (famt > 0), a lit pixel whose neighbour toward the flash (fpos, low-res
// px; biased upward) is empty takes a warm rim: hot near the flash, a faint warm edge far from it. Pixels the toon
// shader already lit warm (ours, the near ships) keep a hot rim at any distance. Same falloff as toon.gdshader.
uniform vec2 fpos = vec2(-4000.0, -4000.0);
uniform float famt = 0.0;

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
		if (famt > 0.0 && c.b - c.r < 0.16) {
			vec2 dv = fpos - (lp + 0.5);
			float r = length(dv);
			vec2 dn = normalize(dv / max(r, 1.0) + vec2(0.0, -0.5));
			float sx = dn.x < 0.0 ? -1.0 : 1.0;
			float sy = dn.y < 0.0 ? -1.0 : 1.0;
			float ex = texture(TEXTURE, (lp + vec2(0.5 + sx, 0.5)) / lowres).a < 0.5 ? smoothstep(0.05, 0.55, abs(dn.x)) : 0.0;
			float ey = texture(TEXTURE, (lp + vec2(0.5, 0.5 + sy)) / lowres).a < 0.5 ? smoothstep(0.05, 0.55, abs(dn.y)) : 0.0;
			float e = max(ex, ey);
			if (e > 0.0) {
				float att = mix(1.0, 0.05, smoothstep(140.0, 640.0, r));
				bool warm = c.r > 0.85 && c.g > 0.55 && (c.r - c.b > 0.35 || (c.g > 0.9 && c.b < 0.8));
				if (warm) att = max(att, 0.8);
				float rs = famt * att * e;
				if (rs > 0.6) col = vec3(1.0, 0.953, 0.722);
				else if (rs > 0.32) col = vec3(1.0, 0.788, 0.290);
				else if (rs > 0.1) col = mix(col, vec3(0.949, 0.525, 0.180), 0.55);
			}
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
