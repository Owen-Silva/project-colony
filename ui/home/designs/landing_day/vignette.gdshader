shader_type canvas_item;
// Soft morning vignette: plum at the corners, a faint warm wash from the top left (the sun).
uniform vec4 edge_col : source_color = vec4(0.16, 0.09, 0.24, 1.0);
uniform vec4 sun_col : source_color = vec4(1.0, 0.85, 0.55, 1.0);
uniform float edge_amount = 0.34;
uniform float sun_amount = 0.10;

void fragment() {
	vec2 d = (UV - vec2(0.45, 0.55)) * vec2(1.0, 0.85);
	float v = smoothstep(0.32, 0.8, length(d)) * edge_amount;
	float s = (1.0 - smoothstep(0.0, 0.75, length(UV - vec2(0.0, 0.0)))) * sun_amount;
	vec3 col = mix(sun_col.rgb, edge_col.rgb, v / max(v + s, 0.0001));
	COLOR = vec4(col, max(v, s));
}
