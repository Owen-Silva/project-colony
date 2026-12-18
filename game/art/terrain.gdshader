shader_type canvas_item;
// Code-drawn terrain with smooth autotiled transitions, in ONE pass per map/chunk.
// TEXTURE = an R8 map of terrain ids (one texel per tile; value = Defs.Terrain id).
// Every pixel looks at its tile and the 8 neighbours. A neighbour with a higher priority
// spills `spread` px (+ edge noise) into this tile, with a 1 px outline in its edge colour and a
// small drop shadow on the lower terrain. Water gets an animated foam band and moving glints;
// mountain tiles above a non-mountain tile become a cliff face. Pixels are quantised to the
// 32 px/tile art grid at zoom >= 1 (crisp); below 1x the ground is mip-sampled (strategy view).
// Variants (terrain_material.gd shader_for): NO_SHEETS compiles the cliff-sheet code out and NO_SLOTS makes every
// id draw row 0's water / cliff looks, for materials that never use them (a gen 1 world: both). Same pixels;
// branches that never run still cost on llvmpipe and weak GPUs when compiled in.

uniform sampler2DArray ground : filter_nearest_mipmap, repeat_enable;
// Material ids 0-127 (BIOMES_CONTRACT.md section 7): 0-15 = terrain ids (row 0), 16 + 8 x (row - 1) + kind.
uniform int layer_of[128];         // material id -> ground layer (0-15 = terrain ids, 16+ = planet biomes)
uniform float prio[128];           // material id -> stacking priority (higher spills over lower)
uniform float spread[128];         // px a material spills into lower neighbours
uniform float wobble[128];         // px of edge noise
uniform vec4 edge_col[128];        // outline colour of a material's edge
// The water / high-ground kinds (Biomes.Kind WATER / HIGH) as bit masks, bit id & 31 of word id >> 5 (_lo ids 0-31,
// _hi 32-63, _lo2 64-95, _hi2 96-127; terrain_material.gd set_kinds): the per-pixel kind tests are ALU, never
// uniform-array reads (llvmpipe gathers per lane).
uniform int water_lo = 0;
uniform int water_hi = 0;
uniform int water_lo2 = 0;
uniform int water_hi2 = 0;
uniform int high_lo = 0;
uniform int high_hi = 0;
uniform int high_lo2 = 0;
uniform int high_hi2 = 0;
int word_of(int id, int a, int b, int c, int d) { return id < 64 ? (id < 32 ? a : b) : (id < 96 ? c : d); }
bool is_water(int id) { return ((word_of(id, water_lo, water_hi, water_lo2, water_hi2) >> (id & 31)) & 1) != 0; }
bool is_high(int id) { return ((word_of(id, high_lo, high_hi, high_lo2, high_hi2) >> (id & 31)) & 1) != 0; }
uniform int cliff_layer = 10;
uniform vec2 origin_tiles = vec2(0.0); // world tile of the map's top-left (noise continuity)
uniform float zoom = 2.0;              // camera zoom (screen px per art px)
uniform vec4 foam_col : source_color = vec4(0.92, 0.98, 0.96, 1.0);
uniform vec4 shallow_col : source_color = vec4(0.34, 0.70, 0.81, 1.0);
uniform vec4 deep_col : source_color = vec4(0.12, 0.25, 0.43, 1.0);
uniform vec4 shadow_col : source_color = vec4(0.16, 0.09, 0.24, 0.30);
uniform vec4 cliff_top_col : source_color = vec4(0.73, 0.67, 0.66, 1.0);
uniform vec4 ink : source_color = vec4(0.11, 0.09, 0.16, 1.0);
// Per material row 1-14 (index row - 1) water and cliff looks (biome_bake.gd extras, the proof panels'
// values); row 0 (ids 0-15) keeps the scalars above / cliff_cells below. Read only inside the water and
// cliff branches, never on the common land path.
uniform int bio_cliff_layer[14];
uniform int bio_cliff_cells[14];
uniform vec4 bio_foam[14] : source_color;
uniform vec4 bio_shallow[14] : source_color;
uniform vec4 bio_cliff_top[14] : source_color;

const float TILE = 32.0;
const float PERIOD = 4096.0;   // noise period in px; divides the world width in px -> seamless wrap

uint hash_u(uvec2 p) {
	uint h = p.x * 1597334677u ^ p.y * 3812015801u;
	h ^= h >> 16u; h *= 2246822519u; h ^= h >> 13u; h *= 3266489917u; h ^= h >> 16u;
	return h;
}
float hash_n(vec2 q) {   // hash of a point already inside [0, PERIOD)
	return float(hash_u(uvec2(q)) & 65535u) / 65535.0;
}
float hash(vec2 p) {
	return hash_n(mod(p, PERIOD));
}
float vnoise(vec2 p, float cell) {
	vec2 g = p / cell;
	vec2 i = floor(g);
	vec2 f = fract(g);
	f = f * f * (3.0 - 2.0 * f);
	float pc = PERIOD / cell;
	vec2 i0 = mod(i, pc) * 7.0 + vec2(13.0, 0.0);
	vec2 i1 = mod(i + 1.0, pc) * 7.0 + vec2(13.0, 0.0);
	float a, b, c, d;
	if (cell >= 8.0) {
		// lattice * 7 + 13 stays under PERIOD (< 4096 * 7 / cell + 13), so the wrap is a no-op: the same values
		// without it (cell is a constant at every call, so this folds; the large-scale tone drift runs per pixel)
		a = hash_n(i0);
		b = hash_n(vec2(i1.x, i0.y));
		c = hash_n(vec2(i0.x, i1.y));
		d = hash_n(i1);
	} else {
		a = hash(i0);
		b = hash(vec2(i1.x, i0.y));
		c = hash(vec2(i0.x, i1.y));
		d = hash(i1);
	}
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// TEXTURE is only visible inside fragment(), so the id lookup is a macro.
#define id_at(t) (int(texelFetch(TEXTURE, clamp((t), ivec2(0), ivec2(map_tiles) - 1), 0).r * 255.0 + 0.5) & 127)
// OCEANS (gen 2): bit 7 of a water tile's texel = deep ocean (chunk_renderer._deep_mask bakes it).
#define deep_at(t) (texelFetch(TEXTURE, clamp((t), ivec2(0), ivec2(map_tiles) - 1), 0).r > 0.5 ? 1.0 : 0.0)

uniform int mirror_mask = 0;          // bit per layer 0-31: the layer may break its tiling (slab shuffle below)
uniform int mirror_mask_hi = 0;       // the same for layers 32-63, _2 64-95, _3 96-127 (planet biome grounds)
uniform int mirror_mask_2 = 0;
uniform int mirror_mask_3 = 0;

// Anti-repeat (look-lk3; mask layers only, the old per-cell mirror's bits): the layer is laid in 64 px slabs, each
// row of slabs shifted by a golden-ratio brick phase, each slab sampling the layer at its own hashed offset. Offsets
// are whole px, so pixels stay 1:1 and the light stays top left (a mirror flipped it). In a SEAM px band at a
// slab's left / top edge a pixel keeps the brighter ("higher") of this slab and the slab before it run on past its
// edge (the layers tile). The cut meanders (two crossed slow triangle waves along the band, no hashes: the band is a
// hot path) and leans toward the brighter side, so seams wander along dark cracks and blotch edges instead of running
// straight through a flat patch.
const float SEAM = 8.0;
float meander(float s, float k) {   // 0..1 along s, per-seam phase k; whole cycles per PERIOD, so it wraps with the world
	float a = abs(fract(s * (192.0 / PERIOD) + k * 0.618034) * 2.0 - 1.0);
	float b = abs(fract(s * (463.0 / PERIOD) + k * 0.414214) * 2.0 - 1.0);
	return a * 0.65 + b * 0.35;
}
// odds across the band: the cut centre wanders 2..6 px in; 0 at the band's start, 1 at its end, so no edge shows
float seam_t(float b, float s, float k) {
	return clamp(0.5 + (b - 2.0 - 4.0 * meander(s, k)) * 0.25, 0.0, 1.0);
}
float lum(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }
vec2 slab_off(float c, float r) {
	uint h = hash_u(uvec2(uint(mod(c, 64.0)), uint(r)) + uvec2(7u, 3u));
	return vec2(float(h & 63u), float((h >> 6u) & 63u));
}
vec4 slab_tex(int layer, vec2 p, vec2 o, float ph, float lod) {
	vec2 l = mod(p + o - vec2(ph, 0.0), 64.0);
	if (lod <= 0.0) return textureLod(ground, vec3((floor(l) + 0.5) / 64.0, float(layer)), 0.0);
	return textureLod(ground, vec3(l / 64.0, float(layer)), lod);
}
// b (the later slab) wins where it stands higher than a, by a margin that moves from against b to for it over t
vec4 seam_pick(vec4 a, vec4 b, float t) {
	return lum(b.rgb) - lum(a.rgb) > (1.0 - 2.0 * t) * 0.45 ? b : a;
}
vec4 slab_row(int layer, vec2 p, float r, float lod) {
	float ph = floor(fract(r * 0.618034) * 64.0);
	float x = p.x - ph;
	float c = floor(x / 64.0);
	vec4 col = slab_tex(layer, p, slab_off(c, r), ph, lod);
	float bx = x - c * 64.0;
	if (bx < SEAM) col = seam_pick(slab_tex(layer, p, slab_off(c - 1.0, r), ph, lod), col, seam_t(bx, p.y, mod(c, 64.0) + 64.0 * r));
	return col;
}

vec4 ground_px(int layer, vec2 wpx, float lod) {
	if (layer < 128 && ((word_of(layer, mirror_mask, mirror_mask_hi, mirror_mask_2, mirror_mask_3) >> (layer & 31)) & 1) == 1) {   // layers 128+: tile
		float r = floor(wpx.y / 64.0);
		vec4 col = slab_row(layer, wpx, r, lod);
		float by = wpx.y - r * 64.0;
		if (by < SEAM) col = seam_pick(slab_row(layer, wpx, mod(r - 1.0, 64.0), lod), col, seam_t(by, wpx.x, 4096.0 + r));
		return col;
	}
	if (lod <= 0.0) return textureLod(ground, vec3((floor(mod(wpx, 64.0)) + 0.5) / 64.0, float(layer)), 0.0);
	return textureLod(ground, vec3(wpx / 64.0, float(layer)), lod);
}

// Cliff sheet (opt-in, cliff_cells > 0; 0 keeps the classic cliff): the cliff layer is cliff_cells vertical
// pieces, 64 / cliff_cells px wide, rows 0-31 the face below the lip and rows 32-63 its foot (alpha 0 = the
// ground shows). Every piece-wide world column of each face row picks a piece by hash, so a cliff never
// repeats on the tile grid; the pieces share their joint column, so any order is seamless.
uniform int cliff_cells = 0;

// Material id -> its material row (0 = the shared ids 0-15; BIOMES_CONTRACT.md section 7), and that row's
// cliff layer / sheet pieces.
#ifdef NO_SLOTS
int row_of(int id) { return 0; }
#else
int row_of(int id) { return id < 16 ? 0 : (id - 16) / 8 + 1; }
#endif
int cl_layer(int s) { return s == 0 ? cliff_layer : bio_cliff_layer[s - 1]; }
int cl_cells(int s) { return s == 0 ? cliff_cells : bio_cliff_cells[s - 1]; }

vec4 cliff_px(vec2 wpx, float row, float face_row, float lod, int s) {
	int cells = cl_cells(s);
	int layer = cl_layer(s);
	float pw = 64.0 / float(cells);
	float cx = floor(wpx.x / pw);
	uint h = hash_u(uvec2(uint(mod(cx, PERIOD / pw)), uint(face_row)) + uvec2(5u, 11u));
	vec2 l = vec2(float(h % uint(cells)) * pw + (wpx.x - cx * pw), clamp(row, 0.0, 63.0));
	if (lod <= 0.0) return textureLod(ground, vec3((floor(l) + 0.5) / 64.0, float(layer)), 0.0);
	return textureLod(ground, vec3(l / 64.0, float(layer)), lod);
}

// Face rows are anchored to the lip (sheet row 8 = the lip, whatever its noise does), easing back to the
// tile grid at the bottom of the face so the foot rows below continue it.
float cliff_row(float y, float top) {
	return floor(y) + (8.0 - top) * clamp((TILE - y) / (TILE - top), 0.0, 1.0);
}

// Plateau snow, the lip band (light rim, ink line) and the rock below, at depth y of a face lipped at top.
vec4 cliff_wall(vec2 wpx, float y, float top, float lod, vec4 snow, int s) {
	if (y > top + 1.0) {
		vec4 c = cliff_px(wpx, cliff_row(y, top), floor(wpx.y / TILE), lod, s);
		c.rgb *= mix(1.0, 0.74, clamp((y - top) / 24.0, 0.0, 1.0));
		return c;
	}
	if (y > top) return ink;
	if (y > top - 2.0) return s == 0 ? cliff_top_col : bio_cliff_top[s - 1];
	return snow;
}

// Rounded end of a face run: px the face reaches past its tile edge at depth y (the plateau's own reach s
// down to y 18, then curving back to the tile edge at the foot; the foot below then rounds inwards).
float cliff_cap(float s, float y) {
	float u = clamp((y - 18.0) / 14.0, 0.0, 1.0);
	return s * (1.0 - u * u);
}

// Water (look-lk3, Tiny Swords): two flat shallow bands, a crisp foam rim whose outer edge bubbles and breathes, a
// light swell line that rolls in and sinks into the foam, and sparse slow light dashes on open water. land_d = px to
// the shore (good to ~9 px; water with no land round it gets 1e6).
vec4 water_fx(vec4 col, float land_d, vec2 wpx, float lod, float time, int s) {
	vec4 shallow_c = s == 0 ? shallow_col : bio_shallow[s - 1];
	vec4 foam_c = s == 0 ? foam_col : bio_foam[s - 1];
	float edge = -1.0;
	if (land_d < 9.5) {
		float wob = sin(time * 0.8 + (wpx.x - wpx.y) * 0.07);   // the band edges sway a little
		if (land_d < 8.0 + wob) col = mix(col, shallow_c, 0.55);
		if (land_d < 4.5 + 0.6 * wob) col = mix(col, mix(shallow_c, foam_c, 0.3), 0.7);
		edge = 2.0 + 1.2 * sin(time * 1.6 + (wpx.x + wpx.y) * 0.045);   // the foam breathes in and out
		if (lod <= 0.0) {
			edge += 2.2 * vnoise(wpx + vec2(time * 1.5, time * 0.7), 4.0) - 0.7;   // bubbly outer edge
			float r = 9.0 - 7.5 * fract(time * 0.27 + 0.12 * sin((wpx.x + wpx.y) * 0.02));   // the swell rolls in
			if (abs(land_d - r) < 0.55 && land_d > edge) col = mix(col, foam_c, 0.5 * clamp((r - edge) / 4.0, 0.0, 1.0));
		}
		if (land_d < edge) return foam_c;
		if (land_d < edge + 1.0) return mix(col, foam_c, 0.4);
	}
	if (lod <= 0.0) {   // strategy zoom: calm water (dashes would turn into noise)
		vec2 q = wpx + vec2(time * 2.0, 0.0);
		vec2 cell = floor(q / vec2(20.0, 10.0));
		float h = hash(cell * 3.0 + floor(time * 0.3 + fract(dot(cell, vec2(0.618034, 0.414214)))) * 17.0);   // staggered re-rolls
		vec2 lp = floor(q - cell * vec2(20.0, 10.0));
		float sx = 3.0 + mod(floor(h * 1000.0), 12.0);
		if (h > 0.86 && lp.y == 2.0 + floor(fract(h * 7.31) * 6.0) && lp.x >= sx && lp.x < sx + 3.0 + floor(fract(h * 3.7) * 3.0))
			col = mix(col, mix(shallow_c, foam_c, 0.5), 0.6);
	}
	return col;
}

// Deep ocean: dv = the 4 nearest tiles' deep flags blended at the pixel, plus a wobble (0 = shelf water). Pixel-crisp
// steps: a faint line, the light wave line on the drop, a middle slope band, then the deep colour.
vec4 ocean_fx(vec4 col, float dv, vec2 wpx, float lod, float time) {
	float sway = 0.035 * sin(time * 0.9 + (wpx.x - wpx.y) * 0.021);
	if (dv < 0.5 + sway) {
		if (lod <= 0.0 && dv > 0.45 + sway) col.rgb = mix(col.rgb, foam_col.rgb, 0.18);   // faint line outside the drop
		return col;
	}
	if (dv < 0.54 + sway) col.rgb = mix(col.rgb, shallow_col.rgb, 0.5);   // the wave line on the drop
	else col.rgb = mix(col.rgb, deep_col.rgb, dv < 0.74 + sway ? 0.42 : 0.8);
	return col;
}

// Distance in px from local point f (tile units, own tile = [0,1]^2) to neighbour tile o.
float box_dist(vec2 f, vec2 o) {
	vec2 d = max(max(o - f, f - (o + 1.0)), vec2(0.0));
	return length(d) * TILE;
}

void fragment() {
	vec2 map_tiles = vec2(textureSize(TEXTURE, 0));   // id map size in tiles (used by id_at)
	vec2 lp = UV * map_tiles * TILE;                  // px inside this map
	float lod = zoom >= 1.0 ? 0.0 : log2(1.0 / zoom);
	vec2 px = lod <= 0.0 ? floor(lp) + 0.5 : lp;      // art-pixel centre (crisp)
	vec2 wpx = mod(px + origin_tiles * TILE, PERIOD);  // world px for noise/material lookup
	vec2 tp = px / TILE;
	ivec2 t = ivec2(floor(tp));
	vec2 f = fract(tp);
	int own = id_at(t);

	int best = own;
	float bp = prio[own];
	float depth = 1e6;      // px inside the winning spill (for its outline)
	float shade = 0.0;      // drop shadow on the lower terrain under a higher edge
	float land_d = 1e6;     // water: px to the nearest land edge (rounded path: < 0 = px inside the land)
	bool land_s = false;    // rounded path: the shore's water lies south of the land
	bool cliff_spill = false;
	float foot_in = -1.0;      // cliff sheet: px inside the foot of the face above (> 0: drawn)
	float side_in = -1.0;      // cliff sheet: px inside a side mountain's plateau edge / face end
	vec4 side_c = vec4(0.0);
	int foot_s = 0;            // cliff sheet: material row of the face above (its sheet draws the foot)
	// Fast path (most pixels): all 8 neighbours are the same terrain -> no edges, no edge noise.
	bool flat_area = true;
	bool has_mtn = false;   // mountains keep the square cliff logic below
	bool rounded = false;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			int nb = id_at(t + ivec2(dx, dy));
			if (nb != own) flat_area = false;
			if (is_high(nb)) has_mtn = true;
		}
	}
	float n1 = flat_area ? 0.5 : vnoise(wpx, 5.0);
	float n2 = flat_area ? 0.5 : vnoise(wpx + 311.0, 2.5);
	// Rounded transitions (marching-squares style): a terrain X covers a pixel when the bilinear blend of
	// "tile is X or higher" over the 4 tile centres around it reaches 0.5 - (spread + edge noise) / TILE.
	// Straight edges spill `spread` px as before; diagonal runs become smooth slopes instead of one-tile
	// stair steps, convex corners round off and concave corners fill in. Seamless across chunks (it only
	// reads the 3x3 tiles) and continuous across quadrants.
	bool has_edge = false;
	if (!flat_area && !has_mtn) {
		rounded = true;
		vec2 g = f - 0.5;
		ivec2 sq = ivec2(g.x < 0.0 ? -1 : 1, g.y < 0.0 ? -1 : 1);
		float wx = abs(g.x);
		float wy = abs(g.y);
		int q[4] = int[4](own, id_at(t + ivec2(sq.x, 0)), id_at(t + ivec2(0, sq.y)), id_at(t + sq));
		float pn = n1 * 0.75 + n2 * 0.25 - 0.5;
		float best_p = -1.0;
		float land_p = -1.0;
		for (int i = 0; i < 4; i++) {
			int X = q[i];
			float pr = prio[X];
			float i0 = prio[q[0]] >= pr ? 1.0 : 0.0;
			float i1 = prio[q[1]] >= pr ? 1.0 : 0.0;
			float i2 = prio[q[2]] >= pr ? 1.0 : 0.0;
			float i3 = prio[q[3]] >= pr ? 1.0 : 0.0;
			float fld = (1.0 - wx) * (1.0 - wy) * i0 + wx * (1.0 - wy) * i1 + (1.0 - wx) * wy * i2 + wx * wy * i3;
			float dfx = (1.0 - wy) * (i1 - i0) + wy * (i3 - i2);
			float dfy = (1.0 - wx) * (i2 - i0) + wx * (i3 - i1);
			float thr = 0.5 - (spread[X] + wobble[X] * pn) / TILE;
			float dpx = (fld - thr) * TILE / max(length(vec2(dfx, dfy)), 0.25);   // px inside X's edge
			bool all_x = i0 + i1 + i2 + i3 > 3.5;
			if (!is_water(X) && pr > land_p) {
				// the shore (any land over water) for the foam: distance from the highest land's edge
				float l0 = !is_water(q[0]) ? 1.0 : 0.0;
				float l1 = !is_water(q[1]) ? 1.0 : 0.0;
				float l2 = !is_water(q[2]) ? 1.0 : 0.0;
				float l3 = !is_water(q[3]) ? 1.0 : 0.0;
				float lf = (1.0 - wx) * (1.0 - wy) * l0 + wx * (1.0 - wy) * l1 + (1.0 - wx) * wy * l2 + wx * wy * l3;
				float lgx = (1.0 - wy) * (l1 - l0) + wy * (l3 - l2);
				float lgy = (1.0 - wx) * (l2 - l0) + wx * (l3 - l1);
				land_d = (thr - lf) * TILE / max(length(vec2(lgx, lgy)), 0.25);
				land_s = lgy * float(sq.y) < -0.6 * abs(lgx);   // the water lies south: the bank faces the viewer
				land_p = pr;
			}
			if (all_x || fld >= thr) {
				if (pr > best_p) { best = X; best_p = pr; depth = dpx; has_edge = !all_x; }
			} else if (dpx > -3.0 && dfy * float(sq.y) <= 0.0) {
				shade = max(shade, 1.0 - (-dpx) / 3.0);     // drop shadow under a higher edge above
			}
		}
		if (is_water(best) || prio[best] >= 6.5) shade = 0.0;   // no drop shadow on water / high ground
	}
	for (int dy = -1; dy <= 1; dy++) {
		if (flat_area || rounded) break;
		for (int dx = -1; dx <= 1; dx++) {
			if (dx == 0 && dy == 0) continue;
			int n = id_at(t + ivec2(dx, dy));
			float d = box_dist(f, vec2(float(dx), float(dy)));
			if (is_water(own) && !is_water(n)) {
				land_d = min(land_d, d - (spread[n] + wobble[n] * (n1 * 0.75 + n2 * 0.25 - 0.5)));
			}
			if (prio[n] <= prio[own]) continue;
			float reach = spread[n] + wobble[n] * (n1 * 0.75 + n2 * 0.25 - 0.5);
#ifndef NO_SHEETS
			if (dy <= 0 && is_high(n) && cl_cells(row_of(n)) > 0) {
				// cliff sheet: the foot of the face above, and at the sides the plateau edge (snow, then the
				// lip) over a rounded face end; corners above add nothing (the foot and the sides cover them)
				if (dx == 0) { foot_in = reach + 18.0 - d; foot_s = row_of(n); }
				else if (dy == 0) {
					float y = f.y * TILE;
					float top = 8.0 + 3.0 * (n1 - 0.5) * 2.0;
					bool face = !is_high(id_at(t + ivec2(dx, 1)));
					float sin_ = (face ? cliff_cap(reach, y) : reach) - d;
					if (sin_ > max(side_in, 0.0)) {
						side_in = sin_;
						vec4 c = ground_px(layer_of[n], wpx, lod);
						if (face && y > top - 2.0) {
							c = cliff_wall(wpx, y, top, lod, c, row_of(n));
							if (y > top + 1.0 && sin_ <= 3.0) c.rgb *= dx > 0 ? 1.15 : 0.85;   // lit west ends
							if (sin_ <= 1.0 && lod <= 0.0) c = ink;
						} else if (sin_ <= 1.0 && lod <= 0.0) c = edge_col[n];
						else if (sin_ <= 2.0 && lod <= 0.0) c.rgb = mix(c.rgb, edge_col[n].rgb, 0.35);
						side_c = c;
					}
				}
				continue;
			}
#endif
			if (is_high(n) && dy == -1 && dx == 0) reach += 12.0;   // cliff wall hangs into the tile below
			float inside = reach - d;
			if (inside > 0.0) {
				if (prio[n] > bp) {
					best = n; bp = prio[n]; depth = inside;
					cliff_spill = (is_high(n) && dy == -1);
				} else if (n == best) {
					if (inside > depth) { depth = inside; cliff_spill = cliff_spill || (is_high(n) && dy == -1); }
				}
			} else if (dy <= 0 && -inside < 3.0 && !is_water(own)) {
				shade = max(shade, 1.0 - (-inside) / 3.0);
			}
		}
	}

	float dv = 0.0;   // OCEANS: deep blend (water pixels only; 0 = shelf, lakes, rivers, gen 1)
	if (is_water(best)) {
		vec2 g = tp - 0.5;
		ivec2 g0 = ivec2(floor(g));
		vec2 gf = fract(g);
		float d00 = deep_at(g0);
		float d10 = deep_at(g0 + ivec2(1, 0));
		float d01 = deep_at(g0 + ivec2(0, 1));
		float d11 = deep_at(g0 + ivec2(1, 1));
		if (d00 + d10 + d01 + d11 > 0.0)
			dv = mix(mix(d00, d10, gf.x), mix(d01, d11, gf.x), gf.y) + (vnoise(wpx, 20.0) - 0.5) * 0.45;
	}

	vec4 col;
	if (rounded) {
		col = ground_px(layer_of[best], wpx, lod);
		if (is_water(best)) col = water_fx(ocean_fx(col, dv, wpx, lod, TIME), land_d, wpx, lod, TIME, row_of(best));
		else if (land_d > -4.0 && lod <= 0.0) {
			// look-lk3 bank: a wet dark lip on the land side of the shore; a deeper earth face where the bank faces
			// the viewer (the water lies south)
			if (land_s && land_d > -3.5) col.rgb *= land_d > -1.5 ? 0.62 : 0.72;
			else if (land_d > -2.5) col.rgb *= 0.82;
		}
		if (has_edge && depth <= 1.0 && lod <= 0.0) col = edge_col[best];
		else if (has_edge && depth <= 2.0 && lod <= 0.0) col.rgb = mix(col.rgb, edge_col[best].rgb, 0.35);
		col.rgb = mix(col.rgb, shadow_col.rgb, shade * shadow_col.a);
	} else if (best == own) {
		col = ground_px(layer_of[own], wpx, lod);
		if (is_water(own)) {
			col = water_fx(ocean_fx(col, dv, wpx, lod, TIME), land_d, wpx, lod, TIME, row_of(own));
		} else if (is_high(own) && !is_high(id_at(t + ivec2(0, 1)))) {
			// cliff face on the south edge: plateau above, rock wall below
			float top = 8.0 + 3.0 * (n1 - 0.5) * 2.0;
			float y = f.y * TILE;
			int cs = row_of(own);
#ifndef NO_SHEETS
			if (cl_cells(cs) > 0) {
				col = cliff_wall(wpx, y, top, lod, col, cs);
				float s = spread[own] + wobble[own] * (n1 * 0.75 + n2 * 0.25 - 0.5);
				float lx = f.x * TILE;
				for (int sd = -1; sd <= 1; sd += 2) {
					float ds = sd < 0 ? lx : TILE - lx;
					if (ds >= s + 3.0) continue;
					if (!is_high(id_at(t + ivec2(sd, 0)))) {
						// open end: the face runs on past the tile edge (drawn there); rim it, ink at the bottom
						float e = cliff_cap(s, y) + ds;
						if (y > top + 1.0 && e <= 1.0 && lod <= 0.0) col = ink;
						else if (y > top + 1.0 && e <= 3.0) col.rgb *= sd < 0 ? 1.15 : 0.85;
					} else if (is_high(id_at(t + ivec2(sd, 1))) && y > top - 2.0 && ds < s) {
						// the plateau beside runs on south: its edge hides this end of the face
						col = ground_px(layer_of[own], wpx, lod);
						if (s - ds <= 1.0 && lod <= 0.0) col = edge_col[own];
						else if (s - ds <= 2.0 && lod <= 0.0) col.rgb = mix(col.rgb, edge_col[own].rgb, 0.35);
					}
				}
			} else
#endif
			if (y > top + 1.0) {
				col = ground_px(cl_layer(cs), wpx, lod);
				col.rgb *= mix(1.0, 0.74, clamp((y - top) / 24.0, 0.0, 1.0));
			} else if (y > top) col = ink;
			else if (y > top - 2.0) col = cs == 0 ? cliff_top_col : bio_cliff_top[cs - 1];
		}
		col.rgb = mix(col.rgb, shadow_col.rgb, shade * shadow_col.a);
	} else {
		if (cliff_spill) {
			col = ground_px(cl_layer(row_of(best)), wpx, lod);
			col.rgb *= mix(0.74, 0.6, clamp(f.y * 2.0, 0.0, 1.0));
		} else {
			col = ground_px(layer_of[best], wpx, lod);
		}
		if (depth <= 1.0 && lod <= 0.0) col = edge_col[best];
		else if (depth <= 2.0 && lod <= 0.0 && !is_high(best)) col.rgb = mix(col.rgb, edge_col[best].rgb, 0.35);
	}
#ifndef NO_SHEETS
	if ((foot_in > 0.0 || side_in > 0.0) && !is_high(own)) {   // set only next to a cliff sheet row's face
		if (foot_in > 0.0) {
			// the foot of the face above (talus, scree fans; alpha 0 = this tile's ground), rounded off
			// under an open end of the face
			float y = floor(f.y * TILE);
			vec4 c = cliff_px(wpx, 32.0 + y, mod(floor(wpx.y / TILE) - 1.0, PERIOD / TILE), lod, foot_s);
			c.rgb *= mix(0.74, 0.95, clamp(y / 14.0, 0.0, 1.0));
			for (int sd = -1; sd <= 1; sd += 2) {
				if (is_high(id_at(t + ivec2(sd, -1)))) continue;
				float ds = sd < 0 ? f.x * TILE : TILE - f.x * TILE;
				float cut = y * (y / 6.0 + 0.6);
				if (ds < cut) c.a = 0.0;
				else if (ds < cut + 1.0 && c.a > 0.5 && lod <= 0.0) c = ink;
			}
			col.rgb = mix(col.rgb, c.rgb, c.a);
		}
		if (side_in > 0.0) col = side_c;
	}
#endif
	// large-scale tone drift (sunny / shady patches) so no two screens look tiled
	if (!is_water(best)) {
		float mv = vnoise(wpx + vec2(1000.0), 160.0) * 0.7 + vnoise(wpx + vec2(37.0), 48.0) * 0.3;
		col.rgb *= mix(vec3(0.93, 0.95, 0.985), vec3(1.045, 1.05, 1.0), mv);   // shady cool, sunny bright (not yellow)
	}
	COLOR = vec4(col.rgb, 1.0);
}
