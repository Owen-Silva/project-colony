shader_type canvas_item;
render_mode unshaded;
// Night Camp firelight. Every lit sprite shares one material per canvas (world / signpost).
// Night: darker, bluer, less saturated. Near the fire (and the signpost lantern) the colours come
// back warm, in 4 crisp bands with an ordered dither on each band edge (pixel-art light rings, not a
// soft gradient). Silhouette edges that face a light get a warm rim: the first pixel inside the ink
// outline brightens and the ink itself warms (light wrapping round faces, trunks and the post).
// Positions are in this canvas's own px; `px` = how many canvas px make one art pixel.

uniform vec2 fire_pos = vec2(200.0, 130.0);
uniform float fire_r = 120.0;
uniform float fire_k = 1.0;            // strength incl. flicker (driven by design.gd, loop-periodic)
uniform vec2 lamp_pos = vec2(-999.0);
uniform float lamp_r = 40.0;
uniform float lamp_k = 0.0;
uniform float px = 1.0;
uniform vec4 ambient : source_color = vec4(0.36, 0.40, 0.66, 1.0);
uniform vec4 warm : source_color = vec4(1.0, 0.71, 0.35, 1.0);
uniform vec4 rim_col : source_color = vec4(1.0, 0.79, 0.29, 1.0);
uniform float max_light = 1.25;         // the signpost caps at 1 (no warm bloom on the board)
uniform float floor_light = 0.0;       // minimum light (the signpost stays readable)
uniform vec4 ink_rim : source_color = vec4(0.48, 0.12, 0.16, 1.0);   // P.FIRE[0]

varying vec2 v_world;
varying vec2 v_fdir;
varying vec2 v_ldir;

const float BAYER[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
	mat4 inv = inverse(MODEL_MATRIX);
	v_fdir = (inv * vec4(fire_pos, 0.0, 1.0)).xy - VERTEX;
	v_ldir = (inv * vec4(lamp_pos, 0.0, 1.0)).xy - VERTEX;
}

float falloff(vec2 p, vec2 c, float r) {
	float d = clamp(1.0 - length(p - c) / r, 0.0, 1.0);
	return d * (0.55 + 0.45 * d);
}

float lum(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}

void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	vec2 cell = floor(v_world / px);
	vec2 p = (cell + 0.5) * px;
	int bi = int(mod(cell.x, 4.0)) + int(mod(cell.y, 4.0)) * 4;
	float dith = (BAYER[bi] + 0.5) / 16.0;
	float lf = falloff(p, fire_pos, fire_r) * fire_k;
	float ll = falloff(p, lamp_pos, lamp_r) * lamp_k;
	float l = max(clamp(lf + ll, 0.0, max_light), floor_light);
	// 4 flat bands; only a thin strip at the top of each band is dithered into the next one
	float f = l * 4.0;
	float b = floor(f);
	float q = (b + ((f - b) > 0.8 + 0.18 * dith ? 1.0 : 0.0)) / 4.0;
	q = clamp(q, 0.0, max_light);
	float y = lum(c.rgb);
	vec3 night = mix(vec3(y), c.rgb, 0.6) * ambient.rgb;
	vec3 lit = c.rgb * mix(vec3(1.0), warm.rgb * 1.22, 0.5);
	vec3 col = mix(night, lit, min(q, 1.0)) + warm.rgb * max(q - 1.0, 0.0) * 0.6;
	// rim toward the brighter light
	vec2 dir = (lf >= ll) ? v_fdir : v_ldir;
	float strong = max(lf, ll);
	if (strong > 0.05 && c.a > 0.5 && length(dir) > 0.5) {
		vec2 st = round(normalize(dir) * 1.3);
		vec4 n1 = texture(TEXTURE, UV + st * TEXTURE_PIXEL_SIZE);
		vec4 n2 = texture(TEXTURE, UV + st * 2.0 * TEXTURE_PIXEL_SIZE);
		float rk = smoothstep(0.05, 0.45, strong);
		if (y > 0.13 && n1.a > 0.5 && lum(n1.rgb) < 0.13 && n2.a < 0.5) {
			col = mix(col, rim_col.rgb * (0.65 + 0.5 * c.rgb), 0.6 * rk);
		} else if (y <= 0.13 && n1.a < 0.5) {
			col = mix(col, ink_rim.rgb, 0.55 * rk);
		}
	}
	COLOR = vec4(col, c.a);
}
