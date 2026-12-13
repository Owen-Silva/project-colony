shader_type canvas_item;
// Film-only (Shot B): moonlight over the game's night grade. The grade multiplies the night by one flat blue; this
// pass reads the graded screen and lifts it with a cool silver that grows with brightness (so moonlit tops, rims and
// pale grass catch it while the shadows stay deep), stronger towards the moon up at the top left. Pixels already
// lit warm by lamps, windows and the lantern are left alone, so the warm pools read against the cool night.
// Before the lift, the dark ground is cleaned: an edge-keeping average over whole art pixels (a small bilateral
// filter) melts the grass texture's speckle into clean flat tones while outlines, rims and lit pixels stay crisp.

uniform sampler2D screen : hint_screen_texture, filter_nearest;
uniform float amount = 1.0;
uniform vec4 moon : source_color = vec4(0.70, 0.80, 1.0, 1.0);
uniform float px = 3.0;   // screen px per art px (the zoom): the clean-up samples whole art pixels, so blocks stay blocks

float lum(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void fragment() {
	vec3 c = texture(screen, SCREEN_UV).rgb;
	float lc = lum(c);
	float warm = smoothstep(0.03, 0.16, c.r - c.b);
	// edge-keeping average: neighbours whose brightness is close to this pixel's count, edges don't
	vec2 u = vec2(px) * SCREEN_PIXEL_SIZE;
	vec3 acc = c;
	float wsum = 1.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			if (i == 0 && j == 0) {
				continue;
			}
			vec3 s = texture(screen, SCREEN_UV + vec2(float(i), float(j)) * u).rgb;
			float w = 1.0 - smoothstep(0.035, 0.075, abs(lum(s) - lc));
			acc += s * w;
			wsum += w;
		}
	}
	vec2 o2[4] = vec2[](vec2(2.0, 0.0), vec2(-2.0, 0.0), vec2(0.0, 2.0), vec2(0.0, -2.0));
	for (int k = 0; k < 4; k++) {
		vec3 s = texture(screen, SCREEN_UV + o2[k] * u).rgb;
		float w = 0.7 * (1.0 - smoothstep(0.035, 0.075, abs(lum(s) - lc)));
		acc += s * w;
		wsum += w;
	}
	vec3 a = acc / wsum;
	float calm = 0.9 * (1.0 - smoothstep(0.16, 0.26, lc)) * (1.0 - warm);
	c = mix(c, a, calm * amount);
	float l = lum(c);
	vec2 d = (SCREEN_UV - vec2(0.08, -0.20)) * vec2(1.0, 0.75);
	float fall = clamp(1.30 - 0.95 * length(d), 0.30, 1.0);
	vec3 lift = moon.rgb * (0.25 * l + 0.90 * l * l) * fall;
	vec3 haze = moon.rgb * 0.010 * fall * fall;
	vec3 o = c + (lift + haze) * (1.0 - warm) * amount;
	// the deepest shadows a touch deeper and cooler
	float sh = (1.0 - smoothstep(0.02, 0.10, l)) * amount;
	o = mix(o, o * vec3(0.86, 0.86, 1.0), sh * 0.5);
	COLOR = vec4(o, 1.0);
}
