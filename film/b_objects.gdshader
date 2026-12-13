shader_type canvas_item;
// Film-only (Shot B): a copy of game/art/objects.gdshader (the y-sorted world objects: trees, bushes, rocks, crops,
// tufts) with one change: the grass tufts are darkened by tuft_tint, so the pale blue clumps sit down in the night
// grass instead of floating over it. Tufts are the only objects that sway with a height under 16 px (tufts 10,
// bushes 24, crops 30, trees 80; still objects carry amp 0), read from the raw draw colour so it holds at any zoom.
// Everything else is the game's shader unchanged (same uniform names, so the game's own parameter feeds still apply).
// Each object's data rides in its draw colour (the colour itself is NOT applied to the pixels):
//   r = sway phase / TAU, g = amp / 4 (art px of shift at `height` above the foot; 0 = still),
//   b = height / 128, a = (foot y - node y + 32) / 64 (the foot line inside the row node).

uniform float sway_on = 1.0;
uniform vec4 fade_pts[6];
uniform int fade_n = 0;
uniform vec4 fade_bounds = vec4(0.0);
uniform vec4 tuft_tint = vec4(0.62, 0.62, 0.66, 1.0);
varying float v_up;
varying vec2 v_world;
varying float v_foot_world;
varying float v_phase;
varying float v_amp;
varying float v_h;
varying float v_tuft;

void vertex() {
	float foot = COLOR.a * 64.0 - 32.0;
	v_up = foot - VERTEX.y;
	v_phase = COLOR.r * 6.2831853;
	v_amp = COLOR.g * 4.0 * sway_on;
	v_h = max(COLOR.b * 128.0, 1.0);
	v_tuft = (COLOR.g > 0.01 && COLOR.b * 128.0 < 16.0) ? 1.0 : 0.0;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	v_foot_world = (MODEL_MATRIX * vec4(VERTEX.x, foot, 0.0, 1.0)).y;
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
	if (v_tuft > 0.5) {
		COLOR.rgb *= tuft_tint.rgb;
	}
	if (fade_n > 0 && v_h >= 60.0 && v_up > 18.0 && v_world.x >= fade_bounds.x && v_world.y >= fade_bounds.y
			&& v_world.x < fade_bounds.z && v_world.y < fade_bounds.w) {
		vec2 px = floor(v_world) + 0.5;
		float fade = 1.0;
		for (int i = 0; i < fade_n; i++) {
			vec2 c = fade_pts[i].xy;
			if (c.y < v_foot_world - 2.0 && c.y > v_foot_world - 96.0) {
				float r = length((px - (c - vec2(0.0, 13.0))) / vec2(17.0, 21.0));
				fade = min(fade, mix(0.32, 1.0, clamp((r - 0.6) / 0.4, 0.0, 1.0)));
			}
		}
		COLOR.a *= floor(fade * 4.0 + 0.5) / 4.0;
	}
}
