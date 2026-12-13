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
// hull plating (v2): plate size in local units (0 = off). Two-axis panel lines (1 low-res px, only once a plate
// is >= 6 px on screen) and a hashed per-plate tone shift (darker / rare lighter plates, only once >= 3 px).
uniform float plate = 0.0;
uniform float plate_var = 0.0;
uniform vec3 flash_pos = vec3(0.0, 45.0, -900.0);
uniform float flash_amt = 0.0;
uniform vec4 f0 : source_color = vec4(0.478, 0.122, 0.165, 1.0);
uniform vec4 f1 : source_color = vec4(0.83, 0.26, 0.17, 1.0);
uniform vec4 f2 : source_color = vec4(0.95, 0.53, 0.18, 1.0);
uniform vec4 f3 : source_color = vec4(1.0, 0.79, 0.29, 1.0);
uniform vec4 f4 : source_color = vec4(1.0, 0.95, 0.72, 1.0);
// distance haze (pass 3): hulls blend toward the nebula colour with depth (lower contrast, dimmer far away)
uniform vec4 haze_col : source_color = vec4(0.18, 0.161, 0.286, 1.0);
uniform float haze_d = 1100.0;
uniform float haze_start = 40.0;

varying vec3 wpos;
varying vec3 wnrm;
varying vec3 lpos;
varying vec3 lnrm;

float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }
float hash2(vec2 c) { return fract(sin(dot(c, vec2(12.9898, 78.233))) * 43758.5453); }

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	lpos = VERTEX;
	lnrm = NORMAL;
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
		int b = l > 0.6 ? 3 : (l > 0.18 ? 2 : (l > -0.3 ? 1 : 0));
		if (plate > 0.0) {
			vec3 an = abs(normalize(lnrm));
			vec2 q;
			float ax = 0.0;
			if (an.x >= an.y && an.x >= an.z) { q = lpos.zy; ax = 1.0; }
			else if (an.y >= an.z) { q = lpos.zx; ax = 2.0; }
			else { q = lpos.xy; ax = 3.0; }
			q = q / vec2(plate, plate * 0.62);
			vec2 fw = fwidth(q);
			float cpx = 1.0 / max(max(fw.x, fw.y), 1e-5);
			vec2 cell = floor(q);
			if (cpx > 3.0 && plate_var > 0.0) {
				float h = hash2(cell + vec2(ax * 17.0, ax * 31.0));
				if (h < plate_var) b -= 1;
				else if (h > 1.0 - plate_var * 0.3) b += 1;
			}
			if (cpx > 6.0) {
				vec2 fq = fract(q);
				if (fq.x < fw.x || fq.y < fw.y) b -= 1;
			}
			b = clamp(b, 0, 3);
		}
		col = b == 3 ? c3.rgb : (b == 2 ? c2.rgb : (b == 1 ? c1.rgb : c0.rgb));
		if (flash_amt > 0.0) {
			// the flash keeps the cel bands but moves them onto the FIRE ramp: faces toward it one step
			// brighter, side faces on the same step, faces away one METAL step darker (silhouette)
			float fl = (dot(n, normalize(flash_pos - wpos)) * 0.5 + 0.5) * flash_amt + d * 0.14;
			int fb = -1;
			if (fl > 0.74) fb = b + 1;
			else if (fl > 0.42) fb = b;
			if (fb >= 0) {
				col = fb >= 4 ? f4.rgb : (fb == 3 ? f3.rgb : (fb == 2 ? f2.rgb : (fb == 1 ? f1.rgb : f0.rgb)));
			} else if (flash_amt > 0.5 && b > 0) {
				col = b == 3 ? c2.rgb : (b == 2 ? c1.rgb : c0.rgb);
			}
		}
	}
	float hz = clamp(1.0 - exp(-max(-VERTEX.z - haze_start, 0.0) / haze_d), 0.0, 0.8);
	col = mix(col, haze_col.rgb, emissive ? hz * 0.55 : hz);
	ALBEDO = col;
}
