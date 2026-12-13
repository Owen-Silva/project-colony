// Film only. Ordered-dither dissolve to a flat colour (pixel-art fade). progress 0 = fully covered.
shader_type canvas_item;

uniform vec2 lowres = vec2(640.0, 360.0);
uniform float progress = 1.0;
uniform vec4 tint = vec4(0.059, 0.051, 0.106, 1.0);

float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

void fragment() {
	vec2 lp = floor(UV * lowres);
	COLOR = bayer4(lp) >= progress ? tint : vec4(0.0);
}
