shader_type canvas_item;
render_mode blend_add;
// Valley Dawn: low sunlight from the top-left (the art's light direction). A warm wash near the sun
// corner in 4 hard steps with an ordered-dither seam, plus slow light shafts fanning out from the
// off-screen sun, cut into 2 crisp levels. Viewport px (the world viewport is at art resolution).

uniform float strength = 1.0;
uniform float shift = 0.0;          // shaft drift (radians, periodic with the loop)
uniform vec4 col : source_color = vec4(1.0, 0.71, 0.35, 1.0);
uniform vec2 view_size = vec2(640.0, 360.0);
varying vec2 v_px;

void vertex() {
	v_px = VERTEX;
}

float bayer4(vec2 p) {
	ivec2 i = ivec2(mod(floor(p), 4.0));
	int idx = i.x + i.y * 4;
	int m[16] = int[](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
	return (float(m[idx]) + 0.5) / 16.0;
}

void fragment() {
	vec2 p = floor(v_px);
	vec2 sun = vec2(-0.18, -0.42) * view_size;
	vec2 d = p - sun;
	float dist = length(d) / length(view_size);
	float ang = atan(d.y, d.x);
	float sh = sin(ang * 19.0 + shift) * 0.5 + sin(ang * 31.0 - shift * 2.0 + 1.3) * 0.32 + sin(ang * 7.0 + shift) * 0.3;
	float rays = step(0.42, sh) + step(0.78, sh);
	float fall = clamp(1.25 - dist * 1.15, 0.0, 1.0);
	float wash = clamp(1.0 - dist * 0.95, 0.0, 1.0) * 4.0;
	wash = floor(wash + (bayer4(p) - 0.5) * 0.8) / 4.0;
	vec3 c = col.rgb * (max(wash, 0.0) * 0.16 + rays * 0.045 * fall);
	COLOR = vec4(c * strength, 1.0);
}
