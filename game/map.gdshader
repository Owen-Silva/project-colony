shader_type canvas_item;
// Map view terrain: the texture holds terrain ids (R8, one texel per tile); the palette maps
// each id to a colour. 255 = not explored yet.
uniform sampler2D palette : filter_nearest;

void fragment() {
	float id = texture(TEXTURE, UV).r * 255.0;
	COLOR = texture(palette, vec2((id + 0.5) / 256.0, 0.5));
}
