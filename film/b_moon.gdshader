shader_type canvas_item;
// Film-only (Shot B): moonlight over the game's night grade. The grade multiplies the night by one flat blue; this
// pass reads the graded screen and lifts it with a cool silver that grows with brightness (so moonlit tops, rims and
// pale grass catch it while the shadows stay deep), stronger towards the moon up at the top left. Pixels already
// lit warm by lamps, windows and the lantern are left alone, so the warm pools read against the cool night.

uniform sampler2D screen : hint_screen_texture, filter_nearest;
uniform float amount = 1.0;
uniform vec4 moon : source_color = vec4(0.70, 0.80, 1.0, 1.0);
uniform float px = 3.0;   // screen px per art px (the zoom): the speckle calm-down samples whole art pixels

float lum(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void fragment() {
	vec3 c = texture(screen, SCREEN_UV).rgb;
	float warm = smoothstep(0.03, 0.16, c.r - c.b);
	// Calm the ground speckle: on dark, low-contrast ground an art pixel is pulled most of the way to the mean of its four
	// neighbours (whole art pixels away, so blocks stay blocks, nothing blurs). Edges, lit and warm pixels are kept.
	vec2 o1 = vec2(px, 0.0) * SCREEN_PIXEL_SIZE;
	vec2 o2 = vec2(0.0, px) * SCREEN_PIXEL_SIZE;
	vec3 a = 0.25 * (texture(screen, SCREEN_UV + o1).rgb + texture(screen, SCREEN_UV - o1).rgb
		+ texture(screen, SCREEN_UV + o2).rgb + texture(screen, SCREEN_UV - o2).rgb);
	float lc = lum(c);
	float calm = 0.6 * (1.0 - smoothstep(0.04, 0.09, abs(lc - lum(a)))) * (1.0 - smoothstep(0.14, 0.24, lc)) * (1.0 - warm);
	c = mix(c, a, calm * amount);
	float l = lum(c);
	vec2 d = (SCREEN_UV - vec2(0.08, -0.20)) * vec2(1.0, 0.75);
	float fall = clamp(1.30 - 0.95 * length(d), 0.30, 1.0);
	vec3 lift = moon.rgb * (0.25 * l + 0.90 * l * l) * fall;
	vec3 haze = moon.rgb * 0.018 * fall * fall;
	vec3 o = c + (lift + haze) * (1.0 - warm) * amount;
	// the deepest shadows a touch deeper and cooler
	float sh = (1.0 - smoothstep(0.02, 0.10, l)) * amount;
	o = mix(o, o * vec3(0.86, 0.86, 1.0), sh * 0.5);
	COLOR = vec4(o, 1.0);
}
