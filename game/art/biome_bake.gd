extends RefCounted
## Gen 2 planet looks (BIOMES_CONTRACT.md sections 7-8). Bakes ONLY the planet's own biomes, in
## `world.biome_set()` slot order, through the biome recipes' interface: `grounds(b)`, `variants(b)` and
## `build_variant(s, seed, b, pal)`. Slot 0 is always today's shared looks (material ids 0-15); slot s >= 1 gets
## ids 16 + 8 x (s - 1) + kind. A biome with no recipe, or a kind its recipe does not restyle, keeps slot 0's
## look (its rows copy slot 0's row for that kind, see terrain_material.base_rows()).
##
## The baked sprites and ground layers go into the shared ArtSet as planet extras (ArtSet.set_extras): base
## sprites keep their atlas regions, so every view that already holds the atlas keeps working, and
## `bio/<biome>/<name>` sprites resolve everywhere (object layer, break fx). One planet at a time: baking another
## planet replaces the extras; a gen 1 planet removes them (the base set exactly as before).

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")

const RECIPE_DIR := "res://game/art/recipes/"
const SKIP_RECIPES := ["biomes_sample.gd"]
const TC := Defs.TERRAIN_COUNT
const SLOTS := 7                       # Biomes.MAX_SET: slot 6 tops out at material id 63
const EDGE_STEP := 0.01                # prio bump per slot: a biome border spills like a terrain edge, not a hard seam

## Object-layer species by the first name segment after `bio/<biome>/` (trailing digits dropped, then the part
## before "_"): trees stand on FOREST, boulders on BOULDER, tufts and flowers decorate GRASS. Anything else
## (animals, crops, fx, deposits, water plants) is not a static object. An empty class keeps slot 0's list.
const TREE_WORDS := ["tree", "acacia", "baobab", "palm", "date", "cactus", "juniper", "willow", "mangrove", "bamboo",
	"pine", "spruce", "birch", "oak", "cypress", "kapok", "fir", "cherry", "blossom", "larch", "maple", "aspen"]
const BOULDER_WORDS := ["boulder", "rock", "hoodoo", "stone", "termite"]
const TUFT_WORDS := ["tuft", "fern", "reeds", "cattail", "grass", "shrub", "sage", "yucca", "sedge", "heather"]
const FLOWER_WORDS := ["flower", "bloom"]

class Planet:
	var biomes := PackedByteArray()    # slot -> biome id (slot 0 first)
	var pal := PackedByteArray()       # slot -> 6-bit palette value
	var gen1 := true                   # one biome: nothing baked, today's looks
	var rows: Array = []               # 64 material rows for terrain_material.make
	var kinds := PackedInt32Array()    # 64 shader kinds
	var keys: Array = []               # slot -> Biomes.key (sprite prefix bio/<key>/)
	var baked: Array = []              # slot -> true when a recipe built that slot
	var lut := PackedByteArray()       # slot * 16 + terrain -> material id
	var slot_of := PackedByteArray()   # biome id -> slot (256 entries; unknown ids -> 0)
	var species: Array = []            # slot -> {"tree": [...], "boulder": [...], "tuft": [...], "flower": [...], "bush": [...]}
	var ms := {}                       # biome key -> build ms, "extras" (pack), "total"

	func mat(slot: int, t: int) -> int:
		return lut[slot * 16 + t]

static var _current: Planet = null
static var _recipes = null             # Array of [path, Script]
static var bakes := 0                  # planets baked this process (tests, shots)

## The planet for a biome set (slot order) + palette values; cached (the same set returns the same object).
static func planet(biomes: PackedByteArray, pal: PackedByteArray = PackedByteArray()) -> Planet:
	if biomes.is_empty():
		biomes = PackedByteArray([0])
	var pv := pal.duplicate()
	if pv.size() < biomes.size():
		pv.resize(biomes.size())
	if _current != null and _current.biomes == biomes and _current.pal == pv:
		return _current
	var t0 := Time.get_ticks_usec()
	var p := Planet.new()
	p.biomes = biomes.duplicate()
	p.pal = pv
	p.gen1 = biomes.size() <= 1
	p.rows = TM.base_rows()
	p.kinds = TM.kinds()
	p.lut.resize(SLOTS * 16)
	var n := mini(biomes.size(), SLOTS)
	for s in SLOTS:
		for t in TC:
			p.lut[s * 16 + t] = Biomes.mat_id(s if s < n else 0, t)
	p.slot_of.resize(256)
	for s in range(n - 1, -1, -1):
		p.slot_of[biomes[s]] = s
	for s in n:
		p.keys.append(Biomes.key(biomes[s]))
		p.baked.append(false)
		p.species.append({})
	var set = Art.get_set()
	if p.gen1:
		if _current != null and not _current.gen1:
			set.set_extras([])
		p.species[0] = base_species(set)
		_current = p
		return p
	var parts: Array = []
	for s in range(1, n):
		var b: int = biomes[s]
		var rec = recipe_for(b)
		if rec == null:
			continue
		var part = ArtSet.new()
		var tb := Time.get_ticks_usec()
		rec.build_variant(part, Art.ART_SEED, b, p.pal[s])
		p.ms[p.keys[s]] = (Time.get_ticks_usec() - tb) / 1000.0
		parts.append(part)
		p.baked[s] = true
		var g: Dictionary = rec.grounds(b)
		for k in 8:
			var e = g.get(k)
			if e is Array and e.size() >= 5 and part.ground_layer(e[0]) >= 0:
				p.rows[TC + 8 * (s - 1) + k] = [e[0], float(e[1]) + EDGE_STEP * s, float(e[2]), float(e[3]), e[4]]
	set.set_extras(parts)
	p.ms["extras"] = set.ms.get("extras", 0.0)
	p.species[0] = base_species(set)
	for s in range(1, n):
		p.species[s] = slot_species(set, p.keys[s], p.species[0]) if p.baked[s] else p.species[0]
	p.ms["total"] = (Time.get_ticks_usec() - t0) / 1000.0
	_current = p
	bakes += 1
	return p

static func current() -> Planet:
	return _current

## Forget the cached planet and remove any planet extras (tests).
static func reset() -> void:
	if _current != null and not _current.gen1:
		Art.get_set().set_extras([])
	_current = null

# ---- recipes ------------------------------------------------------------------------------------------------

## Every biome recipe script with the section 8 interface (grounds + build_variant), path order.
static func recipes() -> Array:
	if _recipes != null:
		return _recipes
	_recipes = []
	var seen := {}
	var files := Array(DirAccess.get_files_at(RECIPE_DIR))
	files.sort()
	for f0: String in files:
		var f := f0.trim_suffix(".remap")
		if f.ends_with(".gdc"):
			f = f.trim_suffix(".gdc") + ".gd"
		if not f.ends_with(".gd") or seen.has(f) or f in SKIP_RECIPES:
			continue
		if not (f.begins_with("biomes_") or f.begins_with("alien_")):
			continue
		seen[f] = true
		var scr = load(RECIPE_DIR + f)
		if scr == null:
			continue
		var m := {}
		for d: Dictionary in scr.get_script_method_list():
			m[d.name] = true
		if m.has("build_variant") and m.has("grounds"):
			_recipes.append([RECIPE_DIR + f, scr, m])
	return _recipes

## The recipe that draws biome b, or null (no recipe yet: slot 0's look).
static func recipe_for(b: int):
	for r in recipes():
		var scr = r[1]
		var m: Dictionary = r[2]
		if m.has("key_of"):
			if scr.key_of(b) != "":
				return scr
		elif m.has("key"):
			if scr.key(b) != "":
				return scr
		elif not (scr.grounds(b) as Dictionary).is_empty():
			return scr
	return null

# ---- object species -----------------------------------------------------------------------------------------

## Slot 0's object lists: today's tree/, boulder/, stump/, tuft/, flower/ sprites (object_layer's own rule).
static func base_species(set) -> Dictionary:
	var out := {}
	for p in ["tree", "boulder", "stump", "tuft", "flower"]:
		var l: Array = []
		for n: String in set.images:
			if n.begins_with(p + "/") and not n.contains(".") and not n.contains("#"):
				l.append(n)
		l.sort()
		out[p] = l
	out["bush"] = ["bush/berries", "bush/picked"]
	return out

## The word a `bio/<key>/` sprite is classified by: its first segment, trailing digits dropped, part before "_".
static func species_word(name: String, key: String) -> String:
	var rest := name.substr(("bio/%s/" % key).length())
	var seg := rest.get_slice("/", 0)
	while seg.length() > 0 and seg.unicode_at(seg.length() - 1) >= 48 and seg.unicode_at(seg.length() - 1) <= 57:
		seg = seg.left(seg.length() - 1)
	return seg.get_slice("_", 0)

## A baked slot's object lists from its bio/<key>/ sprites; empty classes fall back to `base`.
static func slot_species(set, key: String, base: Dictionary) -> Dictionary:
	var pre := "bio/%s/" % key
	var out := {"tree": [], "boulder": [], "tuft": [], "flower": []}
	var bush := ["", ""]
	for n: String in set.images:
		if not n.begins_with(pre) or n.contains("#") or n.get_file().contains("."):
			continue
		var rest := n.substr(pre.length())
		if rest == "bush/berries":
			bush[0] = n
			continue
		if rest == "bush/picked":
			bush[1] = n
			continue
		var w := species_word(n, key)
		if w in TREE_WORDS:
			out.tree.append(n)
		elif w in BOULDER_WORDS:
			out.boulder.append(n)
		elif w in TUFT_WORDS:
			out.tuft.append(n)
		elif w in FLOWER_WORDS:
			out.flower.append(n)
	for c in out:
		(out[c] as Array).sort()
		if (out[c] as Array).is_empty():
			out[c] = base[c]
	out["stump"] = base["stump"]
	out["bush"] = bush if bush[0] != "" and bush[1] != "" else base["bush"]
	return out
