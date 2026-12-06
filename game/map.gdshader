shader_type canvas_item;
// Map view + minimap (game/map_view.gd, game/minimap.gd). One shader, two passes:
// mode 0 = terrain: TEXTURE holds terrain ids (R8, one texel per tile); the palette maps each id to a
//          colour (255 = never blitted = transparent, so the fog backdrop shows through).
// mode 1 = fog: TEXTURE is a region's fog image (RG8, one texel per 4x4-tile vision cell plus a 1-cell
//          apron, sampled LINEAR so cell edges come out smooth): R = explored, G = live. Unexplored land
//          is parchment (mottled, grain, faint graticule every 256 tiles) with a dithered burnt edge and an
//          ink line where it meets the explored land; remembered land is washed toward the paper (faded
//          ink: lighter, less saturated, still readable); live land is untouched (alpha 0).
//          Everything is anchored to the world (origin + VERTEX / ppt), in blocks of `px` screen pixels,
//          so the fog doesn't swim when the map pans.
uniform int mode = 0;
uniform sampler2D palette : filter_nearest;
uniform vec2 origin = vec2(0.0);     // world tile at the item's local (0, 0)
uniform float ppt = 1.0;             // screen px per tile
uniform float px = 1.0;              // dither block size (screen px)
uniform float world_w = 20480.0;     // tiles: noise lattices are periodic across the east-west wrap
uniform vec4 paper : source_color = vec4(0.925, 0.851, 0.675, 1.0);       // PARCHMENT[2]
uniform vec4 paper_dark : source_color = vec4(0.827, 0.722, 0.522, 1.0);  // PARCHMENT[1]
uniform vec4 paper_burn : source_color = vec4(0.663, 0.541, 0.384, 1.0);  // PARCHMENT[0]
uniform vec4 ink : source_color = vec4(0.227, 0.173, 0.267, 1.0);         // INK_SOFT
uniform float uv_per_tile = 0.003787879;  // (64 / 66) / 256
uniform vec4 faded : source_color = vec4(0.851, 0.788, 0.651, 0.46);      // remembered wash (rgb, strength)

varying vec2 wpos;

void vertex() {
	wpos = origin + VERTEX / ppt;
}

uint hash2(uvec2 p) {
	uint h = p.x * 1664525u + p.y * 1013904223u + 374761393u;
	h = (h ^ (h >> 15u)) * 2246822519u;
	h = (h ^ (h >> 13u)) * 3266489917u;
	return h ^ (h >> 16u);
}

float hashf(ivec2 p) {
	return float(hash2(uvec2(p)) & 65535u) / 65535.0;
}

// Value noise on a lattice of `cell` tiles, periodic over the world's width.
float vnoise(vec2 w, float cell) {
	vec2 x = w / cell;
	float per = floor(world_w / cell + 0.5);
	vec2 i = floor(x);
	vec2 f = x - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	int x0 = int(mod(i.x, per));
	int x1 = int(mod(i.x + 1.0, per));
	int y0 = int(i.y);
	float a = hashf(ivec2(x0, y0));
	float b = hashf(ivec2(x1, y0));
	float c = hashf(ivec2(x0, y0 + 1));
	float d = hashf(ivec2(x1, y0 + 1));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// 4x4 ordered dither threshold in (0, 1).
float bayer4(ivec2 p) {
	int x = p.x & 3;
	int y = p.y & 3;
	int lo = 2 * ((x & 1) ^ (y & 1)) + (y & 1);
	int hi = 2 * (((x >> 1) & 1) ^ ((y >> 1) & 1)) + ((y >> 1) & 1);
	return (float(lo * 4 + hi) + 0.5) / 16.0;
}

vec3 parchment(vec2 w, ivec2 pix, float dith) {
	// big soft blotches, two tones, dithered
	float m = vnoise(w, 64.0) * 0.6 + vnoise(w, 17.0) * 0.4;
	vec3 col = mix(paper.rgb, mix(paper.rgb, paper_dark.rgb, 0.55), step(dith, smoothstep(0.5, 0.85, m) * 0.8));
	// grain: sparse darker specks
	float g = hashf(pix + ivec2(7, 3));
	col = mix(col, paper_dark.rgb, step(0.94, g) * 0.8);
	// graticule every 256 tiles (dotted, faint)
	vec2 gl = abs(w - 256.0 * floor(w / 256.0 + 0.5)) * ppt;
	float line = step(min(gl.x, gl.y), px * 0.5 + 0.01) * step(0.5, fract(float(pix.x + pix.y) * 0.25));
	col = mix(col, paper_burn.rgb, line * 0.35);
	return col;
}

void fragment() {
	if (mode == 0) {
		float id = texture(TEXTURE, UV).r * 255.0;
		COLOR = texture(palette, vec2((id + 0.5) / 256.0, 0.5));
	} else {
		// block-snapped world position (pixel-art dither blocks anchored to the world); the fog image is
		// sampled at the block centre (uv_per_tile: the region's 256 tiles span 64 of its 66 texels)
		vec2 bp = floor(wpos * ppt / px);
		ivec2 pix = ivec2(int(bp.x), int(bp.y));
		vec2 ws = (bp + 0.5) * px / ppt;
		// 4 LINEAR taps half a cell apart, averaged: a rounder field than plain bilinear (no cell sawtooth)
		vec2 uv = UV + (ws - wpos) * uv_per_tile;
		vec2 h = vec2(0.5 / 66.0);
		vec2 f = (texture(TEXTURE, uv + vec2(-h.x, -h.y)).rg + texture(TEXTURE, uv + vec2(h.x, -h.y)).rg
			+ texture(TEXTURE, uv + vec2(-h.x, h.y)).rg + texture(TEXTURE, uv + h).rg) * 0.25;
		float dith = bayer4(pix);
		// explored edge: the cell field nudged by world noise so it reads as a drawn coast, not 4-tile cells.
		// Distances are in field units (0 -> 1 over one 4-tile cell): rim widths in px, capped to the field.
		float e = f.r + (vnoise(ws, 11.0) - 0.5) * 0.36 + (vnoise(ws, 3.0) - 0.5) * 0.14;
		float d = 0.5 - e;                                   // > 0 on the fog side
		if (d > 0.0) {
			float fpx = 1.0 / (4.0 * ppt);                   // field units per screen px
			float w_ink = min(px * fpx, 0.08);           // deep fog (field 0) is d >= 0.275: rims stay at the edge
			float w_burn = min(px * 7.0 * fpx, 0.26);
			vec3 col = parchment(ws, pix, dith);
			float burn = 1.0 - smoothstep(w_ink, w_burn, d);
			col = mix(col, paper_burn.rgb, step(dith, burn * 0.85));
			col = mix(col, ink.rgb, step(d, w_ink) * 0.9);
			COLOR = vec4(col, 1.0);
		} else {
			// explored: remembered cells washed toward the paper, live cells untouched
			float rem = 1.0 - smoothstep(0.3, 0.7, f.g);
			float a = step(dith, rem) * faded.a;
			COLOR = vec4(faded.rgb, a);
		}
	}
}
