// Film only. Smooth fade from a flat colour (clean look, film-a6). progress 0 = fully covered, 1 = clear.
shader_type canvas_item;

uniform float progress = 1.0;
uniform vec4 tint = vec4(0.059, 0.051, 0.106, 1.0);

void fragment() {
	COLOR = vec4(tint.rgb, 1.0 - smoothstep(0.0, 1.0, progress));
}
