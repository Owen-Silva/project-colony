shader_type canvas_item;
// Night darkness with soft light holes (campfires, the hero, shelters) and storm rain, as one
// full-screen pass over the world. Positions are viewport pixels (top-left origin), passed in
// from main.gd each frame. Visual only.

uniform float darkness = 0.0;          // 0 = day, 1 = full night
uniform vec4 night_color : source_color = vec4(0.02, 0.03, 0.10, 1.0);
uniform int light_count = 0;
uniform vec4 lights[32];               // xy = viewport px, z = radius px, w = strength 0..1
uniform float rain = 0.0;              // 0..1 storm strength

varying vec2 px;

void vertex() {
	px = VERTEX;                       // the rect sits at the layer origin, so local px = viewport px
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 over(vec4 a, vec4 b) {
	float o = a.a + b.a * (1.0 - a.a);
	if (o <= 0.0001) return vec4(0.0);
	return vec4((a.rgb * a.a + b.rgb * b.a * (1.0 - a.a)) / o, o);
}

void fragment() {
	vec4 col = vec4(0.0);
	if (darkness > 0.001) {
		float light = 0.0;
		for (int i = 0; i < 32; i++) {
			if (i >= light_count) break;
			vec4 L = lights[i];
			float r = L.z * (1.0 + 0.035 * sin(TIME * 9.0 + float(i) * 1.7));
			float f = clamp(1.0 - length(px - L.xy) / r, 0.0, 1.0);
			f = f * f * (3.0 - 2.0 * f);
			light = max(light, f * L.w);
		}
		vec3 c = mix(night_color.rgb, vec3(1.0, 0.55, 0.2), light * 0.6);
		col = vec4(c, max(darkness * 0.82 * (1.0 - light), light * darkness * 0.16));
	}
	if (rain > 0.001) {
		col = over(vec4(0.22, 0.26, 0.34, 0.24 * rain), col);
		vec2 p = px;
		p.x += p.y * 0.35;                                // wind
		float colx = floor(p.x / 7.0);
		float h = hash(vec2(colx, 3.0));
		float y = p.y + TIME * (950.0 + h * 450.0) + h * 997.0;
		float seg = floor(y / 70.0);
		float on = step(0.55, hash(vec2(colx, seg)));
		float streak = on * step(0.8, fract(y / 70.0)) * step(fract(p.x / 7.0), 0.16);
		col = over(vec4(0.78, 0.84, 0.95, streak * 0.5 * rain), col);
	}
	COLOR = col;
}
