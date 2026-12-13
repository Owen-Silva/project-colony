// Film only. Deep-space backdrop in low-res pixels: a faint dithered galactic band computed from the
// 3D camera's view direction (so it turns with the camera), stepped into a few dark palette levels.
shader_type canvas_item;

uniform vec3 cam_f = vec3(0.0, 0.0, -1.0);
uniform vec3 cam_r = vec3(1.0, 0.0, 0.0);
uniform vec3 cam_u = vec3(0.0, 1.0, 0.0);
uniform float tan_half = 0.364;
uniform vec2 lowres = vec2(640.0, 360.0);
uniform vec3 band_n = vec3(0.45, 1.0, 0.2);

float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float fbm(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p *= 2.03; a *= 0.5; }
	return v;
}

void fragment() {
	vec2 lp = floor(UV * lowres);
	vec2 ndc = (lp + 0.5) / lowres * 2.0 - 1.0;
	ndc.y = -ndc.y;
	vec3 dir = normalize(cam_f + cam_r * ndc.x * tan_half * lowres.x / lowres.y + cam_u * ndc.y * tan_half);
	float b = dot(dir, normalize(band_n));
	float n = fbm(dir * 5.0 + vec3(3.1, 1.7, 0.4));
	float n2 = fbm(dir * 11.0 + vec3(9.0, 2.0, 5.0));
	float band = exp(-b * b / 0.022) * (0.35 + 0.9 * n) * (0.6 + 0.6 * n2);
	float v = band + n * 0.16 - 0.06;
	float dth = bayer4(lp) - 0.5;
	float q = v * 4.2 + dth * 0.9;
	int lv = q > 3.4 ? 4 : (q > 2.6 ? 3 : (q > 1.7 ? 2 : (q > 0.8 ? 1 : 0)));
	// second, softer layer (pass 3): broad deep-teal clouds off the band, lifting the darkest levels one notch
	// toward teal and a violet fringe where they meet the band; dithered edges, kept subtle
	float n3 = fbm(dir * 2.4 + vec3(7.3, 4.1, 2.2));
	float tv = smoothstep(0.44, 0.66, n3) * (0.75 + 0.5 * n2);
	float tq = tv * 2.6 + dth * 0.9;
	int tl = tq > 1.8 ? 2 : (tq > 0.9 ? 1 : 0);
	vec3 col = vec3(0.059, 0.051, 0.106);                      // #0f0d1b
	if (lv == 1) col = vec3(0.090, 0.075, 0.153);                // #171327
	if (lv == 2) col = vec3(0.129, 0.106, 0.212);                // #211b36
	if (lv == 3) col = vec3(0.180, 0.161, 0.286);                // #2e2949
	if (lv == 4) col = vec3(0.243, 0.243, 0.400);                // #3e3e66
	if (tl > 0 && lv <= 1) {
		col = tl + lv >= 2 ? vec3(0.071, 0.153, 0.204) : vec3(0.055, 0.106, 0.149);   // #122734 / #0e1b26
	} else if (tl > 1 && lv == 2) {
		col = vec3(0.157, 0.110, 0.243);                         // #281c3e violet fringe
	}
	COLOR = vec4(col, 1.0);
}
