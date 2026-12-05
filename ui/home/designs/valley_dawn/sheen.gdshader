shader_type canvas_item;
render_mode blend_add;
// Valley Dawn: the river catching the low sun. TEXTURE = water mask (1 texel per tile, nearest).
// A glitter path runs from the sun (top-left, the art's light direction) across the SCREEN, so as the
// camera drifts the river slides through it: banded warm ripples plus twinkling 1-px sparks (and a few
// 3-px crosses where the path is brightest). Additive, crisp, art-pixel aligned.

uniform sampler2D noise : filter_linear, repeat_enable;
uniform float strength = 1.0;
uniform vec4 sun_col : source_color = vec4(1.0, 0.85, 0.42, 1.0);
uniform vec4 spark_col : source_color = vec4(1.0, 0.97, 0.92, 1.0);
varying vec2 v_wp;

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float spark(vec2 c, float path) {
	float h = hash(c);
	float tw = fract(h * 7.13 + TIME * (0.35 + h * 0.5));
	float on = step(0.9 - path * 0.12, hash(c + 17.0)) * step(tw, 0.22);
	return on;
}

void fragment() {
	float water = step(0.5, texture(TEXTURE, UV).r);
	vec2 p = floor(v_wp);
	// distance from the glitter path: a line from the top-left corner toward the screen centre-right
	vec2 s = SCREEN_UV - vec2(0.0, 0.0);
	vec2 dir = normalize(vec2(1.0, 0.62));
	float across = abs(s.x * dir.y - s.y * dir.x);
	float along = dot(s, dir);
	float path = clamp(1.0 - across / 0.32, 0.0, 1.0) * clamp(1.15 - along * 0.55, 0.0, 1.0);
	path = path * path;
	// ripples: stretched noise drifting downstream, banded into 2 steps
	float r = texture(noise, (p + vec2(TIME * 9.0, TIME * 3.0)) / vec2(70.0, 14.0)).r;
	float rip = floor(clamp((r - 0.45) * 4.0 + path * 1.2, 0.0, 2.0)) / 2.0;
	vec3 col = sun_col.rgb * rip * (0.07 + 0.26 * path);
	// sparks on a 3-px cell grid, plus crosses in the bright path
	vec2 c = floor(p / 3.0);
	vec2 inner = mod(p, 3.0);
	float sp = spark(c, path) * step(abs(inner.x - 1.0) + abs(inner.y - 1.0), path > 0.55 ? 1.0 : 0.0);
	col += spark_col.rgb * sp * (0.35 + 0.65 * path);
	COLOR = vec4(col * strength * water, 1.0);
}
