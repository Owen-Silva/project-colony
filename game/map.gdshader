shader_type canvas_item;
// Map view + minimap (game/map_view.gd, game/minimap.gd). One shader, two passes:
// mode 0 = terrain: TEXTURE holds terrain ids (R8, one texel per tile; region textures stack each tile's biome id
//          below them); the palette (256 ids x 32 biome rows) maps each id to a colour (255 = never blitted =
//          transparent, so the fog shows through).
// mode 1 = fog: TEXTURE is a region's fog image (RG8, one texel per 4x4-tile vision cell plus a 1-cell
//          apron, sampled LINEAR so cell edges come out smooth): R = explored, G = live. Unexplored land
//          is parchment (mottled, grain, faint graticule every 256 tiles) with a dithered burnt edge and an
//          ink line where it meets the explored land; remembered land is washed toward the paper (faded
//          ink: lighter, less saturated, still readable); live land is untouched (alpha 0).
//          Everything is anchored to the world (origin + VERTEX / ppt), in blocks of `px` screen pixels,
//          so the fog doesn't swim when the map pans.
//          Cost (lane mapfog-fix): map_view draws a region's fog as chunk runs. Chunks whose whole filter
//          reach is one state come with a 1x1 texture of that state (TEXTURE_PIXEL_SIZE 1: no filter taps;
//          unexplored (0,0), remembered (1,0)); fully live ones aren't drawn at all. Deep fog (field 0)
//          skips the edge noise (it can't reach the edge), fully explored land skips it too, and pixels
//          that would come out alpha 0 are discarded. Same picture as the plain 4-tap pass.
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

uniform vec2 block0 = vec2(0.0);     // round(origin * ppt / px): index of the dither block at local (0, 0)

// lane draw-speed: the sun and the weather of the open map (game/map_sun.gd sets these; everything off by default, so
// the minimap and the world fog draw as they always did). They were two full screen blends over the finished map. The
// layers under them are plain mixes, so the same wash and tint on every layer gives the same picture.
uniform int env = 0;                 // bit 1 = the sun reads its LUT, bit 2 = weather in view, bit 4 = the sun is a straight line
uniform sampler2D sun_lut : filter_linear, repeat_enable;     // the day as 256 colours
uniform vec2 sun_x = vec2(0.0);      // day phase at canvas x 0, phase per canvas px
uniform vec3 sun_c = vec3(1.0);      // bit 4: the tint at canvas x 0 ...
uniform vec3 sun_d = vec3(0.0);      // ... and its change per canvas px
uniform sampler2D wx_tex : filter_linear, repeat_enable;      // the weather table's washes, one texel per cell
uniform vec4 wx_uv = vec4(0.0);      // weather uv at canvas (0, 0), uv per canvas px

varying vec2 wpos;
varying vec2 lpos;                   // local px (small numbers: exact enough for the block grid)
varying vec3 v_sun;                  // the tint (bit 4), or the day phase in x (bit 1)
varying vec2 v_wx;

void vertex() {
	wpos = origin + VERTEX / ppt;
	lpos = VERTEX;
	if (env != 0) {
		// canvas px: the ore meshes come with their own transform, so VERTEX alone is not a screen place
		vec2 cp = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
		v_sun = (env & 4) != 0 ? sun_c + sun_d * cp.x : vec3(sun_x.x + sun_x.y * cp.x);
		v_wx = wx_uv.xy + wx_uv.zw * cp;
	}
}

uint hash_fin(uint h) {
	h = (h ^ (h >> 15u)) * 2246822519u;
	h = (h ^ (h >> 13u)) * 3266489917u;
	return h ^ (h >> 16u);
}

uint hash2(uvec2 p) {
	return hash_fin(p.x * 1664525u + p.y * 1013904223u + 374761393u);
}

float hashf(ivec2 p) {
	return float(hash2(uvec2(p)) & 65535u) / 65535.0;
}

float hashu(uint h) {
	return float(hash_fin(h) & 65535u) / 65535.0;
}

// Value noise on a lattice of `cell` tiles, periodic over the world's width. Same values as hashing
// each corner with hashf (the corner sums share their multiplies).
float vnoise(vec2 w, float cell) {
	vec2 x = w / cell;
	float per = floor(world_w / cell + 0.5);
	vec2 i = floor(x);
	vec2 f = x - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float fx0 = mod(i.x, per);
	float fx1 = fx0 + 1.0 >= per ? 0.0 : fx0 + 1.0;
	uint ax0 = uint(int(fx0)) * 1664525u;
	uint ax1 = uint(int(fx1)) * 1664525u;
	uint by0 = uint(int(i.y)) * 1013904223u + 374761393u;
	uint by1 = by0 + 1013904223u;
	float a = hashu(ax0 + by0);
	float b = hashu(ax1 + by0);
	float c = hashu(ax0 + by1);
	float d = hashu(ax1 + by1);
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
	vec3 col = mix(paper.rgb, mix(paper.rgb, paper_dark.rgb, 0.55), smoothstep(0.5, 0.85, m) * 0.8);   // lane sun-l5 LK7: soft blotches (were dithered)
	// grain: sparse darker specks
	float g = hashf(pix + ivec2(7, 3));
	col = mix(col, paper_dark.rgb, step(0.94, g) * 0.4);
	// graticule every 256 tiles (dotted, faint)
	vec2 gl = abs(w - 256.0 * floor(w / 256.0 + 0.5)) * ppt;
	float line = step(min(gl.x, gl.y), px * 0.5 + 0.01) * step(0.5, fract(float(pix.x + pix.y) * 0.25));
	col = mix(col, paper_burn.rgb, line * 0.35);
	return col;
}

// lane sun-l5 LK7 map relief (look-pass #7: 1 texel per tile, stair-step coasts, flat blobs, no relief).
// Region textures only: the 4 tiles around the pixel. Coasts: the bilinear wetness (+ fine noise) picks water
// or land, so a coast runs between tile centres instead of along their edges; shallows lighten next to land.
// Relief: a height per terrain id (mountain/rock/forest jittered per tile) shaded from the north-west, plus a
// soft mottle so a biome isn't one flat colour. Any never-blitted tile (255) around: the plain tile (fog edge).
uniform bool relief = true;

float relief_wet(float id) {
	return (id == 4.0 || id == 36.0) ? 1.0 : 0.0;   // WATER, OCEAN_DEEP
}

float relief_h(float id, float hs) {
	if (id == 4.0 || id == 36.0) { return 0.0; }
	if (id == 5.0) { return 0.85 + 0.3 * hs; }                        // mountain: peaks, not a blob
	if (id == 2.0 || id == 8.0) { return 0.5 + 0.12 * hs; }           // rock, boulder
	if (id == 1.0 || id == 7.0 || id == 15.0) { return 0.34 + 0.07 * hs; }   // forest, bushes
	if (id == 3.0) { return 0.16; }                                    // sand
	return 0.28;
}

// The corner to draw: 0..3 = NW NE SW SE of the 4 tiles around the pixel (ids and weights w in that order), its id,
// the wetness ws (>= 0.5 = water here) and how many corners are wet. t = the pixel in texel space (tile centres whole).
// The samplers stay in fragment(): the shader compiler can't pass a built-in one (TEXTURE) down a second call.
void relief_pick(vec4 ids, vec4 w, vec2 t, bool edge, out float corner, out float id, out float ws, out float nwet) {
	vec4 wet = vec4(relief_wet(ids.x), relief_wet(ids.y), relief_wet(ids.z), relief_wet(ids.w));
	ws = dot(w, wet);
	nwet = wet.x + wet.y + wet.z + wet.w;
	if (!edge && nwet > 0.0 && nwet < 4.0) {
		ws += (vnoise(t, 1.3) - 0.5) * 0.3;     // a corner (0 or 1) can't flip: the noise only bends the middle
	}
	vec4 sc = w;                                 // edge: the nearest tile, as before
	if (!edge) {
		sc = w + 2.0 * (1.0 - abs(wet - step(0.5, ws)));
	}
	corner = 0.0;
	id = ids.x;
	float best = sc.x;
	if (sc.y > best) { best = sc.y; corner = 1.0; id = ids.y; }
	if (sc.z > best) { best = sc.z; corner = 2.0; id = ids.z; }
	if (sc.w > best) { corner = 3.0; id = ids.w; }
}

// The land's light: heights shaded from the north-west, plus the soft mottle.
float relief_shade(vec4 ids, vec4 w, vec2 f, vec2 i0, vec2 i1) {
	vec4 hs = vec4(hashf(ivec2(int(i0.x), int(i0.y))), hashf(ivec2(int(i1.x), int(i0.y))), hashf(ivec2(int(i0.x), int(i1.y))), hashf(ivec2(int(i1.x), int(i1.y))));
	float ha = relief_h(ids.x, hs.x);
	float hb = relief_h(ids.y, hs.y);
	float hc = relief_h(ids.z, hs.z);
	float hd = relief_h(ids.w, hs.w);
	float s = mix(hb - ha, hd - hc, f.y) + mix(hc - ha, hd - hb, f.x);   // rises to the SE = faces the NW light
	return (1.0 + clamp(s * 0.45, -0.3, 0.22)) * (0.97 + 0.06 * dot(w, hs));   // * the soft mottle
}

void fragment() {
	float fade = COLOR.a;   // lane qol: the node's modulate (the zoom -> map slide fades the whole map in)
	if (mode == 0 && relief && TEXTURE_PIXEL_SIZE.y < TEXTURE_PIXEL_SIZE.x * 0.75) {
		// lane sun-l5 LK7: the 4 tiles around the pixel (texel space: rows 0..255 = the terrain half)
		vec2 tps = TEXTURE_PIXEL_SIZE;
		vec2 t = UV / tps - 0.5;
		vec2 i0 = clamp(floor(t), vec2(0.0), vec2(255.0));
		vec2 i1 = min(floor(t) + 1.0, vec2(255.0));
		vec2 f = clamp(t - floor(t), 0.0, 1.0);
		vec4 w = vec4((1.0 - f.x) * (1.0 - f.y), f.x * (1.0 - f.y), (1.0 - f.x) * f.y, f.x * f.y);
		vec4 ids = floor(vec4(texture(TEXTURE, (i0 + 0.5) * tps).r, texture(TEXTURE, (vec2(i1.x, i0.y) + 0.5) * tps).r,
			texture(TEXTURE, (vec2(i0.x, i1.y) + 0.5) * tps).r, texture(TEXTURE, (i1 + 0.5) * tps).r) * 255.0 + 0.5);
		bool edge = max(max(ids.x, ids.y), max(ids.z, ids.w)) > 250.0;
		float corner;
		float id;
		float ws;
		float nwet;
		relief_pick(ids, w, t, edge, corner, id, ws, nwet);
		vec2 pick = vec2(mod(corner, 2.0) > 0.5 ? i1.x : i0.x, corner > 1.5 ? i1.y : i0.y);
		float bio = min(texture(TEXTURE, (pick + 0.5) * tps + vec2(0.0, 0.5)).r * 255.0, 31.0);
		COLOR = texture(palette, vec2((id + 0.5) / 256.0, (bio + 0.5) / 32.0));
		if (!edge && id <= 250.0) {
			if (ws >= 0.5) {
				COLOR.rgb *= 1.0 + 0.22 * clamp((0.9 - ws) / 0.4, 0.0, 1.0) * step(nwet, 3.5);   // shallows: lighter within a tile of land
			} else {
				COLOR.rgb *= relief_shade(ids, w, f, i0, i1);
			}
		}
	} else if (mode == 0) {
		float id = texture(TEXTURE, UV).r * 255.0;
		// A region texture is 256 x 512: terrain ids on top (drawn as the region's rect), the tile's biome id
		// below; the biome picks the palette row (row 0 = TEMPERATE = the plain terrain colours). A square
		// texture (the deposit layer, tests) has no biome half: row 0.
		float b = 0.0;
		if (TEXTURE_PIXEL_SIZE.y < TEXTURE_PIXEL_SIZE.x * 0.75) {
			b = min(texture(TEXTURE, UV + vec2(0.0, 0.5)).r * 255.0, 31.0);
		}
		COLOR = texture(palette, vec2((id + 0.5) / 256.0, (b + 0.5) / 32.0));
	} else {
		// block-snapped world position (pixel-art dither blocks anchored to the world)
		// Blocks on the screen's pixel grid (block0 = the world-anchored offset, rounded on the CPU): from
		// world coords a pixel centre can sit exactly on a block edge (e.g. hero-centred at 3 px per tile),
		// and float error then rounded each quad its own way: a 1-block phase step at quad edges.
		vec2 bp = block0 + floor(lpos / px);
		ivec2 pix = ivec2(int(bp.x), int(bp.y));
		vec2 ws = (bp + 0.5) * px / ppt;
		vec2 f;
		if (TEXTURE_PIXEL_SIZE.x > 0.5) {
			// a 1x1 texture: one uniform state over this chunk run's whole filter reach
			f = texture(TEXTURE, vec2(0.5)).rg;
		} else {
			// the fog image sampled at the block centre (uv_per_tile: the region's 256 tiles span 64 of its
			// 66 texels): 4 LINEAR taps half a cell apart, averaged: a rounder field than plain bilinear
			// (no cell sawtooth)
			vec2 uv = UV + (ws - wpos) * uv_per_tile;
			vec2 h = vec2(0.5 / 66.0);
			f = (texture(TEXTURE, uv + vec2(-h.x, -h.y)).rg + texture(TEXTURE, uv + vec2(h.x, -h.y)).rg
				+ texture(TEXTURE, uv + vec2(-h.x, h.y)).rg + texture(TEXTURE, uv + h).rg) * 0.25;
		}
		float dith = bayer4(pix);
		// explored edge: the cell field nudged by world noise so it reads as a drawn coast, not 4-tile cells.
		// Distances are in field units (0 -> 1 over one 4-tile cell): rim widths in px, capped to the field.
		// The noise moves the field by at most +-0.25, so away from the edge it can't change the side:
		// field 0 = deep fog (d >= 0.25: past the burn rim, w_burn <= 0.26 leaves burn < 0.01, under every
		// dither threshold), field >= 0.76 = explored. Only the band between pays for the noise.
		float d;
		if (f.r <= 0.0) {
			d = 1.0;
		} else if (f.r >= 0.76) {
			d = -1.0;
		} else {
			float e = f.r + (vnoise(ws, 11.0) - 0.5) * 0.36 + (vnoise(ws, 3.0) - 0.5) * 0.14;
			d = 0.5 - e;                                     // > 0 on the fog side
		}
		if (d > 0.0) {
			vec3 col = parchment(ws, pix, dith);
			if (d < 0.5) {
				float fpx = 1.0 / (4.0 * ppt);               // field units per screen px
				float w_ink = min(px * fpx, 0.08);           // deep fog (field 0) is d >= 0.25: rims stay at the edge
				float w_burn = min(px * 7.0 * fpx, 0.26);
				float burn = 1.0 - smoothstep(w_ink, w_burn, d);
				col = mix(col, paper_burn.rgb, burn * 0.85);   // lane sun-l5 LK7: a soft burn
				col = mix(col, ink.rgb, step(d, w_ink) * 0.9);
			}
			COLOR = vec4(col, 1.0);
		} else {
			// explored: remembered cells washed toward the paper, live cells untouched (alpha 0: skipped)
			float rem = 1.0 - smoothstep(0.3, 0.7, f.g);
			float a = rem * faded.a;   // lane sun-l5 LK7: a soft wash
			if (a <= 0.01) {
				discard;
			}
			COLOR = vec4(faded.rgb, a);
		}
	}
	if (env != 0 && COLOR.a > 0.0) {
		COLOR.rgb = min(COLOR.rgb, vec3(1.0));     // bright ground can pass white: cut it first, as the screen did before the tint
		if ((env & 2) != 0) {
			// east to west the world repeats; north and south of it there is nothing to blend with
			vec4 w = textureLod(wx_tex, vec2(v_wx.x, clamp(v_wx.y, 0.0125, 0.9875)), 0.0);   // half a cell of 40
			COLOR.rgb = mix(COLOR.rgb, w.rgb, w.a);
		}
		if ((env & 4) != 0) {
			COLOR.rgb *= v_sun;
		} else if ((env & 1) != 0) {
			COLOR.rgb *= textureLod(sun_lut, vec2(v_sun.x, 0.5), 0.0).rgb;
		}
	}
	COLOR.a *= fade;
}
