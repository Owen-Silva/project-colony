// Film only (clean look, film-a6). Shows the supersampled 3D layer at 1080p (the TextureRect samples it with
// linear filtering at each output pixel's centre, which averages the 2x2 texels under it) and inks it:
//  - a smooth INK outline about 2.5 px wide around every silhouette (the coverage dilated over two rings of
//    taps, anti-aliased by the supersampled coverage itself);
//  - a WHITE rim on lit hull edges facing the key light (empty space just above, or weaker, to the left);
//  - while the flash burns (famt > 0), a warm rim on hull edges facing it, hot near the flash and fading with
//    on-screen distance (same falloff as toon.gdshader); pixels the toon shader lit warm keep a hot rim.
// Engine glows, running lights and exhaust trails are drawn as additive light with alpha 0 (glow, beacon and trail
// shaders), so alpha here is hull coverage only: light is never outlined and simply adds over the sky.
// Output is premultiplied. Colours are hardcoded (canvas shaders, like the other film layers).
shader_type canvas_item;
render_mode blend_premul_alpha;

uniform vec2 out_px = vec2(1.0 / 1920.0, 1.0 / 1080.0);   // one output pixel in UV
uniform float ink_r = 2.2;                                  // outline reach, output px
uniform float rim = 0.45;
uniform vec2 fpos = vec2(-4000.0, -4000.0);                 // flash centre, output px
uniform float famt = 0.0;

const vec3 INK = vec3(0.114, 0.090, 0.157);     // #1d1728
const vec3 WHITE = vec3(1.0, 0.973, 0.918);     // #fff8ea
const vec3 FIRE2 = vec3(0.949, 0.525, 0.180);
const vec3 FIRE3 = vec3(1.0, 0.788, 0.290);
const vec3 FIRE4 = vec3(1.0, 0.953, 0.722);

float ta(vec2 uv, vec2 o) { return texture(TEXTURE, uv + o * out_px).a; }

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float A = c.a;
	float k = A;
	if (A < 0.995) {
		for (int i = 0; i < 8; i++) {
			float an = float(i) * 0.7853982 + 0.3926991;
			k = max(k, ta(UV, vec2(cos(an), sin(an)) * ink_r * 0.55));
		}
		for (int i = 0; i < 16; i++) {
			float an = float(i) * 0.3926991;
			k = max(k, ta(UV, vec2(cos(an), sin(an)) * ink_r));
		}
	}
	vec3 col = c.rgb;
	if (A > 0.02) {
		vec3 s = clamp(c.rgb / A, 0.0, 1.0);
		vec3 s2 = s;
		float core = smoothstep(0.55, 0.95, A);
		float lum = dot(s, vec3(0.299, 0.587, 0.114));
		if (core > 0.0 && lum < 0.9 && s.b - s.r < 0.16 && s.r - s.b < 0.3) {
			float up = ta(UV, vec2(0.0, -1.6));
			float lf = ta(UV, vec2(-1.6, 0.0));
			float edge = max(1.0 - up, (1.0 - lf) * 0.6);
			s2 = mix(s2, WHITE, rim * edge * core * smoothstep(0.3, 0.75, lum));
		}
		if (famt > 0.0 && core > 0.0 && s.b - s.r < 0.16) {
			vec2 p = UV / out_px;
			vec2 dv = fpos - p;
			float r = length(dv);
			vec2 dn = normalize(dv / max(r, 1.0) + vec2(0.0, -0.5));
			float e = (1.0 - ta(UV, dn * 1.8)) * core;
			if (e > 0.01) {
				float att = mix(1.0, 0.05, smoothstep(300.0, 1520.0, r));
				bool warm = s.r > 0.85 && s.g > 0.55 && (s.r - s.b > 0.35 || (s.g > 0.9 && s.b < 0.8));
				if (warm) att = max(att, 0.8);
				float rs = famt * att * e;
				s2 = mix(s2, mix(s2, FIRE2, 0.55), smoothstep(0.06, 0.14, rs));
				s2 = mix(s2, FIRE3, smoothstep(0.28, 0.36, rs));
				s2 = mix(s2, FIRE4, smoothstep(0.56, 0.64, rs));
			}
		}
		col += (s2 - s) * A;
	}
	COLOR = vec4(col + INK * k * (1.0 - A), A + k * (1.0 - A));
}
