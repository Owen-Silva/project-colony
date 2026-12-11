# Biomes contract (gen 2)

Owner: lane BIO-CORE. Source of truth for every biome lane (BIO-GEN, BIO-VIEW, ART-START-1..4, BIO-MAP,
BIO-LIFE, BIO-CLIMATE, BIO-FARM, BIO-VOLC, SPACE-*, ALIEN-A/B/C). Plan: `research/biomes-planets.md`.
Code: `sim/biomes/biome_defs.gd` (data, `Biomes`), `sim/biomes/climate.gd` (`Climate`, the generator).
Pinned by `tests/test_biomes_core.gd` (golden digests, no-float scan, rule sweep, cost).

## 1. Two layers per tile

- **Terrain byte** (`Defs.Terrain`, 16 ids) stays functional and unchanged: every gameplay check (PASSABLE,
  gather, build, farm, path, LOS) keeps reading it.
- **Biome byte** (this contract) says which climate a tile sits in. It changes looks, species, crops and rule
  tables, never passability. A gen 1 world has biome `TEMPERATE` (0) on every tile.

## 2. Biome ids (stable: never renumbered, never reused; new biomes append at 27+)

| id | const | name | pool | map colour | | id | const | name | pool | map colour |
|---|---|---|---|---|---|---|---|---|---|---|
| 0 | TEMPERATE | Temperate | earth | `0x5e9c44` | | 14 | FUNGAL | Fungal | alien | `0x8c5ca6` |
| 1 | SAVANNA | Savanna | earth | `0xc8a64a` | | 15 | CRYSTAL | Crystal | alien | `0x96cfe0` |
| 2 | DESERT | Desert | earth | `0xe2c58a` | | 16 | GLOAM | Gloam forest | alien | `0x2c3c5e` |
| 3 | JUNGLE | Jungle | earth | `0x2e7a3a` | | 17 | RUST | Rust flats | alien | `0x9c4a2a` |
| 4 | SWAMP | Swamp | earth | `0x55664a` | | 18 | SALT | Salt flats | alien | `0xeae6dc` |
| 5 | TAIGA | Taiga | earth | `0x3a5e4c` | | 19 | BONE | Bone plains | alien | `0xd6caae` |
| 6 | TUNDRA | Tundra | earth | `0xa8b4a6` | | 20 | FLOATSTONE | Floatstone | alien | `0x8a92aa` |
| 7 | HIGHLANDS | Highlands | earth | `0x86687a` | | 21 | CAUSTIC | Caustic fen | alien | `0x9cb83a` |
| 8 | VOLCANIC | Volcanic | earth | `0x4a3434` | | 22 | CORAL | Coral reach | alien | `0xe08a7a` |
| 9 | BADLANDS | Badlands | earth | `0xb6603e` | | 23 | TITAN | Titan meadow | alien | `0x5a8c6a` |
| 10 | STEPPE | Steppe | earth | `0xa8a464` | | 24 | GEYSER | Geyser fields | alien | `0x7aa2aa` |
| 11 | AUTUMN | Autumn woods | earth | `0xc4703a` | | 25 | AMBER | Amber forest | alien | `0xd29c3a` |
| 12 | BAMBOO | Bamboo grove | earth | `0x7aa848` | | 26 | BARREN | Barren | other | `0x7a7470` |
| 13 | BLOSSOM | Blossom highland | earth | `0xe0a2b8` | | | | | | |

`Biomes.COUNT = 27`. `Biomes.EARTH_POOL` = ids 0-13, the **locked** start pool: gen 2 goes live only when all
14 have art, and changing this list (or any rule below) is gen 3. Map colours are `0xRRGGBB` ints (no floats in
sim); `Biomes.map_rgb(b)` returns one. The six single themes (ocean, ice, mono-biome, lava, barren/airless, gas
giant) are planet kinds (SPACE-CORE), not biome ids; mono-biome and barren planets use these ids.

## 3. Climate (integer, 16.16 fixed point, `ONE = 65536`)

**Inputs** per tile: wrapped tile x, tile y, the terrain byte, and optionally a quantised elevation
`e_q = int(e * 65536)` from `_classify`'s own `e` (BIO-GEN computes it; the sim never uses it).

- `t` (temperature) = (6 x latitude + 4 x stretch(fbm_t, 9)) / 10, latitude = `ONE - |2y - H| * ONE / H`.
- `m` (moisture) = stretch(fbm_m, 10). `stretch(v, k) = clamp(ONE/2 + (v - ONE/2) * k / 4, 0, ONE - 1)`.
- fbm = 4 octaves of integer value noise, cells 1024 / 512 / 256 / 64 tiles, weights 8 / 4 / 2 / 1, `/ 15`;
  lattice `_ihash(ix mod period, iy, salt) & 0xffff`, smoothstep fade, wraps east-west by `period = W / cell`.
- Climate is evaluated on an **8-tile corner grid**, integer bilinear per tile inside each 8 x 8 block.
- **Lapse** (high ground is colder): a high tile reads the band one colder, `lt = max(tb - 1, 0)`. It is folded
  into the high-ground LUT, so the per-tile work is one table read (a smooth lapse cost 0.4 ms/chunk with `e_q`).
- **Outputs**: temperature band `tb = clamp(t * 6 >> 16, 0, 5)` (cold -> hot), moisture band
  `mb = clamp(m >> 14, 0, 3)` (dry -> wet), cell `tb * 4 + mb` (0-23), and the biome byte per tile.

**Whittaker table** (rows tb 0-5, columns mb 0-3, dry -> wet):

| tb | dry | | | wet |
|---|---|---|---|---|
| 0 polar | TUNDRA | TUNDRA | TUNDRA | TUNDRA |
| 1 cold | STEPPE | TAIGA | TAIGA | TAIGA |
| 2 cool | STEPPE | TEMPERATE | AUTUMN | SWAMP |
| 3 mild | SAVANNA | TEMPERATE | TEMPERATE | BAMBOO |
| 4 warm | BADLANDS | SAVANNA | TEMPERATE | JUNGLE |
| 5 hot | DESERT | DESERT | JUNGLE | JUNGLE |

**Overrides** (precedence: hotspot > high ground > shore > climate cell):
- **High ground** = ROCK/MOUNTAIN (or `e_q > HIGH_E`, 0.22, when BIO-GEN passes it). Picked by the *lapsed* band
  `lt`: lt 0-1 HIGHLANDS, lt 2-3 BLOSSOM, lt 4 BADLANDS (`HIGH_BY_TB`, index 5 unused). FLOATSTONE, when in the
  set, takes every high tile of lt 1-4.
- **Shore** = SAND tiles: CORAL when in the set and tb >= 3 and mb >= 1; else SALT when in the set and mb <= 1.
- **Hotspots** = discs in 512-tile cells: a cell has one when `_ihash(cx, cy, s_v) % 100 < 30`; centre
  `(cx * 512 + 192 + (h >> 8) % 128, cy * 512 + 192 + (h >> 17) % 128)`, radius `64 + (h >> 3) % 128`; covers every
  tile but WATER. Biome VOLCANIC; GEYSER instead when GEYSER is in the set and VOLCANIC is not (or bit
  `(h >> 24) & 1` when both are).
- An override whose biome is **not in the planet's set** falls back to the plain climate biome of the lapsed cell `lt * 4 + mb`.

**Remap.** Each planet builds three 24-entry LUTs (`lut` plain, `lut_hi` high, `lut_sh` shore). A Whittaker cell
whose biome is not in the set goes to the **nearest set biome by climate centre**, measured from the cell's own
centre `((2 tb + 1) ONE / 12, (2 mb + 1) ONE / 8)`, squared distance, ties to the lower id. Override-only biomes
(HIGHLANDS, BLOSSOM, VOLCANIC, FLOATSTONE, GEYSER; BADLANDS has a climate cell and a centre) have no centre and are never remap targets.

## 4. Start set (home planet, 14-pool)

**BIO-WIDE (save v7, Owen 2026-12-10).** New gen 2 home planets roll `Climate.roll_start_set_wide(seed)`: a
Fisher-Yates shuffle of `EARTH_POOL` (`j = _ihash(seed, 180 + i, 991) % (i + 1)`, i = 13 .. 1), the first
`k = 8 + _ihash(seed, 177, 991) % 7` (8-14) ids, then TEMPERATE (only when rolled) moved to slot 0. Temperate is NOT
forced and there is no cold / warm / dry / wet guarantee; placement stays latitude-led (the luts' nearest-cell
fallback covers any set). The set is saved as `"biomes"` (hex); a gen 2 save without it (v6 and older) loads the
frozen roll 1 below, so its terrain and biomes never move. **Landing** (find_landing, Player.pick_landing): any rolled
biome except `Biomes.LAND_HARSH` (desert, tundra, volcanic, badlands); the 129 x 129 share rule counts these mild
tiles. Renderer note: since lane biome-render every rolled biome draws its own recipe's art, slot 0 included when it
is not temperate (material rows, section 7).

Roll 1 (FROZEN; every pre-v7 gen 2 save and `Climate.new(seed)` without a set):
- `h = _ihash(seed, 77, 991)`, `k = 4 + h % 3` (4-6 biomes).
- Slot 0 TEMPERATE (always). Slot 1 cold: `[TAIGA, TUNDRA, STEPPE][(h >> 4) % 3]`. Slot 2 warm:
  `[SAVANNA, DESERT, JUNGLE, BADLANDS, BAMBOO][(h >> 6) % 5]`. Then `i = 0, 1, ...`:
  `EARTH_POOL[_ihash(seed, 78 + i, 991) % 14]`, skipping duplicates, until `k` (at most 64 draws, then ascending
  ids). **The order is the material slot order.**
- **Landing** (roll 1 era): the landing tile's biome had to be TEMPERATE; BIO-WIDE widened it to any mild biome (above).
- Home planet = palette variant 0 everywhere, flora mix 0, climate offsets 0, `mods = 0`.
- Pinned by the sweep on seeds 1-50: every set biome covers >= 2% of sampled land, and TEMPERATE covers
  >= 15% of land in the landing band `|y - H/2| < H/8`. Tuned result (step 256 and 128): 0 seeds fail; lowest
  pool coverage desert 2.5%, jungle 4.2%, then >= 4.9%; landing-band temperate >= 24.2%.

## 5. Determinism

- `sim/biomes/*` is **integer only**: no float, no float literal, no `Vector2`/`Vector3`, no `sin`/`sqrt`/`pow`/
  `floor`/`lerp`, no `randf`/`randi`/`RandomNumberGenerator`/`Time`/`OS`. A source scan in the test fails on any.
- No global RNG. Every roll is `WorldGen._mix` / `WorldGen._ihash` of the surface seed and a fixed salt.
- **Salts**: world_gen owns 1-99; biomes own 100-399 (fbm_t `_mix(seed, 101 + i)`, fbm_m `_mix(seed, 201 + i)`,
  hotspots `_mix(seed, 301)`, start set `_ihash(seed, 77|78+i, 991)`); planet params 400-499 (BIO-GEN/SPACE).
- **Surface seed**: home planet = the world seed; any other body `_mix(world_seed, body_id)` (body id =
  system * 32 + slot, SPACE-CORE).
- The biome byte is derived data: never saved, never in `state_hash`; recomputed from (seed, gen, params).

## 6. What "gen 2" freezes

Once gen 2 ships, these are frozen for every gen 2 world (any change = gen 3, old worlds keep gen 2 code):
the 27 ids and their order, EARTH_POOL, the climate formula and every constant in sections 3-4 (octaves,
weights, stretches, salts, grid 8, lapse, the Whittaker table, overrides, hotspot rule, remap rule), the
start-set roll, and the golden digests in `tests/test_biomes_core.gd`. Gen 1 terrain is frozen separately by
BIO-GEN's golden terrain digest. Free to change at any time: map colours, names, art, per-biome rule tables
(section 9), and performance work that keeps the digests.

## 7. Material ids (view only; plan option B; rows since lane biome-render)

- Material ids are view only: never saved, never hashed, rebuilt from the set on every load.
- **Rows, not slots.** `game/art/biome_bake.gd` gives each planet up to 15 material rows:
  - **Row 0** = ids **0-15**, the shared terrain ids with temperate looks. The edit kinds DIRT/GRAVEL/FARMLAND/CROP/RIPE
    share one look per planet.
  - Row 0 also draws TEMPERATE wherever it sits in the set, the ice beyond the poles, unknown ids and any biome
    past the cap.
  - **Rows 1-14**: each distinct non-temperate biome of the set, in slot order, gets the next row. Its ids are
    **16 + 8 x (row - 1) + kind** (`Biomes.mat_id(row, terrain)`), so there are **128 ids** (`TM.MAT_COUNT`).
    A full 14-biome Earth set fits with one row spare.
- **Lookups:** `Planet.row_of[biome id]` gives the row and `Planet.mat(row, terrain)` the id; the chunk renderer
  and the object layer go through these.
- **Old saves and gen 1 are unchanged.** A set with TEMPERATE in slot 0 has row == slot, so it draws exactly as
  before. A set without temperate (e.g. bamboo in slot 0) draws its slot-0 biome in row 1 with its own recipe.
  A biome with no recipe keeps its row and draws row 0's looks.
- `Biomes.MAX_SET = 7` is legacy and unused. The start-set roll draws 8-14 biomes, and the renderer's cap is the
  15 rows above.
- Kinds (`Biomes.Kind`):
  - 0 OPEN (GRASS, BUSH*, BOULDER, STUMP), 1 FOREST, 2 ROCK, 3 SHORE (SAND), 4 WATER, 5 HIGH (MOUNTAIN), 6 ICE,
    7 SPARE (lava or brine).
  - `Biomes.kind_of(terrain)` gives the kind; edit kinds return -1 (shared look).
- **Shader** (`terrain.gdshader`):
  - The id map is R8. Bit 7 means deep ocean, so the id is `& 127`.
  - Water and high ground are per-id bit masks of four 32-bit words (`water_lo/hi/lo2/hi2`,
    `high_lo/hi/lo2/hi2`), which replaced BIO-VIEW's `kind_of[]` array.
  - The per-layer mirror flags are 4 words (`mirror_mask`, `_hi`, `_2`, `_3`).
  - The per-row cliff/foam arrays `bio_*` have 14 entries, one per row 1-14.

## 8. Art-recipe interface (ART-START lanes export this; taken from the approved sample)

Each recipe file (`game/art/recipes/biomes_dry|wet|cold|mild.gd`, later `alien_*.gd`) keeps the sample's two
exports and adds one:
- `static func build(s, seed: int) -> void` - adds grounds `s.add_ground("<biome>_<name>", 64x64 tileable
  Image)` and sprites `s.add("bio/<biome>/<name>", img, foot_origin)` (+ `"<name>.shadow"`), where `<biome>` is
  `Biomes.key(b)` (lower-case: temperate, savanna, desert, jungle, swamp, taiga, tundra, highlands, volcanic,
  badlands, steppe, autumn, bamboo, blossom, ...).
- `static func panels() -> Array` - the sample's PANEL CONTRACT, unchanged (contact sheets and shots).
- **new** `static func grounds(b: int) -> Dictionary` - `Biomes.Kind` -> `[ground layer name, priority,
  spread, wobble, edge Color]` (the `terrain_material.gd look()` row), for kinds the biome restyles; a missing
  kind uses slot 0's look. Plus `static func variants(b: int) -> Dictionary` - `{"foliage": n, "ground": n,
  "water": n}` (n = 3-4 curated ramps per channel; variant 0 = the sample look) and
  `static func build_variant(s, seed: int, b: int, pal: int) -> void` (pal = the 6-bit slot value of section 10).

## 9. Per-biome rule tables (data in `biome_defs.gd`, free to tune; owners in brackets)

`CROP` growth % by crop (BIO-FARM; `Biomes.fertility(b)` is BIO-FARM's to add), `COLD_GRACE` per mille and
damage multiplier (BIO-CLIMATE), `DEPOSIT` iron/coal/copper per mille (BIO-GEN), `FOREST_DT` forest-threshold
offset and `RIVER_PM` (BIO-GEN), `STORM` kind (BIO-CLIMATE), `GRAZER`/`PREDATOR` species keys (BIO-LIFE).

## 10. Hooks for later lanes

- **PlanetParams v2** (`Biomes.PARAMS_FIELDS`; BIO-GEN stores it, SPACE-CORE rolls it): `biomes` (1-7 ids, order =
  slots), `pal` (per slot 6 bits: foliage bits 0-1, ground 2-3, water 4-5), `sky` 0-3, `flora` (mix 0-2,
  density -1/0/+1), `warmth` -2..2, `moist` -1..1, `water` -1..1 (band offsets), `mods`.
- **mods** 15 bits, 0 = neutral: day 0-1 (normal/short/long), suns 2-3 (one/twin/red), moons 4-5
  (none/1-2/many/ringed), gravity 6-7 (normal/low/high), air 8-9 (normal/thin/toxic), weather 10-11
  (normal/calm/stormy), deposits 12-13 (normal/poor/rich), tidal 14. **Always 0 on the home planet**;
  `Biomes.mod_get(mods, field)`.
- **System families**: `hs = _mix(seed, sys)`; native life = 1-2 alien biomes weighted x4 from
  `Biomes.NATIVE_LIFE[family]` (`Biomes.FAMILY_COUNT = 4`, star class order red dwarf / yellow / white /
  binary); moons inherit the parent's palette family and sky.

## 11. Who may change what

| Lane | May | May not |
|---|---|---|
| BIO-CORE | everything in `sim/biomes/*` before gen 2 ships | game files, other sim files |
| BIO-GEN | call `Climate`; pass `e_q`; add PlanetParams storage, save `gen`, landing rule | ids, sections 3-6 (ask BIO-CORE) |
| ART-START-1..4 | their recipe file; append ramps to `palette.gd` (one lane merges) | ids, keys, the interface in 8 |
| BIO-VIEW | the material table, shader `kind[]`, bake | the id scheme in 7 |
| BIO-FARM / LIFE / CLIMATE | their rows in section 9; add helpers to `biome_defs.gd` | climate, ids |
| SPACE-* | roll PlanetParams, families, `NATIVE_LIFE` weights | the home planet's neutral params |
| ALIEN-A/B/C | `alien_rules.gd`, alien rows in 9 | the alien ids, centres (gen 3) |

## 12. BIO-GEN API (lane BIO-GEN; since lane bio-int new game worlds are gen 2, old worlds stay gen 1)

- **Generation version** `gen_ver` (int). **1** = today's terrain, frozen bit-identical forever (pinned by
  `GOLD_TERRAIN` in `tests/test_biomes_core.gd` and the per-seed gen 1 pins in `tests/test_biomes_gen.gd`).
  **2** = biomes. `WorldGen.new(seed, gen_ver := 1)`, `World.new(seed, gen_ver := 1)`. `world.gen` stays the
  WorldGen object (`world.gen.seed`, `world.gen.terrain_at` unchanged); the version is `world.gen_ver`
  (== `world.gen.gen_ver`).
- **Which gen a new world gets** (lane bio-int, v0.2.0). The game's Create New World lands gen 2: `game/main.gd`
  `new_sim(seed, difficulty, citizens, gen := Sim.GEN_GAME)` (`Sim.GEN_GAME` = 2) serves single player, New World to
  Host and the dedicated server. `Sim.new_game(seed, sx, sy, gen := 0)` builds `World.new(seed, gen)`, or
  `Sim.gen_new_worlds` (static int, default **1**) when no gen is passed, so the sim tools, tests, fixtures and the
  bench keep the frozen gen 1 worlds. The boot world (`--seed`, `--bench`, shots) is gen 1 unless `--worldgen=2`.
  The `/worldgen` chat command and the `COLONY_WORLDGEN` env switch are gone. A world keeps its gen for life; a
  multiplayer joiner builds the host's world from the host's save text, so it always gets the host's gen.
- **Save.** `Sim.to_dict` writes `"gen"` on every save; `from_dict` reads `d.get("gen", 1)` (missing = gen 1, so
  every older save loads as gen 1). `SaveSystem.SAVE_VERSION` 6 (the v5 -> v6 step adds nothing). The gen is not in
  `state_hash`; biome bytes are never saved. A join snapshot is a `to_dict`, so it carries the gen.
- **Gen 2, one pass per tile** (`WorldGen.generate_chunk2`):
  1. `e` = gen 1's elevation sample; `e_q = int(e * 65536.0)`, and `e_q = 0` on polar ICE (no sample there);
     `hi = e_q > Climate.HIGH_E`.
  2. Land biome `lb` = the hotspot biome when the tile is inside the disc of its 512-cell, else
     `luts[(24 if hi else 0) + cell]` (cell = Climate's climate cell of the tile, section 3).
  3. Terrain = gen 1's `_classify` with `lb`'s thresholds: FOREST when moisture > `0.12 + FOREST_DT[lb] / 1000.0`;
     river WATER / SAND half-widths `0.018` / `0.032` x `RIVER_PM[lb] / 1000` (a missing row = gen 1's numbers
     exactly). Then gen 1's `_feature`, then civ clearings.
  4. Biome byte = exactly `Climate.biome_chunk(wrapped cx, cy, terrain, e_q)` (a test pins the equality). It is
     taken before civ clearings, which never make or remove SAND or WATER, so it never changes in play.
  `FOREST_DT`, `RIVER_PM` and `DEPOSIT` shape generated terrain and deposits, so once gen 2 ships they freeze with
  it like section 6 (a change = gen 3); until then they are free to tune.
- **World.** `world.biome(x, y) -> int` (x wraps, y clamped to the map; gen 1 returns 0 with no work).
  `world.biome_chunk(cx, cy) -> PackedByteArray` (1024 bytes, row-major like terrain; cx wraps; gen 1 = a shared
  all-zero array; treat it as read-only). Cached in `world._bcache` (cleared wholesale at `CACHE_MAX`); player edits
  never change a biome. `world.biome_set() -> PackedByteArray` = the planet's biomes in slot order (section 7:
  slot = index; gen 1 = `[TEMPERATE]`). `world.adopt_chunk(cx, cy, terrain, biome := PackedByteArray())`: pass the
  biome bytes made off the main thread too, else `biome_chunk` regenerates that chunk on first use.
- **WorldGen.** `generate_chunk2(cx, cy) -> [terrain, biome]` is pure and thread-safe like `generate_chunk` (gen 1:
  `[generate_chunk bytes, all zero]`). `generate_chunk(cx, cy)` keeps returning terrain only (gen 2: the same
  terrain as `generate_chunk2`). `clone()` = a new WorldGen with the same seed, gen_ver and `civ_sites`: **a
  background generator must be `world.gen.clone()`**, never `get_script().new(seed)` (that makes gen 1 bytes on a
  gen 2 world). `terrain_at(x, y)` and `biome_at(x, y)` give one tile, equal to the chunk path; in gen 2 they fill
  a corner memo, so they are main-thread only (the sim's WorldGen; a clone has its own memo).
- **Deposits (gen 2).** Kind from the `DEPOSIT` row of the biome at the deposit's centre tile: COAL when
  `roll * (iron + coal) < coal * 100` (roll = gen 1's `(h / 10000) % 100`). Copper waits for BIO-VOLC (no
  `Defs.Deposit` id yet). Temperate keeps gen 1's 55 % coal. Gen 1 deposits are unchanged.
- **Landing (gen 2; share rule = lead-approved change, lanes BIO-LAND and BIO-LAND-3).** `Sim.find_landing` needs
  `world.biome(x, y) == TEMPERATE`, checked before `_clear3`, AND at least `Defs.LANDING_TEMPERATE_PCT` = 60 % of
  the `LANDING_TEMPERATE_RADIUS` box round the tile (129 x 129 = 16641 tiles) TEMPERATE: `n * 100 >= 60 * 16641`,
  integer only, `n` from a second summed-area table (`_temperate_sat`, `_forest_sat`'s layout), checked after the
  forest count and before `_open_land`. The search runs square rings outward from the start (ring, then row, then
  column) through `Defs.LANDING_SEARCH_STAGES` (to radius 400); when no tile there passes, it carries on outward in
  the same order through `Defs.LANDING_WIDE_STAGES` (to radius 1200; `_land_wide`, band by band with strip tables,
  same tests, same first tile). Only when nothing to 1200 passes: the TEMPERATE tile within radius 400 that passed
  every other test with the highest share wins (first in search order on ties), else the start. Why: seeds 1 and 10
  landed on temperate tiles ringed by savanna (fewer trees, rivers) and failed the citizens harness (R1 food, R2
  housing); seed 10 has no 60 % tile within 400.
  `Player.pick_landing` (MP joiners) applies the same two rules in `_land_site`; a site that failed only the share
  is a fallback after the AI-relaxed partials, before the clear-3x3 fallback. Gen 1 skips both rules (unchanged).
- **Planet.** The home planet is `Climate.new(seed)`: the start-set roll, neutral params. PlanetParams storage
  for other bodies comes with SPACE-CORE (`Climate` already takes a biome set).
