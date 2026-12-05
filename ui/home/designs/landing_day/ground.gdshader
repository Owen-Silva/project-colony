shader_type canvas_item;
// Landing Day ground: the game's grass material tiled over a clearing, ringed by forest floor.
// Works in art px (the World node scales by the UI scale); every decision is made per whole art
// pixel so edges stay crisp. Edge = 1 px dark seam on the grass side + a 2 px shade under the forest.

uniform sampler2D grass_tex : filter_nearest, repeat_enable;
uniform sampler2D forest_tex : filter_nearest, repeat_enable;
uniform vec2 c_center = vec2(288.0, 198.0);
uniform vec2 c_radii = vec2(256.0, 130.0);
uniform vec4 seam_col : source_color = vec4(0.13, 0.26, 0.23, 1.0);
uniform vec4 shade_col : source_color = vec4(0.16, 0.09, 0.24, 0.28);
varying vec2 p;

void vertex() {
	p = VERTEX;
}

float h21(vec2 q) {
	return fract(sin(dot(q, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 q) {
	vec2 i = floor(q);
	vec2 f = fract(q);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}

bool forest(vec2 q) {
	vec2 d = (q - c_center) / c_radii;
	float f = length(d) + (vnoise(q / 23.0) - 0.5) * 0.26 + (vnoise(q / 7.0) - 0.5) * 0.07;
	return f > 1.0;
}

void fragment() {
	vec2 q = floor(p) + 0.5;
	vec2 gs = vec2(textureSize(grass_tex, 0));
	vec4 c;
	if (forest(q)) {
		c = texture(forest_tex, q / gs);
	} else {
		c = texture(grass_tex, q / gs);
		if (forest(q + vec2(1.0, 0.0)) || forest(q - vec2(1.0, 0.0)) || forest(q - vec2(0.0, 1.0)) || forest(q + vec2(0.0, 1.0))) {
			c = seam_col;
		} else if (forest(q - vec2(0.0, 2.0)) || forest(q - vec2(0.0, 3.0))) {
			c.rgb = mix(c.rgb, shade_col.rgb, shade_col.a);
		}
	}
	COLOR = c;
}
