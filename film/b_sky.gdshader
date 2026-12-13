shader_type canvas_item;
// Shot B's last beat (film only): the night sky (film/sky_b.gd) sweeps in over the world from the top as a narrow
// front: pure sky above it, pure world below it, and only a band ~12% of the frame tall dithered between them with
// an ordered 4x4 Bayer pattern per sky pixel (= the game's pixel size), so it never reads as a cross-fade or a
// screen door. Stars whose alpha is < 1 twinkle between two levels (alpha = the star's phase); all comes out opaque.
uniform float front = -1.0;     // the front's centre, as a fraction of the frame height (<0 above it, >1 below)
uniform float band = 0.12;      // the dithered band's height, as a fraction of the frame height
uniform float t = 0.0;          // seconds, for the twinkle
uniform float top = 4.0;        // image row at the frame's top (set every frame: the sky slides)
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
	float fy = (float(p.y) + 0.5 - top) / rows;
	float r = clamp((fy - front) / band + 0.5, 0.0, 1.0);
	vec4 c = texture(TEXTURE, UV);
	if (c.a < 0.995) {
		float ph = (c.a - 0.5) * 2.0;
		float s = step(0.70, fract(t * (0.30 + 0.45 * ph) + ph * 3.7));
		c.rgb *= 1.0 - 0.45 * s;
	}
	COLOR = vec4(c.rgb, b > r ? 1.0 : 0.0);
}
