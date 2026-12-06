shader_type canvas_item;
// Logo glint: a narrow diagonal band of light that sweeps across the bright (gold) pixels once per
// landing (at touchdown). Quantised to art pixels so it stays pixel-art crisp.
uniform float sheen = -1.0;          // 0..1 = sweep position; outside = off
uniform vec2 art_size = vec2(240.0, 80.0);

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec2 a = floor(UV * art_size) / art_size;
	float band = a.x * 0.85 + a.y * 0.4 - (sheen * 1.5 - 0.2);
	float lum = dot(c.rgb, vec3(0.3, 0.59, 0.11));
	float on = step(abs(band), 0.03) * step(0.5, lum) * step(0.5, c.a);
	COLOR = vec4(mix(c.rgb, vec3(1.0, 0.98, 0.88), on * 0.8), c.a);
}
