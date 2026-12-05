shader_type canvas_item;
// Draws one chunk from a 32x32 R8 texture of tile ids (TEXTURE) and the tile atlas.
// One shared material for every chunk: no per-tile nodes, no per-tile draw calls.

uniform sampler2D atlas : filter_nearest;
const int CHUNK = 32;
const int TILE = 16;
const int COLS = 8;

void fragment() {
	vec2 tc = UV * float(CHUNK);
	ivec2 t = clamp(ivec2(floor(tc)), ivec2(0), ivec2(CHUNK - 1));
	int id = int(texelFetch(TEXTURE, t, 0).r * 255.0 + 0.5);
	ivec2 px = clamp(ivec2(floor(fract(tc) * float(TILE))), ivec2(0), ivec2(TILE - 1));
	COLOR = texelFetch(atlas, ivec2((id % COLS) * TILE + px.x, (id / COLS) * TILE + px.y), 0);
}
