// Film only. Unshaded cel shading for the procedural ships (clean 1080p look, film-a6): 4 palette tones banded by
// a top-left key light (the meshes are flat-shaded, so each face takes one clean tone), thin anti-aliased panel
// lines and a soft per-plate tone shift on the hulls, and the flash LIGHTING the hulls: faces turned toward it move
// onto a warm ramp (f0..f4, per material) with soft band edges, falling off with on-screen distance from the
// flash. No dither anywhere. Colours are source_color uniforms so the palette survives the renderer's
// linear->sRGB output exactly. The 3D layer is rendered supersampled, so sizes below are converted from texels.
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
// hull plating: plate size in local units (0 = off). Two-axis panel lines (about 1 output px, fading in once a
// plate is ~6 px on screen) and a hashed per-plate tone shift (darker / rare lighter plates, once >= ~3 px).
uniform float plate = 0.0;
uniform float plate_var = 0.0;
uniform vec3 flash_pos = vec3(0.0, 45.0, -900.0);
uniform float flash_amt = 0.0;
uniform vec4 f0 : source_color = vec4(0.478, 0.122, 0.165, 1.0);
uniform vec4 f1 : source_color = vec4(0.83, 0.26, 0.17, 1.0);
uniform vec4 f2 : source_color = vec4(0.95, 0.53, 0.18, 1.0);
uniform vec4 f3 : source_color = vec4(1.0, 0.79, 0.29, 1.0);
uniform vec4 f4 : source_color = vec4(1.0, 0.95, 0.72, 1.0);
// flash light: the flash burns far BEHIND the fleet (screen right, where the engines point), so a true 3D
// direction would sit behind the camera. The light is built in view space instead: from each pixel toward the
// flash's spot on screen (lifted a little), plus flash_face toward the camera, so sterns and top decks catch it
// and the bows and port sides keep their key light. Falloff by on-screen distance from the flash, in 960-wide
// layout px (fall0..fall1); flash_floor keeps a near ship (ours) lit.
uniform float flash_face = 0.53;
uniform float flash_floor = 0.0;
uniform float fall0 = 150.0;
uniform float fall1 = 760.0;
// distance haze: hulls blend toward the nebula colour with depth (lower contrast, dimmer far away)
uniform vec4 haze_col : source_color = vec4(0.18, 0.161, 0.286, 1.0);
uniform float haze_d = 1100.0;
uniform float haze_start = 40.0;

varying vec3 wpos;
varying vec3 wnrm;
varying vec3 lpos;
varying vec3 lnrm;

float hash2(vec2 c) { return fract(sin(dot(c, vec2(12.9898, 78.233))) * 43758.5453); }
vec3 tone(int i) { return i >= 3 ? c3.rgb : (i == 2 ? c2.rgb : (i == 1 ? c1.rgb : c0.rgb)); }
vec3 fire(int i) { return i >= 4 ? f4.rgb : (i == 3 ? f3.rgb : (i == 2 ? f2.rgb : (i == 1 ? f1.rgb : f0.rgb))); }

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	lpos = VERTEX;
	lnrm = NORMAL;
}

void fragment() {
	vec3 col;
	float fl_haze = 1.0;
	// texels per output px (the frame is 1080 tall) and per 960-wide layout px
	float kout = VIEWPORT_SIZE.y / 1080.0;
	float k960 = VIEWPORT_SIZE.y / 540.0;
	if (emissive) {
		col = em.rgb;
	} else {
		vec3 n = normalize(wnrm);
		float l = dot(n, normalize(key_dir));
		int b = l > 0.6 ? 3 : (l > 0.18 ? 2 : (l > -0.3 ? 1 : 0));
		col = tone(b);
		// plating, as a multiplier so it also carries onto the flash ramp below
		float pm = 1.0;
		float lift = 0.0;
		float depth = -VERTEX.z;
		if (seam_step > 0.0 && depth < 55.0) {
			float s = fract(lpos.z / seam_step);
			float fs = fwidth(lpos.z / seam_step);
			pm *= mix(1.0, 0.62, 1.0 - smoothstep(0.06 - fs, 0.06 + fs, s));
		}
		if (plate > 0.0) {
			vec3 an = abs(normalize(lnrm));
			vec2 q;
			float ax = 0.0;
			if (an.x >= an.y && an.x >= an.z) { q = lpos.zy; ax = 1.0; }
			else if (an.y >= an.z) { q = lpos.zx; ax = 2.0; }
			else { q = lpos.xy; ax = 3.0; }
			q = q / vec2(plate, plate * 0.62);
			vec2 fw = max(fwidth(q), vec2(1e-5));
			float cpx = 1.0 / max(fw.x, fw.y) / kout;        // plate size in output px
			vec2 cell = floor(q);
			if (plate_var > 0.0) {
				float h = hash2(cell + vec2(ax * 17.0, ax * 31.0));
				float vis = smoothstep(2.5, 5.0, cpx);
				if (h < plate_var) pm *= mix(1.0, 0.8, vis);
				else if (h > 1.0 - plate_var * 0.3) lift = 0.35 * vis;
			}
			// panel lines: ~1 output px wide, anti-aliased (distance to the nearest plate edge, in texels)
			vec2 fq = fract(q);
			vec2 dt = min(fq, 1.0 - fq) / fw;
			float dl = min(dt.x, dt.y);
			float line = (1.0 - smoothstep(0.5 * kout - 0.6, 0.5 * kout + 0.6, dl)) * smoothstep(5.0, 9.0, cpx);
			pm *= mix(1.0, 0.64, line);
		}
		col = mix(col, tone(min(b + 1, 3)), lift);
		if (flash_amt > 0.0) {
			// a light, not a tint: cel-lit by direction, scaled by on-screen distance from the flash. Faces turned
			// away are left exactly as the key lit them. Band edges are softened over about one pixel.
			vec3 fv = (VIEW_MATRIX * vec4(flash_pos, 1.0)).xyz;
			vec2 sd = fv.xy / -fv.z - VERTEX.xy / -VERTEX.z;   // on-screen offset to the flash, view axes (x right, y up)
			vec3 lv = normalize(vec3(normalize(sd / max(length(sd), 1e-4) + vec2(0.0, 0.45)), flash_face));
			vec3 lf = normalize((INV_VIEW_MATRIX * vec4(lv, 0.0)).xyz);
			float lit = smoothstep(0.0, 0.85, dot(n, lf));
			vec4 fc = PROJECTION_MATRIX * vec4(fv, 1.0);
			vec4 pc = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
			float r = length((fc.xy / fc.w - pc.xy / pc.w) * 0.5 * VIEWPORT_SIZE) / k960;
			float att = mix(1.0, 0.05, smoothstep(fall0, fall1, r));
			att = max(att, flash_floor * mix(1.0, 0.55, smoothstep(380.0, 900.0, r)));
			float e = lit * att * flash_amt;
			float w = fwidth(e) * 0.75 + 0.012;
			col = mix(col, mix(col, fire(b), 0.45), smoothstep(0.14 - w, 0.14 + w, e));
			col = mix(col, fire(b), smoothstep(0.36 - w, 0.36 + w, e));
			col = mix(col, fire(b + 1), smoothstep(0.62 - w, 0.62 + w, e));
			fl_haze = 1.0 - 0.45 * min(e, 1.0) * smoothstep(0.1, 0.18, e);
		}
		col *= pm;
	}
	float hz = clamp(1.0 - exp(-max(-VERTEX.z - haze_start, 0.0) / haze_d), 0.0, 0.8) * fl_haze;
	col = mix(col, haze_col.rgb, emissive ? hz * 0.55 : hz);
	ALBEDO = col;
}
