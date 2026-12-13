// Film only (clean look, film-a6). Adds the light-only view (shot_a.gd fxvp: engine glows, exhaust trails and
// running lights over black hull holdouts and a black backdrop) over the inked hulls. The TextureRect samples the
// supersampled view with linear filtering at each output pixel's centre (the 2x2 average); a mild bloom from two
// rings of taps lets the engines bleed a little light into the hulls and space around them. Nothing is outlined.
shader_type canvas_item;
render_mode blend_add;

uniform vec2 out_px = vec2(0.000520833, 0.000925926);   // one output pixel in UV (set by shot_a.gd)
uniform float bloom = 0.32;

void fragment() {
	vec3 c = textureLod(TEXTURE, UV, 0.0).rgb;
	vec3 b = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		float an = float(i) * 0.7853982;
		b += textureLod(TEXTURE, UV + vec2(cos(an), sin(an)) * 2.5 * out_px, 0.0).rgb * 0.6;
	}
	for (int i = 0; i < 12; i++) {
		float an = float(i) * 0.5235988 + 0.2617994;
		b += textureLod(TEXTURE, UV + vec2(cos(an), sin(an)) * 5.0 * out_px, 0.0).rgb * 0.4;
	}
	b /= 8.0 * 0.6 + 12.0 * 0.4;
	COLOR = vec4(c + b * bloom, 1.0);
}
