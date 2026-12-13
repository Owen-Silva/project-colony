shader_type canvas_item;
// Film-only (Shot B): the game's flat grass decor (tufts, flowers, ground shadows) with the wind sway off and the
// colour darkened, so the pale tufts sit down in the night grass instead of floating over it like clouds. (The
// game's objects shader carries per-object data in the draw colour, so a plain modulate would not reach these.)

uniform vec4 tint = vec4(0.64, 0.64, 0.68, 1.0);

void fragment() {
	COLOR = texture(TEXTURE, UV) * tint;
}
