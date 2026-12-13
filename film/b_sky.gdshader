shader_type canvas_item;
// Shot B's last beat (film only): the night sky (film/sky_b.gd) sweeps in over the world from the top as a soft,
// clean front: pure sky above it, pure world below it, and a band ~36% of the frame tall between them where the sky's
// alpha ramps smoothly (no dither, no screen door). The ramp is sampled per sky pixel row, so it moves in the game's
// pixel steps. Stars whose alpha is < 1 twinkle between two levels (alpha = the star's phase).
uniform float front = -1.0;     // the front's centre, as a fraction of the frame height (<0 above it, >1 below)
uniform float band = 0.36;      // the soft band's height, as a fraction of the frame height
uniform float t = 0.0;          // seconds, for the twinkle
uniform float top = 8.0;        // image row at the frame's top (set every frame: the sky slides)
uniform float rows = 360.0;     // frame rows

void fragment() {
	vec2 sz = vec2(textureSize(TEXTURE, 0));
	ivec2 p = ivec2(floor(UV * sz));
	float fy = (float(p.y) + 0.5 - top) / rows;
	float r = clamp((fy - front) / band + 0.5, 0.0, 1.0);
	vec4 c = texture(TEXTURE, UV);
	if (c.a < 0.995) {
		float ph = (c.a - 0.5) * 2.0;
		float s = step(0.70, fract(t * (0.30 + 0.45 * ph) + ph * 3.7));
		c.rgb *= 1.0 - 0.45 * s;
	}
	COLOR = vec4(c.rgb, 1.0 - smoothstep(0.0, 1.0, r));
}
