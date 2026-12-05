shader_type canvas_item;
// Wind sway for trees, tufts and bushes, pixel-crisp: each art row is shifted sideways by a WHOLE
// number of art pixels, more the higher it is above the foot point. Works on atlas sprites placed
// with offset = -origin (local y = 0 at the foot). Sprites need >= 3 px transparent side margins.

uniform float amp = 1.6;          // art px of shift at `height` px above the foot
uniform float height = 64.0;      // px above the foot where the shift reaches amp
uniform float speed = 1.2;
varying float v_up;
varying float v_phase;

void vertex() {
	v_up = -VERTEX.y;
	vec2 wp = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xy;
	v_phase = wp.x * 0.021 + wp.y * 0.013;
}

void fragment() {
	float up = max(floor(v_up), 0.0) / height;
	float w = sin(TIME * speed + v_phase) + 0.45 * sin(TIME * speed * 2.3 + v_phase * 1.7);
	float shift = floor(amp * up * up * w * 0.7 + 0.5);
	vec2 uv = UV - vec2(shift * TEXTURE_PIXEL_SIZE.x, 0.0);
	COLOR = texture(TEXTURE, uv) * COLOR;
}
