// Film only. Deep-space backdrop (clean look, film-a6): a faint galactic band computed from the 3D camera's view
// direction (so it turns with the camera), shaded as a smooth gradient through the same five dark palette levels,
// with broad deep-teal clouds off the band and a violet fringe where they meet it. Continuous, per output pixel.
shader_type canvas_item;

uniform vec3 cam_f = vec3(0.0, 0.0, -1.0);
uniform vec3 cam_r = vec3(1.0, 0.0, 0.0);
uniform vec3 cam_u = vec3(0.0, 1.0, 0.0);
uniform float tan_half = 0.364;
uniform vec2 res = vec2(1920.0, 1080.0);
uniform vec3 band_n = vec3(0.45, 1.0, 0.2);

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
	vec2 ndc = UV * 2.0 - 1.0;
	ndc.y = -ndc.y;
	vec3 dir = normalize(cam_f + cam_r * ndc.x * tan_half * res.x / res.y + cam_u * ndc.y * tan_half);
	float b = dot(dir, normalize(band_n));
	float n = fbm(dir * 5.0 + vec3(3.1, 1.7, 0.4));
	float n2 = fbm(dir * 11.0 + vec3(9.0, 2.0, 5.0));
	float band = exp(-b * b / 0.022) * (0.35 + 0.9 * n) * (0.6 + 0.6 * n2);
	float q = (band + n * 0.16 - 0.06) * 4.2;
	// the old stepped levels (#0f0d1b, #171327, #211b36, #2e2949, #3e3e66), now blended smoothly between level centres
	vec3 col = vec3(0.059, 0.051, 0.106);
	col = mix(col, vec3(0.090, 0.075, 0.153), smoothstep(0.35, 1.25, q));
	col = mix(col, vec3(0.129, 0.106, 0.212), smoothstep(1.25, 2.15, q));
	col = mix(col, vec3(0.180, 0.161, 0.286), smoothstep(2.15, 3.0, q));
	col = mix(col, vec3(0.243, 0.243, 0.400), smoothstep(3.0, 3.9, q));
	// broad deep-teal clouds off the band (only where the band is dim), violet where they meet it
	float n3 = fbm(dir * 2.4 + vec3(7.3, 4.1, 2.2));
	float tq = smoothstep(0.44, 0.66, n3) * (0.75 + 0.5 * n2) * 2.6;
	float low = 1.0 - smoothstep(1.0, 1.9, q);
	vec3 teal = mix(vec3(0.055, 0.106, 0.149), vec3(0.071, 0.153, 0.204), smoothstep(1.2, 2.2, tq + q * 0.5));
	col = mix(col, teal, smoothstep(0.5, 1.3, tq) * low * 0.9);
	float fringe = smoothstep(1.3, 2.1, tq) * smoothstep(1.3, 1.9, q) * (1.0 - smoothstep(2.3, 2.9, q));
	col = mix(col, vec3(0.157, 0.110, 0.243), fringe * 0.8);
	COLOR = vec4(col, 1.0);
}
