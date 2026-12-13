shader_type canvas_item;
// Film-only (Shot B): moonlight over the game's night grade. The grade multiplies the night by one flat blue; this
// pass reads the graded screen and lifts it with a cool silver that grows with brightness (so moonlit tops, rims and
// pale grass catch it while the shadows stay deep), stronger towards the moon up at the top left. Pixels already
// lit warm by lamps, windows and the lantern are left alone, so the warm pools read against the cool night.

uniform sampler2D screen : hint_screen_texture, filter_nearest;
uniform float amount = 1.0;
uniform vec4 moon : source_color = vec4(0.70, 0.80, 1.0, 1.0);

void fragment() {
	vec3 c = texture(screen, SCREEN_UV).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	float warm = smoothstep(0.03, 0.16, c.r - c.b);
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
