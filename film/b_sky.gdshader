shader_type canvas_item;
// Shot B's last beat (film only): the night sky (film/sky_b.gd) dissolves in over the world with an ordered 4x4
// Bayer pattern per sky pixel, top rows first, so it never reads as a smooth cross-fade. Stars whose alpha is < 1
// twinkle between two levels (alpha = the star's phase); everything comes out opaque.
uniform float k = 0.0;          // dissolve: 0 = none of the sky .. 1 = all of it
uniform float t = 0.0;          // seconds, for the twinkle
uniform float top = 4.0;        // image row of the frame's top
uniform float rows = 180.0;     // frame rows

int m2(int x, int y) {
	return ((x ^ y) & 1) * 2 + (y & 1);
}

void fragment() {
	vec2 sz = vec2(textureSize(TEXTURE, 0));
	ivec2 p = ivec2(floor(UV * sz));
	int bx = p.x & 3;
	int by = p.y & 3;
	int m = 4 * m2(bx & 1, by & 1) + m2(bx >> 1, by >> 1);
	float b = (float(m) + 0.5) / 16.0;
	float v = 0.60 * b + 0.40 * clamp((float(p.y) - top) / rows, 0.0, 1.0);
	vec4 c = texture(TEXTURE, UV);
	if (c.a < 0.995) {
		float ph = (c.a - 0.5) * 2.0;
		float s = step(0.70, fract(t * (0.30 + 0.45 * ph) + ph * 3.7));
		c.rgb *= 1.0 - 0.45 * s;
	}
	COLOR = vec4(c.rgb, v < k ? 1.0 : 0.0);
}
