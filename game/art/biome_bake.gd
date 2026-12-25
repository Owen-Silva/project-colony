extends RefCounted
## Gen 2 planet looks (BIOMES_CONTRACT.md sections 7-8). Bakes ONLY the planet's own biomes, in
## `world.biome_set()` slot order, through the biome recipes' interface: `grounds(b)`, `variants(b)` and
## `build_variant(s, seed, b, pal)`. Material row 0 is always today's shared looks (ids 0-15, TEMPERATE); every
## other biome of the set gets its own row r >= 1 in slot order, ids 16 + 8 x (r - 1) + kind (see ROWS). A biome
## with no recipe, or a kind its recipe does not restyle, keeps row 0's look (its rows copy row 0's row for that
## kind, see terrain_material.base_rows()).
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
const Px = preload("res://game/art/px.gd")

const RECIPE_DIR := "res://game/art/recipes/"
const SKIP_RECIPES := ["biomes_sample.gd"]
const TC := Defs.TERRAIN_COUNT
## Material rows (BIOMES_CONTRACT.md section 7): row 0 = ids 0-15, today's temperate looks (TEMPERATE, the edit
## terrains, the ice beyond the poles, any biome past the cap); every other biome of the set gets the next row
## r = 1, 2, ... in slot order, ids 16 + 8 x (r - 1) + kind (= Biomes.mat_id(r, t)). 15 rows = ids 0-127: the 13
## non-temperate Earth biomes all fit. A set with TEMPERATE in slot 0 (every set before rows) has row = slot.
const ROWS := 15
const EDGE_STEP := 0.01                # prio bump per row: a biome border spills like a terrain edge, not a hard seam

## Object-layer species by the first name segment after `bio/<biome>/` (trailing digits dropped, then the part
## before "_"; a whole segment with "_" in it, like "fire_lily", matches too): trees stand on FOREST, boulders on
## BOULDER, tufts and flowers decorate GRASS. Anything else (animals, crops, fx, deposits, water plants such as the
## swamp lily) is not a static object. An empty class keeps row 0's list. Each word is placed the way the recipe's
## own proof panel scatters it (steppe poplar / feather grass / wormwood, volcanic charred trees / fire lilies /
## basalt / obsidian, tundra cottongrass, highland flowers, blossom plum).
const TREE_WORDS := ["tree", "acacia", "baobab", "palm", "date", "cactus", "juniper", "willow", "mangrove", "bamboo",
	"pine", "spruce", "birch", "oak", "cypress", "kapok", "fir", "cherry", "blossom", "larch", "maple", "aspen",
	"poplar", "plum", "charred_tree"]
const BOULDER_WORDS := ["boulder", "rock", "hoodoo", "stone", "termite", "basalt", "obsidian"]
const TUFT_WORDS := ["tuft", "fern", "reeds", "cattail", "grass", "shrub", "sage", "yucca", "sedge", "heather",
	"feather", "wormwood", "cottongrass"]
const FLOWER_WORDS := ["flower", "bloom", "flowers", "fire_lily"]

class Planet:
	var biomes := PackedByteArray()    # slot -> biome id (slot 0 first); with pal, the cache key
	var pal := PackedByteArray()       # slot -> 6-bit palette value
	var gen1 := true                   # no biome but TEMPERATE: nothing baked, today's looks
	var rows: Array = []               # 128 material rows for terrain_material.make
	var kinds := PackedInt32Array()    # 128 shader kinds
	var row_biome := PackedByteArray() # row -> biome id (row 0 = TEMPERATE)
	var row_pal := PackedByteArray()   # row -> palette value (its biome's first slot)
	var keys: Array = []               # row -> Biomes.key (sprite prefix bio/<key>/)
	var baked: Array = []              # row -> true when a recipe built that row
	var lut := PackedByteArray()       # row * 16 + terrain -> material id (rows past the set: row 0's)
	var row_of := PackedByteArray()    # biome id -> row (256 entries; TEMPERATE, unknown ids, past the cap -> 0)
	var species: Array = []            # row -> {"tree": [...], "boulder": [...], "tuft": [...], "flower": [...], "bush": [...]}
	var extras: Array = []             # row -> {} (row 0's looks) or its proof panel's water / cliff looks (SlotJob.looks)
	var ms := {}                       # biome key -> build ms, "extras" (pack), "work" (row bakes, wall), "finish", "total"
	var task := -1                     # WorkerThreadPool group task baking the rows (begin threaded); -1: none or waited
	var jobs: Array = []               # SlotJob per row with a recipe, row order (workers write only their own job)
	var batch = null                   # the Batch whose bound method the task runs (a Callable holds no reference)
	var packed := {}                   # the finished atlas and ground layers (Batch.packed), to put them back later
	var done := false                  # finish() has filled the rows and species
	var plan_ms := 0.0

	func mat(row: int, t: int) -> int:
		return lut[row * 16 + t]

## One material row's bake: build_variant into its OWN ArtSet + the recipe's ground rows. Thread-safe: the recipes only
## draw into the set they are given (no shared set, no statics); the shared set is touched by finish() alone.
class SlotJob:
	const Pal = preload("res://game/art/palette.gd")
	const PlanetWater = preload("res://game/art/planet_water.gd")
	var row := 0                       # material row (ROWS)
	var b := 0
	var pal := 0
	var seed := 0
	var key := ""                      # Biomes.key(b): the proof panel id
	var rec = null
	var meth := {}                     # the recipe's method names (recipes() entry)
	var part = null                    # its own empty ArtSet (made on the main thread)
	var grounds := {}
	var extras := {}
	var water_by := Vector3.ZERO       # planet-shore: how far the water was moved off its land (planet_water.gd shift)
	var ms := 0.0
	var t0 := 0                        # usec start / end (the group's wall time)
	var t1 := 0

	static var _panels := {}           # recipe path -> {panel id: raw looks}; filled once per recipe, any thread
	static var _mx := Mutex.new()

	func run() -> void:
		t0 = Time.get_ticks_usec()
		rec.build_variant(part, seed, b, pal)
		grounds = rec.grounds(b)
		if pal != 0:
			grounds = grounds.duplicate(true)     # the recipe's own rows may be a constant; the two steps below write into them
		var map := pal_map(rec, meth, b, pal)
		if not map.is_empty():                    # edge colours follow the palette pick, like the sprites
			for k in grounds:
				var e = grounds[k]
				if e is Array and e.size() >= 5 and e[4] is Color:
					e[4] = recol(rec, meth, map, e[4])
		extras = looks(rec, meth, key, b, pal)
		if pal != 0:                              # never home's palette: its look is the recipe's, to the pixel
			water_by = PlanetWater.apply(part, grounds, extras)
		t1 = Time.get_ticks_usec()
		ms = (t1 - t0) / 1000.0

	## The proof panel's water and cliff looks for biome b at palette value pal ({} = no panel: row 0's):
	## cliff (wall layer), cells (cliff sheet pieces, 0 = classic), shallow / foam / cliff_top (palette-picked
	## like the sprites), nomirror (layer names), rain (0..1, the panel's storm streaks; not drawn by the bake).
	static func looks(r, m: Dictionary, k: String, bb: int, pv: int) -> Dictionary:
		var raw: Dictionary = panel_looks(r, m).get(k, {})
		if raw.is_empty():
			return {}
		var out := raw.duplicate(true)
		var map := pal_map(r, m, bb, pv)
		for c in ["shallow", "foam", "cliff_top"]:
			out[c] = recol(r, m, map, raw[c])
		return out

	## {panel id: raw looks} of a recipe's panels(), with the Hub defaults (biomes_sample.gd) filled in.
	static func panel_looks(r, m: Dictionary) -> Dictionary:
		var path: String = r.resource_path
		_mx.lock()
		var have = _panels.get(path)
		_mx.unlock()
		if have != null:
			return have
		var out := {}
		if m.has("panels"):
			for p: Dictionary in r.panels():
				out[String(p.get("id", ""))] = {
					"cliff": String(p.get("cliff", "cliff")),
					"cells": int(p.get("cliff_cells", 0)),
					"shallow": p.get("shallow", Pal.WATER[3]),
					"foam": p.get("foam", Pal.FOAM),
					"cliff_top": p.get("cliff_top", Pal.MOUNTAIN[4]),
					"nomirror": (p.get("nomirror", ["cliff", "farmland"]) as Array).duplicate(),
					"rain": float(p.get("rain", 0.0)),
				}
		_mx.lock()
		_panels[path] = out
		_mx.unlock()
		return out

	## The recipe's palette pick for pal as {colour key: Color} ({} for pal 0 or no pick): dry's variant_map
	## keys Color.to_rgba32, the others' rgb24.
	static func pal_map(r, m: Dictionary, bb: int, pv: int) -> Dictionary:
		if pv == 0 or not m.has("variant_map"):
			return {}
		if m.has("pal_pick") and m.has("key_of"):
			var k: String = r.key_of(bb)
			return r.variant_map(k, {k: r.pal_pick(bb, pv)}) if k != "" else {}
		if m.has("pal_dict") and m.has("key") and m.has("rgb24"):
			var k: String = r.key(bb)
			return r.variant_map(k, r.pal_dict(pv)) if k != "" else {}
		return {}

	static func recol(r, m: Dictionary, map: Dictionary, c: Color) -> Color:
		if map.is_empty():
			return c
		var k: int = c.to_rgba32() if m.has("pal_pick") else r.rgb24(c)
		if map.has(k):
			var to: Color = map[k]
			return Color(to.r, to.g, to.b, c.a)
		return c

## The row jobs of one planet as a group task's callable (index -> job). The last job to finish also does the
## image work of set_extras (ArtSet.pack_extras on the base snapshot begin() took), so finish() only uploads.
class Batch:
	var jobs: Array = []
	var snap := {}                     # ArtSet.base_snapshot() (main thread, begin); empty: finish() packs itself
	var packed := {}                   # ArtSet.pack_extras of every job's part (written by the last job)
	var left := 0                      # jobs not finished yet (under _mx)
	var _mx := Mutex.new()

	func run(i: int) -> void:
		(jobs[i] as SlotJob).run()
		_mx.lock()
		left -= 1
		var last := left == 0
		_mx.unlock()
		if last and not snap.is_empty():
			var parts: Array = []
			for j: SlotJob in jobs:
				parts.append(j.part)
			packed = ArtSet.pack_extras(snap, parts)

	## 0..1 of the row jobs done (main thread, the loading screen's bar).
	func share() -> float:
		_mx.lock()
		var l := left
		_mx.unlock()
		return 1.0 - float(l) / maxf(jobs.size(), 1.0)

static var _current: Planet = null
static var _kept: Planet = null        # the painted planet that was current before, with its finished looks (about 40 MB)
static var _pending: Planet = null     # the planet worker tasks are baking (begin threaded); finish() installs it
static var _orphans: Array = []        # superseded pending planets: their tasks are waited for, never installed
static var _recipes = null             # Array of [path, Script]
static var _left = null                # recipe paths _gather() has not picked up yet, path order; null = not begun
static var _got: Array = []            # what it has picked up so far
static var _preloading := {}           # recipe path -> true while preload_recipes() has it on the loader threads
static var _tints := {}                # biome | pal << 8 -> map_tints() (main thread)
static var _lava := {}                # the same key -> lava() (planet-shore)
static var _moved_looks := {}          # biome | pal << 8 -> Planet.extras of a row whose water was moved (planet-shore)
static var bakes := 0                  # planets baked this process (tests, shots)

## The planet for a biome set (slot order) + palette values; cached (the same set returns the same object).
## Bakes on the calling thread (tests, tools); chunk_renderer lands with begin() + ready() + finish().
static func planet(biomes: PackedByteArray, pal: PackedByteArray = PackedByteArray()) -> Planet:
	return finish(begin(biomes, pal, false))

## The one way the game paints a world's ground: its own biomes in its own colours. Who paints ahead (the flight, the turn
## to another planet) and who draws (chunk_renderer.gd) must ask for the same planet, or it is painted twice.
static func begin_for(world, threaded := true) -> Planet:
	return begin(world.biome_set(), world.planet_pal(), threaded)

## Start the planet for a biome set. The current, kept or pending planet of the same set comes back as is. Gen 1 needs
## no bake. Gen 2 with `threaded`: one WorkerThreadPool task per baked row (low priority, in parallel) draws the
## recipes while the main thread keeps running; poll ready(p), then finish(p) puts the extras on the shared set
## (a few ms). Without `threaded` the rows bake here, one after the other. A pending planet of another set is
## dropped (its tasks are still waited for).
static func begin(biomes: PackedByteArray, pal: PackedByteArray = PackedByteArray(), threaded := true) -> Planet:
	if biomes.is_empty():
		biomes = PackedByteArray([0])
	var pv := pal.duplicate()
	if pv.size() < biomes.size():
		pv.resize(biomes.size())
	if _current != null and _current.biomes == biomes and _current.pal == pv:
		return _current
	if _kept != null and _kept.biomes == biomes and _kept.pal == pv:
		return _kept
	if _pending != null and _pending.biomes == biomes and _pending.pal == pv:
		return _pending
	for o: Planet in _orphans:                    # dropped a moment ago and still painting: it goes on where it is
		if o.biomes == biomes and o.pal == pv:
			_orphans.erase(o)
			if _pending != null:
				_orphans.append(_pending)
			_pending = o
			return o
	_reap()
	if _pending != null:
		_orphans.append(_pending)
		_pending = null
	var t0 := Time.get_ticks_usec()
	var p := _plan(biomes, pv)
	if not p.gen1:
		for r in range(1, p.row_biome.size()):
			var b: int = p.row_biome[r]
			var rec = recipe_for(b)               # loads the recipe scripts here (main thread), never on a worker
			if rec == null:
				continue
			var j := SlotJob.new()
			j.row = r; j.b = b; j.pal = p.row_pal[r]; j.rec = rec; j.seed = Art.ART_SEED; j.part = ArtSet.new()
			j.key = Biomes.key(b); j.meth = methods_of(rec)
			p.jobs.append(j)
	p.plan_ms = (Time.get_ticks_usec() - t0) / 1000.0
	if p.jobs.is_empty():
		return p
	if threaded:
		var batch := Batch.new()
		batch.jobs = p.jobs
		batch.left = p.jobs.size()
		batch.snap = Art.get_set().base_snapshot()
		p.batch = batch
		# High priority (lane bio-flash): low-priority tasks share ~30% of the workers (one thread on a 4-core box)
		# with chunk gen, road paving and the art warm-ups, so the landing waited behind them. Capped at cores - 2
		# so the main thread (sim ticks, lockstep, rendering) and one more keep a core: with every worker the
		# wait halved but the frames under the cover ran at half speed (cloud shots, 4 vCPU).
		var threads := clampi(OS.get_processor_count() - 2, 1, batch.jobs.size())
		p.task = WorkerThreadPool.add_group_task(batch.run, batch.jobs.size(), threads, true, "biome bake")
		_pending = p
	else:
		for j: SlotJob in p.jobs:
			j.run()
	return p

## True when finish(p) will not wait: p is installed, gen 1, baked here, or its worker tasks are done.
static func ready(p: Planet) -> bool:
	_reap()
	return p.task < 0 or WorkerThreadPool.is_group_task_completed(p.task)

## How much of a planet's bake is done, 0..1; -1 when it has no worker bake to measure.
static func progress(p: Planet) -> float:
	return p.batch.share() if p != null and p.batch != null else -1.0

## The table of a world's ground (which row a biome has, in which palette) with nothing painted: for the colours of a
## planet that is not on the screen (ui/landing_picker.gd).
static func plan_for(world) -> Planet:
	var biomes: PackedByteArray = world.biome_set()
	if biomes.is_empty():
		biomes = PackedByteArray([0])
	var pv: PackedByteArray = world.planet_pal().duplicate()
	if pv.size() < biomes.size():
		pv.resize(biomes.size())
	return _plan(biomes, pv)

## The planet with the ground of `plan` if its pictures are there, on the screen or only painted ahead; else null.
## Installs nothing.
static func painted(plan: Planet) -> Planet:
	for p: Planet in [_current, _kept, _pending] + _orphans:
		if p != null and p.biomes == plan.biomes and p.pal == plan.pal:
			return p if p == _current or p.task < 0 or WorkerThreadPool.is_group_task_completed(p.task) else null
	return null

## What row `row` of a painted planet looks like: [its ground picture per Biomes.Kind (null = none), its first three
## trees' pictures]. The same pictures before and after finish(p); a name of the base set wins, as in set_extras.
static func looks(p: Planet, row: int) -> Array:
	var set = Art.get_set()
	var job: SlotJob = null
	for j: SlotJob in p.jobs:
		if j.row == row and p != _current:        # the current planet's pictures are in the shared set
			job = j
	var pics: Dictionary = set.images
	var names: Array = set.ground_names
	var layers: Array = set.ground_images
	var trees: Array = p.species[row].get("tree", []) if row < p.species.size() else []
	if job != null:
		var snap: Dictionary = set.base_snapshot()
		pics = snap.names
		names = snap.gnames
		layers = snap.gimages
		trees = slot_species(job.part, job.key, base_species(set)).tree
	var grounds: Array = []
	for k in Biomes.Kind.SPARE:
		var mt: int = p.mat(row, TM.KIND_REP[k])
		var nm: String = p.rows[mt][0] if mt < p.rows.size() else ""
		if job != null:
			var e = job.grounds.get(k)
			if e is Array and e.size() >= 5 and job.part.ground_layer(e[0]) >= 0:
				nm = e[0]
		var i := names.find(nm)
		var im = layers[i] if i >= 0 and i < layers.size() else null
		if im == null and job != null and job.part.ground_layer(nm) >= 0:
			im = job.part.ground_images[job.part.ground_layer(nm)]
		grounds.append(im)
	var tree_pics: Array = []
	for nm in trees.slice(0, 3):
		var im = pics.get(nm, pics.get(String(nm) + "#0"))
		if im == null and job != null:
			im = job.part.images.get(nm, job.part.images.get(String(nm) + "#0"))
		tree_pics.append(im)
	return [grounds, tree_pics]

## Install a planet (main thread): waits for its tasks if still running, puts its sprites and ground layers on
## the shared ArtSet (set_extras: with a threaded bake the atlas and layer images were already packed and
## mipmapped by the last row job, so only the uploads run here), fills its material rows and species, and makes
## it current(). The planet that was current before keeps its looks: put back, it needs the uploads alone.
static func finish(p: Planet) -> Planet:
	if p == _current:
		return p
	var bt = p.batch
	_wait(p)
	if p == _pending:
		_pending = null
	var t0 := Time.get_ticks_usec()
	var set = Art.get_set()
	if p.gen1:
		if _current != null and not _current.gen1:
			set.set_extras([])
		p.species[0] = base_species(set)
		_put(p)
		return p
	var parts: Array = []
	if p.done:
		for j: SlotJob in p.jobs:
			parts.append(j.part)
		set.set_extras(parts, true, p.packed)
		p.ms["extras"] = set.ms.get("extras", 0.0)
		_put(p)
		return p
	var w0 := 0
	var w1 := 0
	for j: SlotJob in p.jobs:
		var s: int = j.row
		p.ms[p.keys[s]] = j.ms
		w0 = j.t0 if w0 == 0 else mini(w0, j.t0)
		w1 = maxi(w1, j.t1)
		parts.append(j.part)
		p.baked[s] = true
		p.extras[s] = j.extras
		if j.water_by != Vector3.ZERO:
			_moved_looks[j.b | j.pal << 8] = j.extras
		for k in 8:
			var e = j.grounds.get(k)
			if e is Array and e.size() >= 5 and j.part.ground_layer(e[0]) >= 0:
				p.rows[TC + 8 * (s - 1) + k] = [e[0], float(e[1]) + EDGE_STEP * s, float(e[2]), float(e[3]), e[4]]
	var packed: Dictionary = bt.packed if bt != null else {}
	set.set_extras(parts, true, packed)
	p.ms["extras"] = set.ms.get("extras", 0.0)
	p.ms["pack"] = packed.get("ms", 0.0) if not packed.is_empty() and set.atlas_image == packed.atlas else 0.0
	var idx := species_index(set)
	p.species[0] = base_species(set, idx)
	for s in range(1, p.keys.size()):
		p.species[s] = slot_species(set, p.keys[s], p.species[0], idx) if p.baked[s] else p.species[0]
	p.ms["work"] = (w1 - w0) / 1000.0
	p.ms["finish"] = (Time.get_ticks_usec() - t0) / 1000.0
	p.ms["total"] = p.plan_ms + p.ms["work"] + p.ms["finish"]
	p.packed = packed
	p.done = true
	_put(p)
	bakes += 1
	return p

## p is the planet on the screen now. The painted one before it is kept, the one kept until now is let go: two sets, no
## more (a planet with nothing painted takes no place).
static func _put(p: Planet) -> void:
	if _kept == p:
		_kept = null
	if _current != null and not _current.gen1:
		_kept = _current
	_current = p

static func current() -> Planet:
	return _current

## Today's gen 1 table (row 0 everywhere) without installing anything: what a view draws with while its first
## planet bakes. Never current().
static func plain() -> Planet:
	return _plan(PackedByteArray([0]), PackedByteArray([0]))

## Wait for every worker task still running (exit, tests); installs nothing.
static func wait_tasks() -> void:
	if _pending != null:
		_wait(_pending)
	for o: Planet in _orphans:
		_wait(o)
	_orphans.clear()

## Forget the cached planets and remove any planet extras (tests).
static func reset() -> void:
	wait_tasks()
	_pending = null
	_kept = null
	if _current != null and not _current.gen1:
		Art.get_set().set_extras([])
	_current = null

## The planet's material table: one row per biome of the set (ROWS), the lut and row_of. Rows are view-only (the
## sim keeps slots); a set with TEMPERATE in slot 0 gets row = slot, so it draws exactly as before rows existed.
static func _plan(biomes: PackedByteArray, pv: PackedByteArray) -> Planet:
	var p := Planet.new()
	p.biomes = biomes.duplicate()
	p.pal = pv
	p.rows = TM.base_rows()
	p.kinds = TM.kinds()
	p.row_of.resize(256)
	var t0 := biomes.find(Biomes.B.TEMPERATE)
	p.row_biome.append(Biomes.B.TEMPERATE)
	p.row_pal.append(pv[t0] if t0 >= 0 else 0)
	for s in biomes.size():
		var b: int = biomes[s]
		if b == Biomes.B.TEMPERATE or p.row_of[b] != 0 or p.row_biome.size() >= ROWS:
			continue                                  # row 0, a repeat (its first slot's row), or past the cap
		p.row_of[b] = p.row_biome.size()
		p.row_biome.append(b)
		p.row_pal.append(pv[s])
	var n := p.row_biome.size()
	p.gen1 = n <= 1
	p.lut.resize(ROWS * 16)
	for r in ROWS:
		for t in TC:
			p.lut[r * 16 + t] = Biomes.mat_id(r if r < n else 0, t)
	for r in n:
		p.keys.append(Biomes.key(p.row_biome[r]))
		p.baked.append(false)
		p.species.append({})
		p.extras.append({})
	return p

static func _wait(p: Planet) -> void:
	if p.task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(p.task)
		p.task = -1
	p.batch = null

static func _reap() -> void:
	for i in range(_orphans.size() - 1, -1, -1):
		var o: Planet = _orphans[i]
		if o.task < 0 or WorkerThreadPool.is_group_task_completed(o.task):
			_wait(o)
			_orphans.remove_at(i)

# ---- recipes ------------------------------------------------------------------------------------------------

## Every biome recipe script with the section 8 interface (grounds + build_variant), path order.
static func recipes() -> Array:
	if _recipes == null:
		_gather(1 << 20)
	return _recipes

## Picks up the next n recipe scripts, waiting for those still loading.
static func _gather(n: int) -> void:
	if _left == null:
		_left = recipe_paths()
	for path: String in _left.slice(0, n):
		var scr = ResourceLoader.load_threaded_get(path) if _preloading.has(path) else load(path)
		if scr == null and _preloading.has(path):
			scr = load(path)                      # a failed threaded load: the plain one reports why
		if scr == null:
			continue
		var m := {}
		for d: Dictionary in scr.get_script_method_list():
			m[d.name] = true
		if m.has("build_variant") and m.has("grounds"):
			_got.append([path, scr, m])
	_left = _left.slice(n)
	if _left.is_empty():
		_recipes = _got
		_got = []
		_left = null
		_preloading.clear()

## The recipe script paths recipes() loads, path order (exports list .gd.remap / .gdc; load() takes the .gd path).
static func recipe_paths() -> Array:
	var out: Array = []
	var files := Array(DirAccess.get_files_at(RECIPE_DIR))
	files.sort()
	for f0: String in files:
		var f := f0.trim_suffix(".remap")
		if f.ends_with(".gdc"):
			f = f.trim_suffix(".gdc") + ".gd"
		if not f.ends_with(".gd") or out.has(RECIPE_DIR + f) or f in SKIP_RECIPES:
			continue
		if not (f.begins_with("biomes_") or f.begins_with("alien_")):
			continue
		out.append(RECIPE_DIR + f)
	return out

## Start loading the recipe scripts on the engine's loader threads (the title screen: the boot world is gen 1, so
## the first gen 2 landing would otherwise load them all on the main thread, ~0.75 s on a cloud runner).
## recipes() picks them up with load_threaded_get, waiting only for whatever is still loading.
static func preload_recipes() -> void:
	if _recipes != null or not _preloading.is_empty():
		return
	for path: String in recipe_paths():
		if ResourceLoader.load_threaded_request(path) == OK:
			_preloading[path] = true

## True when every preload_recipes() script has finished loading (or none was started).
static func recipes_preloaded() -> bool:
	for path: String in _preloading:
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
	return true

## True when begin() loads no script on the main thread any more. Starts the loading when nobody did yet.
static func recipes_ready() -> bool:
	preload_recipes()
	return _recipes != null or recipes_preloaded()

const GATHER := 4                      # recipe scripts recipes_step() picks up in one frame (under 12 ms in the cloud)

## For a window that must not stop the game: starts the loading, then picks up a few scripts a call. True = recipes() costs
## nothing any more.
static func recipes_step() -> bool:
	if _recipes == null and recipes_ready():
		_gather(GATHER)
	return _recipes != null

## The recipe that draws biome b, or null (no recipe yet: row 0's look).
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

## The recipes() method names of a recipe script ({} if it is not one).
static func methods_of(rec) -> Dictionary:
	for r in recipes():
		if r[1] == rec:
			return r[2]
	return {}

## planet-look: how palette value pal shifts biome b's grounds, one multiplier per Biomes.Kind: the recipe's own pick,
## read off each ground's edge colour. White = no shift (pal 0, TEMPERATE, a recipe without variants). For flat
## colours (the maps' Biomes.MAP_RGB); the baked looks themselves come from build_variant. Main thread, cached.
static func map_tints(b: int, pal: int) -> PackedColorArray:
	var key := b | pal << 8
	if _tints.has(key):
		return _tints[key]
	var out := PackedColorArray()
	out.resize(Biomes.Kind.size())
	out.fill(Color.WHITE)
	var rec = recipe_for(b) if pal != 0 and b > 0 and b < Biomes.COUNT else null
	if rec != null:
		var meth := methods_of(rec)
		var map := SlotJob.pal_map(rec, meth, b, pal)
		var grounds: Dictionary = rec.grounds(b) if not map.is_empty() else {}
		for k in grounds:
			var e = grounds[k]
			if k is int and k >= 0 and k < out.size() and e is Array and e.size() >= 5 and e[4] is Color:
				var c: Color = e[4]
				var to := SlotJob.recol(rec, meth, map, c)
				if to != c:
					out[k] = Color(_ratio(c.r, to.r), _ratio(c.g, to.g), _ratio(c.b, to.b))
	_tints[key] = out
	return out

## planet-shore: [colour, glow] of biome b's lakes in palette value pal where they are lava, for the map before the bake;
## empty = they are water. Main thread, cached.
static func lava(b: int, pal: int) -> PackedColorArray:
	var key := b | pal << 8
	if _lava.has(key):
		return _lava[key]
	var out := PackedColorArray()
	var rec = recipe_for(b) if b > 0 and b < Biomes.COUNT else null
	var e = rec.grounds(b).get(Biomes.Kind.WATER) if rec != null else null
	if e is Array and e.size() >= 5 and e[4] is Color:
		var meth := methods_of(rec)
		var dark := SlotJob.recol(rec, meth, SlotJob.pal_map(rec, meth, b, pal), e[4])
		var glow: Color = SlotJob.looks(rec, meth, Biomes.key(b), b, pal).get("shallow", Color.BLACK)
		if SlotJob.PlanetWater.molten(dark, glow):
			out = PackedColorArray([dark.lerp(glow, 0.5), glow])
	_lava[key] = out
	return out

static func _ratio(a: float, b: float) -> float:
	return clampf((b + 0.05) / (a + 0.05), 0.5, 2.0)

## planet-look: biome b's one map colour (Biomes.MAP_RGB) in palette value pal; pal 0 = MAP_RGB exactly.
static func map_colour(b: int, pal: int = 0) -> Color:
	return shifted(Color.hex((Biomes.map_rgb(b) << 8) | 0xff), map_tints(b, pal)[Biomes.Kind.OPEN])

static func shifted(c: Color, by: Color) -> Color:
	if by == Color.WHITE:
		return c
	return Color(minf(c.r * by.r, 1.0), minf(c.g * by.g, 1.0), minf(c.b * by.b, 1.0), c.a)

## Biome b's proof panel water / cliff looks at palette value pal ({} = row 0's). Once a planet row has been baked in
## that palette: exactly what the row got (planet-shore moves some waters off their shore, which needs the baked
## layers); before that, the recipe's own pick.
static func slot_looks(b: int, pal: int = 0) -> Dictionary:
	var rec = recipe_for(b)
	if rec == null:
		return {}
	if _moved_looks.has(b | pal << 8):
		return (_moved_looks[b | pal << 8] as Dictionary).duplicate(true)
	return SlotJob.looks(rec, methods_of(rec), Biomes.key(b), b, pal)

# ---- object species -----------------------------------------------------------------------------------------

const BASE_SPECIES := ["tree", "boulder", "stump", "tuft", "flower"]

## set.images sorted into what the species lists read, in one pass and set.images order: "base" = prefix ->
## the tree/, boulder/, stump/, tuft/, flower/ names without "." or "#"; "bio" = key -> every bio/<key>/ name.
## Same lists as filtering set.images once per class and once per row (finish() used to; it scaled with rows).
static func species_index(set) -> Dictionary:
	var base := {}
	for p in BASE_SPECIES:
		base[p] = []
	var bio := {}
	for n: String in set.images:
		var head := n.get_slice("/", 0)
		if head == "bio":
			if n.get_slice_count("/") >= 3:
				var k := n.get_slice("/", 1)
				if not bio.has(k):
					bio[k] = []
				bio[k].append(n)
		elif base.has(head) and n.contains("/") and not n.contains(".") and not n.contains("#"):
			base[head].append(n)
	return {"base": base, "bio": bio}

## Row 0's object lists: today's tree/, boulder/, stump/, tuft/, flower/ sprites (object_layer's own rule).
## `idx` = species_index(set) when the caller already has it.
static func base_species(set, idx: Dictionary = {}) -> Dictionary:
	if idx.is_empty():
		idx = species_index(set)
	var out := {}
	for p in BASE_SPECIES:
		var l: Array = (idx.base[p] as Array).duplicate()
		l.sort()
		out[p] = l
	out["bush"] = ["bush/berries", "bush/picked"]
	return out

## Strange biomes: the tree / tuft / bush sprites that are stone, not plants, so object_layer.gd draws them without
## wind. Key -> the sprite's first segment without its digits; "" = every sprite of the biome. Earth biomes: none.
const STONE := {"crystal": [""], "barren": [""], "salt": ["tree_pillar"], "rust": ["tree_pipe"],
	"bone": ["tree_rib", "tree_shell"], "coral": ["tree_fan", "tree_tube", "tree_horn"],
	"amber": ["tree_lump"], "geyser": ["tree_terrace", "tree_vent"]}

static func is_stone(name: String) -> bool:
	if not name.begins_with("bio/"):
		return false
	var key := name.get_slice("/", 1)
	if not STONE.has(key):
		return false
	var l: Array = STONE[key]
	return "" in l or species_word(name, key, true).trim_suffix(LOW) in l

## Strange woods are composed, not shuffled: [the leading kind, the second kind, the rare accent], each a list of the
## sprites' first segments. A segment + LOW is the same thing knee high, so ground shows between the crowns.
## Earth's woods are not listed: they keep their plain shuffle.
const WOODS := {
	"fungal": [["tree_parasol", "tree_cluster"], ["tree_bell"], ["tree_shelf"]],
	"crystal": [["tree_spire"], ["tree_fan"], ["tree_quartz"]],
	"rust": [["tree_iron"], ["tree_pipe"], ["tree_plate"]],
	"salt": [["tree_hung"], ["tree_pillar"], ["tree_snag"]],
	"barren": [["tree_slab", "tree_spire"], ["tree_spire"], ["tree_stack"]],
	"bone": [["tree_rib"], ["tree_shell"], ["tree_thorn"]],
	"coral": [["tree_fan"], ["tree_tube"], ["tree_horn"]],
	"amber": [["tree_weep"], ["tree_lump"], ["tree_snag"]],
	"titan": [["tree_blade"], ["tree_dock"], ["tree_bloom"]],
	"floatstone": [["tree_isle"], ["tree_stack"], ["tree_fall"]],
	"geyser": [["tree_terrace"], ["tree_vent"], ["tree_rime"]],
	"gloam": [["tree_parasol"], ["tree_lamp"], ["tree_veil"]],
	"caustic": [["tree_snag"], ["tree_pitcher"], ["tree_stilt"]],
}
const LOW := "_low"
enum { WOOD_LEAD, WOOD_LEAD_LOW, WOOD_SECOND, WOOD_SECOND_LOW, WOOD_RARE }
const WOOD_BITS := 7                # the mix repeats every 128 tiles (divides WORLD_W, so no seam at the wrap)
static var _mix := PackedByteArray()

## The class of every tile of a strange wood, the same for all of them: the second kind stands in clumps of a few
## tiles (28 in 100), one accent per 4 x 4 tiles and never two side by side, one tile in six low.
static func wood_mix() -> PackedByteArray:
	if not _mix.is_empty():
		return _mix
	var n := 1 << WOOD_BITS
	var val := PackedFloat32Array()
	val.resize(n * n)
	for y in n:
		for x in n:
			val[y * n + x] = _mix_noise(x, y, 4, 31) + 0.6 * _mix_noise(x, y, 8, 37) \
					+ 0.12 * float(Px.hash3(x, y, 41) % 1000) / 1000.0
	var order := val.duplicate()
	order.sort()
	var cut := order[int(n * n * 0.72)]
	var out := PackedByteArray()
	out.resize(n * n)
	for y in n:
		for x in n:
			var h := Px.hash3(x, y, 43)
			var c := WOOD_SECOND if val[y * n + x] > cut else WOOD_LEAD
			out[y * n + x] = c + (1 if h % 6 == 0 else 0)
	for cy in n / 4:
		for cx in n / 4:
			var h := Px.hash3(cx, cy, 47)
			out[(cy * 4 + (h >> 4) % 3) * n + cx * 4 + h % 3] = WOOD_RARE
	_mix = out
	return _mix

## Smooth value noise 0..1 on a lattice of `cell` tiles that wraps with the mix.
static func _mix_noise(x: int, y: int, cell: int, salt: int) -> float:
	var m := (1 << WOOD_BITS) / cell
	var cx := x / cell
	var cy := y / cell
	var fx := smoothstep(0.0, 1.0, float(x % cell) / cell)
	var fy := smoothstep(0.0, 1.0, float(y % cell) / cell)
	var a := float(Px.hash3(cx, cy, salt) % 1000)
	var b := float(Px.hash3((cx + 1) % m, cy, salt) % 1000)
	var c := float(Px.hash3(cx, (cy + 1) % m, salt) % 1000)
	var d := float(Px.hash3((cx + 1) % m, (cy + 1) % m, salt) % 1000)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy) / 1000.0

## The five class lists of a strange wood out of its tree sprites (an empty one falls back), [] for every other biome.
static func wood_classes(key: String, trees: Array) -> Array:
	if not WOODS.has(key):
		return []
	var out: Array = [[], [], [], [], []]
	for n: String in trees:
		var ws := species_word(n, key, true)
		var kinds: Array = WOODS[key]
		for k in 3:
			if ws in kinds[k]:
				out[k * 2].append(n)
			elif k < 2 and ws.ends_with(LOW) and ws.trim_suffix(LOW) in kinds[k]:
				out[k * 2 + 1].append(n)
	for c in [WOOD_LEAD, WOOD_LEAD_LOW, WOOD_SECOND, WOOD_SECOND_LOW, WOOD_RARE]:
		if (out[c] as Array).is_empty():
			out[c] = trees if c == WOOD_LEAD else (out[WOOD_SECOND] if c == WOOD_SECOND_LOW else out[WOOD_LEAD])
	return out

## The tree sprite of species lists `sp` at wrapped tile (wx, wy); h: the tile's object hash (Px.hash3(wx, wy, 99)).
static func tree_at(sp: Dictionary, wx: int, wy: int, h: int) -> String:
	var l: Array = sp.tree
	if sp.has("wood"):
		var m := (1 << WOOD_BITS) - 1
		l = sp.wood[_mix[((wy & m) << WOOD_BITS) | (wx & m)]]
	return l[h % l.size()]

## The word a `bio/<key>/` sprite is classified by: its first segment, trailing digits dropped, part before "_"
## (`whole`: the segment without that last cut).
static func species_word(name: String, key: String, whole: bool = false) -> String:
	var rest := name.substr(("bio/%s/" % key).length())
	var seg := rest.get_slice("/", 0)
	while seg.length() > 0 and seg.unicode_at(seg.length() - 1) >= 48 and seg.unicode_at(seg.length() - 1) <= 57:
		seg = seg.left(seg.length() - 1)
	return seg if whole else seg.get_slice("_", 0)

## A baked row's object lists from its bio/<key>/ sprites; empty classes fall back to `base`. `idx` as base_species.
static func slot_species(set, key: String, base: Dictionary, idx: Dictionary = {}) -> Dictionary:
	if idx.is_empty():
		idx = species_index(set)
	var pre := "bio/%s/" % key
	var out := {"tree": [], "boulder": [], "tuft": [], "flower": []}
	var bush := ["", ""]
	var stump: Array = []
	for n: String in idx.bio.get(key, []):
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
		var ws := species_word(n, key, true)
		if w == "stump" and WOODS.has(key):       # only a strange wood has its own: an Earth recipe's stump stays unused
			stump.append(n)
			continue
		if w in TREE_WORDS or ws in TREE_WORDS:
			out.tree.append(n)
		elif w in BOULDER_WORDS or ws in BOULDER_WORDS:
			out.boulder.append(n)
		elif w in TUFT_WORDS or ws in TUFT_WORDS:
			out.tuft.append(n)
		elif w in FLOWER_WORDS or ws in FLOWER_WORDS:
			out.flower.append(n)
	for c in out:
		(out[c] as Array).sort()
		if (out[c] as Array).is_empty():
			out[c] = base[c]
	stump.sort()
	out["stump"] = base["stump"] if stump.is_empty() else stump
	out["bush"] = bush if bush[0] != "" and bush[1] != "" else base["bush"]
	var wood := wood_classes(key, out.tree)
	if not wood.is_empty():
		wood_mix()                                # drawn once per run (a few ms), then tree_at only looks up
		out["wood"] = wood
	return out
