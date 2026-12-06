shader_type canvas_item;
// Storm grade for the landscape layers (palette colours in, stormy dusk out) plus an optional
// pixel-crisp wind bend for trees: each art row shifts sideways by WHOLE pixels, more the higher it
// sits above the foot point (sprites placed with offset = -origin, so local y = 0 at the foot).
// All motion comes from `loop_u` (the home loop phase 0..1) with integer frequencies, so it loops.

uniform vec3 tint = vec3(0.46, 0.53, 0.74);
uniform vec3 fog_col = vec3(0.16, 0.19, 0.30);
uniform float fog = 0.0;
uniform float bright = 1.0;
uniform float loop_u = 0.0;
uniform float lean = 0.0;       // steady downwind shift (art px at bend_h)
uniform float gust = 0.0;       // gust amplitude (art px at bend_h)
uniform float bend_h = 70.0;
varying float v_up;
varying float v_phase;

void vertex() {
	v_up = -VERTEX.y;
	vec2 wp = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xy;
	v_phase = wp.x * 0.037 + wp.y * 0.011;
}

void fragment() {
	vec2 uv = UV;
	if (lean != 0.0 || gust != 0.0) {
		float up = max(floor(v_up), 0.0) / bend_h;
		float w = sin(6.2831853 * 30.0 * loop_u + v_phase) + 0.45 * sin(6.2831853 * 67.0 * loop_u + v_phase * 1.7);
		float shift = floor((lean + gust * w) * up * up + 0.5);
		uv.x -= shift * TEXTURE_PIXEL_SIZE.x;
	}
	vec4 c = texture(TEXTURE, uv);
	if (uv.x < 0.0 || uv.x > 1.0) { c.a = 0.0; }
	c.rgb = mix(c.rgb * tint, fog_col, fog) * bright;
	COLOR = c * COLOR;
}
