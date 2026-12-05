shader_type canvas_item;
// World objects from the atlas (game/object_layer.gd): trees, bushes, rocks, crops, tufts, shadows.
// Each object's data rides in its draw colour (the colour itself is NOT applied to the pixels):
//   r = sway phase / TAU, g = amp / 4 (art px of shift at `height` above the foot; 0 = still),
//   b = height / 128, a = (foot y - node y + 32) / 64 (the foot line inside the row node).
// Sway = the same pixel-crisp row shift as sway.gdshader (whole art px, more the higher above the foot).
// Off below 1x zoom (sway_on = 0): sub-pixel shifts would shimmer in the strategy view.

uniform float sway_on = 1.0;
varying float v_up;
varying float v_phase;
varying float v_amp;
varying float v_h;

void vertex() {
	float foot = COLOR.a * 64.0 - 32.0;
	v_up = foot - VERTEX.y;
	v_phase = COLOR.r * 6.2831853;
	v_amp = COLOR.g * 4.0 * sway_on;
	v_h = max(COLOR.b * 128.0, 1.0);
}

void fragment() {
	vec2 uv = UV;
	if (v_amp > 0.01) {
		float spd = v_h < 16.0 ? 2.0 : 1.2;
		float up = max(floor(v_up), 0.0) / v_h;
		float w = sin(TIME * spd + v_phase) + 0.45 * sin(TIME * spd * 2.3 + v_phase * 1.7);
		float shift = floor(v_amp * up * up * w * 0.7 + 0.5);
		uv.x -= shift * TEXTURE_PIXEL_SIZE.x;
	}
	COLOR = texture(TEXTURE, uv);
}
