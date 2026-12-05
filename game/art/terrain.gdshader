shader_type canvas_item;
// Code-drawn terrain with smooth autotiled transitions, in ONE pass per map/chunk.
// TEXTURE = an R8 map of terrain ids (one texel per tile; value = Defs.Terrain id).
// Every pixel looks at its tile and the 8 neighbours. A neighbour with a higher priority
// spills `spread` px (+ edge noise) into this tile, with a 1 px outline in its edge colour and a
// small drop shadow on the lower terrain. Water gets an animated foam band and moving glints;
// mountain tiles above a non-mountain tile become a cliff face. Pixels are quantised to the
// 32 px/tile art grid at zoom >= 1 (crisp); below 1x the ground is mip-sampled (strategy view).

uniform sampler2DArray ground : filter_nearest_mipmap, repeat_enable;
uniform int layer_of[16];          // terrain id -> ground layer
uniform float prio[16];            // terrain id -> stacking priority (higher spills over lower)
uniform float spread[16];          // px a terrain spills into lower neighbours
uniform float wobble[16];          // px of edge noise
uniform vec4 edge_col[16];         // outline colour of a terrain's edge
uniform int water_id = 4;
uniform int mountain_id = 5;
uniform int cliff_layer = 10;
uniform vec2 origin_tiles = vec2(0.0); // world tile of the map's top-left (noise continuity)
uniform float zoom = 2.0;              // camera zoom (screen px per art px)
uniform vec4 foam_col : source_color = vec4(0.92, 0.98, 0.96, 1.0);
uniform vec4 shallow_col : source_color = vec4(0.34, 0.70, 0.81, 1.0);
uniform vec4 shadow_col : source_color = vec4(0.16, 0.09, 0.24, 0.30);
uniform vec4 cliff_top_col : source_color = vec4(0.73, 0.67, 0.66, 1.0);
uniform vec4 ink : source_color = vec4(0.11, 0.09, 0.16, 1.0);

const float TILE = 32.0;
const float PERIOD = 4096.0;   // noise period in px; divides the world width in px -> seamless wrap

uint hash_u(uvec2 p) {
	uint h = p.x * 1597334677u ^ p.y * 3812015801u;
	h ^= h >> 16u; h *= 2246822519u; h ^= h >> 13u; h *= 3266489917u; h ^= h >> 16u;
	return h;
}
float hash(vec2 p) {
	vec2 q = mod(p, PERIOD);
	return float(hash_u(uvec2(q)) & 65535u) / 65535.0;
}
float vnoise(vec2 p, float cell) {
	vec2 g = p / cell;
	vec2 i = floor(g);
	vec2 f = fract(g);
	f = f * f * (3.0 - 2.0 * f);
	float pc = PERIOD / cell;
	vec2 i0 = mod(i, pc);
	vec2 i1 = mod(i + 1.0, pc);
	float a = hash(i0 * 7.0 + vec2(13.0, 0.0));
	float b = hash(vec2(i1.x, i0.y) * 7.0 + vec2(13.0, 0.0));
	float c = hash(vec2(i0.x, i1.y) * 7.0 + vec2(13.0, 0.0));
	float d = hash(i1 * 7.0 + vec2(13.0, 0.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// TEXTURE is only visible inside fragment(), so the id lookup is a macro.
#define id_at(t) int(texelFetch(TEXTURE, clamp((t), ivec2(0), ivec2(map_tiles) - 1), 0).r * 255.0 + 0.5)

uniform int mirror_mask = 0;          // bit per layer: 64 px cells may be mirrored (breaks tiling)

vec4 ground_px(int layer, vec2 wpx, float lod) {
	vec2 uv = wpx / 64.0;   // materials are 64 px squares
	if (lod <= 0.0) {
		vec2 l = floor(mod(wpx, 64.0));
		if (((mirror_mask >> layer) & 1) == 1) {
			uint h = hash_u(uvec2(mod(floor(wpx / 64.0), PERIOD / 64.0)) + uvec2(7u, 3u));
			if ((h & 1u) == 1u) l.x = 63.0 - l.x;
			if ((h & 2u) == 2u) l.y = 63.0 - l.y;
		}
		return textureLod(ground, vec3((l + 0.5) / 64.0, float(layer)), 0.0);
	}
	return textureLod(ground, vec3(uv, float(layer)), lod);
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
	float land_d = 1e6;     // water: px to the nearest land edge
	bool cliff_spill = false;
	// Fast path (most pixels): all 8 neighbours are the same terrain -> no edges, no edge noise.
	bool uniform = true;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			if (id_at(t + ivec2(dx, dy)) != own) uniform = false;
		}
	}
	float n1 = uniform ? 0.5 : vnoise(wpx, 5.0);
	float n2 = uniform ? 0.5 : vnoise(wpx + 311.0, 2.5);
	for (int dy = -1; dy <= 1; dy++) {
		if (uniform) break;
		for (int dx = -1; dx <= 1; dx++) {
			if (dx == 0 && dy == 0) continue;
			int n = id_at(t + ivec2(dx, dy));
			float d = box_dist(f, vec2(float(dx), float(dy)));
			if (own == water_id && n != water_id) {
				land_d = min(land_d, d - (spread[n] + wobble[n] * (n1 * 0.75 + n2 * 0.25 - 0.5)));
			}
			if (prio[n] <= prio[own]) continue;
			float reach = spread[n] + wobble[n] * (n1 * 0.75 + n2 * 0.25 - 0.5);
			if (n == mountain_id && dy == -1 && dx == 0) reach += 12.0;   // cliff wall hangs into the tile below
			float inside = reach - d;
			if (inside > 0.0) {
				if (prio[n] > bp) {
					best = n; bp = prio[n]; depth = inside;
					cliff_spill = (n == mountain_id && dy == -1);
				} else if (n == best) {
					if (inside > depth) { depth = inside; cliff_spill = cliff_spill || (n == mountain_id && dy == -1); }
				}
			} else if (dy <= 0 && -inside < 3.0 && own != water_id) {
				shade = max(shade, 1.0 - (-inside) / 3.0);
			}
		}
	}

	vec4 col;
	if (best == own) {
		col = ground_px(layer_of[own], wpx, lod);
		if (own == water_id) {
			// shallows near land, animated foam band, drifting glints
			float sh = clamp(1.0 - land_d / 14.0, 0.0, 1.0);
			col = mix(col, shallow_col, step(0.5, sh) * 0.55);
			float wave = 2.0 + 1.5 * sin(TIME * 1.7 + (wpx.x + wpx.y) * 0.045);
			if (land_d < wave) col = foam_col;
			else if (land_d < wave + 1.0) col = mix(col, foam_col, 0.35);
			if (lod <= 0.0) {   // strategy zoom: calm water (glints would turn into noise)
				float ring = 6.0 + 2.0 * sin(TIME * 1.1 + wpx.x * 0.03);
				if (abs(land_d - ring) < 0.5 && hash(floor(wpx / 2.0)) > 0.35) col = mix(col, foam_col, 0.55);
				vec2 gp = floor((wpx + vec2(TIME * 6.0, TIME * 2.0)) / 3.0);
				float g = hash(gp + floor(TIME * 0.7));
				if (g > 0.993) col = mix(col, foam_col, 0.8);
			}
		} else if (own == mountain_id && id_at(t + ivec2(0, 1)) != mountain_id) {
			// cliff face on the south edge: plateau above, rock wall below
			float top = 8.0 + 3.0 * (n1 - 0.5) * 2.0;
			float y = f.y * TILE;
			if (y > top + 1.0) {
				col = ground_px(cliff_layer, wpx, lod);
				col.rgb *= mix(1.0, 0.74, clamp((y - top) / 24.0, 0.0, 1.0));
			} else if (y > top) col = ink;
			else if (y > top - 2.0) col = cliff_top_col;
		}
		col.rgb = mix(col.rgb, shadow_col.rgb, shade * shadow_col.a);
	} else {
		if (cliff_spill) {
			col = ground_px(cliff_layer, wpx, lod);
			col.rgb *= mix(0.74, 0.6, clamp(f.y * 2.0, 0.0, 1.0));
		} else {
			col = ground_px(layer_of[best], wpx, lod);
		}
		if (depth <= 1.0 && lod <= 0.0) col = edge_col[best];
		else if (depth <= 2.0 && lod <= 0.0 && best != mountain_id) col.rgb = mix(col.rgb, edge_col[best].rgb, 0.35);
	}
	// large-scale tone drift (sunny / shady patches) so no two screens look tiled
	if (best != water_id) {
		float mv = vnoise(wpx + vec2(1000.0), 160.0) * 0.7 + vnoise(wpx + vec2(37.0), 48.0) * 0.3;
		col.rgb *= mix(vec3(0.93, 0.95, 0.99), vec3(1.05, 1.04, 0.96), mv);
	}
	COLOR = vec4(col.rgb, 1.0);
}
