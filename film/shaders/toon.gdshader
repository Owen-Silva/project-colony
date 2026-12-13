// Film only. Unshaded cel ramp for the procedural ships: 4 palette tones banded by a top-left key light,
// Bayer-dithered band edges (in low-res pixels), panel seams near the camera, and a distant flash that
// re-colours forward-facing faces through the FIRE ramp. Colours are source_color uniforms so the
// palette survives the renderer's linear->sRGB output exactly.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, shadows_disabled, fog_disabled;

uniform vec4 c0 : source_color = vec4(0.17, 0.18, 0.27, 1.0);
uniform vec4 c1 : source_color = vec4(0.33, 0.36, 0.47, 1.0);
uniform vec4 c2 : source_color = vec4(0.55, 0.58, 0.68, 1.0);
uniform vec4 c3 : source_color = vec4(0.79, 0.82, 0.87, 1.0);
uniform bool emissive = false;
uniform vec4 em : source_color = vec4(1.0, 0.79, 0.29, 1.0);
uniform vec3 key_dir = vec3(-0.66, 0.75, 0.06);
uniform float seam_step = 0.0;
uniform vec3 flash_pos = vec3(0.0, 45.0, -900.0);
uniform float flash_amt = 0.0;
uniform vec4 f1 : source_color = vec4(0.83, 0.26, 0.17, 1.0);
uniform vec4 f2 : source_color = vec4(0.95, 0.53, 0.18, 1.0);
uniform vec4 f3 : source_color = vec4(1.0, 0.79, 0.29, 1.0);
uniform vec4 f4 : source_color = vec4(1.0, 0.95, 0.72, 1.0);

varying vec3 wpos;
varying vec3 wnrm;
varying vec3 lpos;

float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	lpos = VERTEX;
}

void fragment() {
	float d = bayer4(FRAGCOORD.xy) - 0.5;
	vec3 col;
	if (emissive) {
		col = em.rgb;
	} else {
		vec3 n = normalize(wnrm);
		float l = dot(n, normalize(key_dir)) + d * 0.16;
		float depth = -VERTEX.z;
		if (seam_step > 0.0 && depth < 55.0) {
			float s = fract(lpos.z / seam_step);
			if (s < 0.06) l -= 0.5;
		}
		col = l > 0.6 ? c3.rgb : (l > 0.18 ? c2.rgb : (l > -0.3 ? c1.rgb : c0.rgb));
		float fl = clamp(dot(n, normalize(flash_pos - wpos)) * 0.55 + 0.45, 0.0, 1.0) * flash_amt + d * 0.14;
		if (fl > 0.8) col = f4.rgb;
		else if (fl > 0.6) col = f3.rgb;
		else if (fl > 0.43) col = f2.rgb;
		else if (fl > 0.3) col = f1.rgb;
	}
	ALBEDO = col;
}
