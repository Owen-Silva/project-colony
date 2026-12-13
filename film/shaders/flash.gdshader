// Film only. The weapon flash far ahead, drawn behind the ships so hulls silhouette against it:
// stepped FIRE rings with Bayer-dithered edges, a four-point flare, and a warm wash over the sky.
shader_type canvas_item;

uniform vec2 lowres = vec2(640.0, 360.0);
uniform vec2 fpos = vec2(130.0, 136.0);
uniform float amt = 0.0;
uniform float rad = 1.0;
uniform float wash = 0.0;
uniform float wash_r = 420.0;

float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

void fragment() {
	vec2 lp = floor(UV * lowres);
	vec2 dv = lp + 0.5 - fpos;
	float r = length(dv);
	float th = bayer4(lp) - 0.5;
	float g = amt * pow(rad / (r + 0.6), 1.35);
	// four-point flare (pass 3): a thin horizontal streak and a shorter vertical one, both tapering to nothing
	// a few radii out instead of running edge to edge
	float tx = clamp(1.0 - abs(dv.x) / (rad * 7.0 + 24.0), 0.0, 1.0);
	float ty = clamp(1.0 - abs(dv.y) / (rad * 4.5 + 12.0), 0.0, 1.0);
	float hx = amt * max(0.0, 1.0 - abs(dv.y) / ((0.6 + rad * 0.05) * (0.35 + 0.65 * tx))) * rad * 3.2 / (abs(dv.x) + 2.0) * tx;
	float vy = amt * max(0.0, 1.0 - abs(dv.x) / ((0.6 + rad * 0.035) * (0.35 + 0.65 * ty))) * rad * 2.0 / (abs(dv.y) + 2.0) * ty;
	float v = max(g, max(hx, vy));
	float wr = clamp(1.0 - r / wash_r, 0.0, 1.0);
	v += wash * wr * wr * 0.3;
	v *= 1.0 + th * 0.55;
	vec3 col;
	float a = 1.0;
	if (v > 3.2) col = vec3(1.0, 0.973, 0.918);          // WHITE #fff8ea
	else if (v > 1.8) col = vec3(1.0, 0.953, 0.722);     // FIRE4 #fff3b8
	else if (v > 1.05) col = vec3(1.0, 0.788, 0.290);    // FIRE3 #ffc94a
	else if (v > 0.62) col = vec3(0.949, 0.525, 0.180);  // FIRE2 #f2862e
	else if (v > 0.38) col = vec3(0.831, 0.263, 0.173);  // FIRE1 #d4432c
	else if (v > 0.24) col = vec3(0.478, 0.122, 0.165);  // FIRE0 #7a1f2a
	else if (v > 0.15) col = vec3(0.290, 0.090, 0.188);  // CLOTH_RED0 #4a1730
	else a = 0.0;
	COLOR = vec4(a > 0.0 ? col : vec3(0.0), a);
}
