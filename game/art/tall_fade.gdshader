shader_type canvas_item;
// LV-E (v0.2.4 building levels): the see-through fade of a tall building (game/tall_fade.gd, research section 6).
// Only a tall sprite with something behind it carries this material (STEPS shared materials, one per fade amount,
// so a fading tower costs one material swap, no per-instance data). Inside a pixel-stepped oval around each fade
// point that stands BEHIND the tower (its foot higher on screen than the tower's foot), the tower's fill drops to
// 30 % and its INK outline to 55 %, so the silhouette still reads. Everything outside the ovals is untouched.
// pts[i] = (centre x, foot y, radius x, radius y) in canvas px; the oval's centre is (x, foot y - radius y).

uniform float amount = 1.0;                       // 0..1, quantised by the material (1/4, 2/4, 3/4, 1)
uniform vec4 pts[16];
uniform int n = 0;
uniform vec3 ink = vec3(0.1137, 0.0902, 0.1569);  // palette.gd INK (#1d1728)
varying vec2 v_world;
varying float v_foot;
varying vec4 v_mod;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	v_foot = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).y;   // the sprite node sits on its foot (offset = -origin)
	v_mod = COLOR;   // the modulate alone: fragment COLOR may already carry the texture, so never multiply it twice
}

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec2 px = floor(v_world * 0.5) * 2.0 + 1.0;   // 2-px steps: the oval edge reads as pixel art, never a smear
	float inside = 0.0;
	for (int i = 0; i < n; i++) {
		vec4 p = pts[i];
		if (p.y < v_foot - 1.0) {
			vec2 d = (px - vec2(p.x, p.y - p.w)) / max(p.zw, vec2(1.0));
			if (dot(d, d) <= 1.0) {
				inside = 1.0;
				break;
			}
		}
	}
	float keep = distance(c.rgb, ink) < 0.03 ? 0.55 : 0.30;
	COLOR = c * v_mod;
	COLOR.a *= mix(1.0, keep, inside * amount);
}
