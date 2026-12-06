extends RefCounted
## The planet's other civilizations at runtime (lane civs, 2026-12-05). Owned by the Sim (sim.civs).
## DESIGN "Everything exists from day 1" + "Civilizations": placed from the seed when the world is
## created (old saves: only in land the player has not explored), then grown lazily: a civ's population,
## tech, settlement size and layout are pure functions of (seed, civ id, sim tick), computed only when
## someone asks (the view near a settlement, the map, later diplomacy/economy). The sim never ticks them:
## zero per-tick cost, and far civs cost nothing at all (work_count proves it in tests).
## Until stage 6 nobody acts: no attacks, trade or diplomacy. What civs do to the player's world today:
## their settlement sites are cleared land (WorldGen.civ_sites), the player can't build there
## ("belongs to <civ>") and the colony's gatherers don't harvest there.
##
## API for later lanes (map/minimap, stage 6 diplomacy, economy currencies):
##   civ_ids() -> Array[int]
##   civ(id, tick = now) -> {id, name, species, style, tech, tech_name, pop, color (0xRRGGBB), capital (sid),
##       capital_name, settlements: [sid], territory: [x, y, r]}   ({} if no such civ)
##   settlement(sid, tick = now) -> {id, civ, name, x, y, r, pop, tech, size, size_name, capital: bool}
##   settlements_in_rect(x, y, w, h) -> Array[int] sids whose site touches the tile rect (x wraps). No growth math.
##   territory_at(x, y) -> civ id or -1 (territories never overlap)
##   owner_at(x, y) -> civ id or -1: inside a settlement site (cleared, owned land)
##   layout(sid, tick = now) -> CivGen.stage() dict (buildings, walls, fields, roads, props), cached per stage

const CD = preload("res://sim/civs/civ_defs.gd")
const CivGen = preload("res://sim/civs/civ_gen.gd")
const Defs = preload("res://sim/defs.gd")

var seed := 0
var world
var _sim: WeakRef            # the Sim, for its tick (weak: the Sim owns us)
var civs := {}               # civ id -> static civ dict (CivGen.civ_params + name, territory, settlements)
var sets := {}               # settlement id -> static settlement dict (CivGen._settlement)
var placed := "seed"         # "seed" = placed at world creation; "old_save" = placed on loading an older save
var _site_chunks := {}       # chunk key -> [sid, ...] whose site overlaps the chunk
var _plans := {}             # sid -> CivGen.plan() (once per settlement, first time it is needed)
var _stages := {}            # sid -> [stage key, layout]: the last layout built
var work_count := 0          # growth evaluations (civ / settlement / layout); tests: far civs and ticks add 0
var plan_count := 0          # plans built
var _land                    # CivGen.Land: generated terrain by chunk, for layouts

# --- Setup ------------------------------------------------------------------------------------

## New world: place every civ from the seed (landing = the colony's landing tile).
func setup_new(p_seed: int, p_world, landing: Vector2i, sim = null) -> void:
	_begin(p_seed, p_world, sim)
	placed = "seed"
	assert(world.gen.civ_sites.is_empty(), "civs: placement must read the raw (uncleared) terrain")
	_take(CivGen.place(seed, world.gen, landing))

## Old save without civs: place them only in land the player has not explored. `explored` = chunk key ->
## true; `seen_pts` = tiles (colony, hero) round which OLD_SAVE_EXPLORED_R tiles also count as explored.
func setup_old_save(p_seed: int, p_world, landing: Vector2i, explored: Dictionary, seen_pts: Array, sim = null) -> void:
	_begin(p_seed, p_world, sim)
	placed = "old_save"
	assert(world.gen.civ_sites.is_empty(), "civs: placement must read the raw (uncleared) terrain")
	_take(CivGen.place(seed, world.gen, landing, explored, seen_pts))

func _begin(p_seed: int, p_world, sim) -> void:
	seed = p_seed
	world = p_world
	_sim = weakref(sim) if sim != null else null

func _take(r: Dictionary) -> void:
	civs = r.civs
	sets = r.settlements
	_install()

## Register the sites with world generation and drop any cached chunk they touch (regenerated cleared,
## with the player's diffs re-applied by World.get_chunk).
func _install() -> void:
	_site_chunks.clear()
	var by_chunk := {}
	var n := Defs.CHUNK_SIZE
	for sid in sets:
		var s: Dictionary = sets[sid]
		for cy in range(floori(float(int(s.y) - int(s.r)) / n), floori(float(int(s.y) + int(s.r)) / n) + 1):
			for cx in range(floori(float(int(s.x) - int(s.r)) / n), floori(float(int(s.x) + int(s.r)) / n) + 1):
				if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
					continue
				var k: int = cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)
				if not by_chunk.has(k):
					by_chunk[k] = []
					_site_chunks[k] = []
				by_chunk[k].append([int(s.x), int(s.y), int(s.r)])
				_site_chunks[k].append(sid)
	world.gen.civ_sites = by_chunk
	for k in by_chunk:
		world._cache.erase(k)          # World has no API for this; a cached site chunk must regenerate
		world.dirty_chunks[k] = true
		world.map_dirty[k] = true
	world._dep_cache.clear()

# --- Save (sim.to_dict key "civs"; optional: absent = an older save, placed on load) -------------

func to_save() -> Dictionary:
	var cl: Array = []
	for id in civs:
		var c: Dictionary = civs[id]
		cl.append([c.id, c.style, c.tech0, c.pop0, c.cap, c.half, c.name, c.territory, c.tech_steps, c.capital, c.settlements])
	var sl: Array = []
	for sid in sets:
		var s: Dictionary = sets[sid]
		sl.append([s.id, s.civ, s.idx, s.name, s.x, s.y, s.r, s.pop0, s.cap, s.half])
	return {"v": 1, "placed": placed, "civs": cl, "sets": sl}

## Restore saved civs (names and places are kept as saved). false if `d` is not a civs save.
func from_save(d, p_seed: int, p_world, sim = null) -> bool:
	if typeof(d) != TYPE_DICTIONARY or int(d.get("v", 0)) != 1:
		return false
	_begin(p_seed, p_world, sim)
	placed = String(d.get("placed", "seed"))
	var cl := {}
	for a in d.get("civs", []):
		var style := int(a[1])
		var steps: Array = []
		for t in a[8]:
			steps.append(int(t))
		var sids: Array = []
		for t in a[10]:
			sids.append(int(t))
		cl[int(a[0])] = {"id": int(a[0]), "style": style, "species": CD.STYLES[style].species, "color": CD.STYLES[style].map,
			"tech0": int(a[2]), "pop0": int(a[3]), "cap": int(a[4]), "half": int(a[5]), "name": String(a[6]),
			"territory": [int(a[7][0]), int(a[7][1]), int(a[7][2])], "tech_steps": steps, "capital": int(a[9]),
			"settlements": sids}
	var sl := {}
	for a in d.get("sets", []):
		sl[int(a[0])] = {"id": int(a[0]), "civ": int(a[1]), "idx": int(a[2]), "name": String(a[3]), "x": int(a[4]),
			"y": int(a[5]), "r": int(a[6]), "pop0": int(a[7]), "cap": int(a[8]), "half": int(a[9])}
	_take({"civs": cl, "settlements": sl})
	return true

# --- Queries ----------------------------------------------------------------------------------

func now() -> int:
	if _sim == null:
		return 0
	var s = _sim.get_ref()
	return int(s.tick) if s != null else 0

func civ_ids() -> Array:
	var ids := civs.keys()
	ids.sort()
	return ids

func civ(id: int, tick: int = -1) -> Dictionary:
	if not civs.has(id):
		return {}
	var t := now() if tick < 0 else tick
	work_count += 1
	var c: Dictionary = civs[id]
	var tech := CivGen.tech_at(c, t)
	var pop := 0
	for sid in c.settlements:
		pop += CivGen.pop_at(sets[sid], t)
	return {"id": id, "name": c.name, "species": c.species, "style": c.style, "tech": tech,
		"tech_name": CD.TECH_NAMES[tech], "pop": pop, "color": c.color, "capital": c.capital,
		"capital_name": sets[c.capital].name, "settlements": c.settlements.duplicate(),
		"territory": c.territory.duplicate()}

func settlement(sid: int, tick: int = -1) -> Dictionary:
	if not sets.has(sid):
		return {}
	var t := now() if tick < 0 else tick
	work_count += 1
	var s: Dictionary = sets[sid]
	var pop := CivGen.pop_at(s, t)
	var size := CivGen.size_tier(pop)
	return {"id": sid, "civ": s.civ, "name": s.name, "x": s.x, "y": s.y, "r": s.r, "pop": pop,
		"tech": CivGen.tech_at(civs[s.civ], t), "size": size, "size_name": CD.SIZE_NAMES[size],
		"capital": int(s.idx) == 0}

## Settlement ids whose site (circle) touches the tile rect [x, x + w) x [y, y + h). x wraps; w <= WORLD_W.
## Static geometry only: no growth evaluated (work_count unchanged).
func settlements_in_rect(x: int, y: int, w: int, h: int) -> Array:
	var out: Array = []
	for sid in sets:
		var s: Dictionary = sets[sid]
		var r: int = s.r
		var dx := posmod(int(s.x) - x, Defs.WORLD_W)        # site centre east of the rect's left edge
		var near_x := dx <= w + r or dx >= Defs.WORLD_W - r
		if near_x and int(s.y) + r >= y and int(s.y) - r < y + h:
			out.append(sid)
	out.sort()
	return out

func territory_at(x: int, y: int) -> int:
	for id in civs:
		var tr: Array = civs[id].territory
		var dx := Defs.wrap_dx(x, int(tr[0]))
		var dy := y - int(tr[1])
		if dx * dx + dy * dy <= int(tr[2]) * int(tr[2]):
			return id
	return -1

## Civ id owning the settlement site at (x, y), or -1. One dictionary lookup outside site chunks.
func owner_at(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return -1
	var l = _site_chunks.get((y / Defs.CHUNK_SIZE) * Defs.WORLD_WIDTH_CHUNKS + posmod(x, Defs.WORLD_W) / Defs.CHUNK_SIZE)
	if l == null:
		return -1
	for sid in l:
		var s: Dictionary = sets[sid]
		var dx := Defs.wrap_dx(x, int(s.x))
		var dy := y - int(s.y)
		if dx * dx + dy * dy <= int(s.r) * int(s.r):
			return int(s.civ)
	return -1

func civ_name(id: int) -> String:
	return String(civs[id].name) if civs.has(id) else ""

## Layout of settlement `sid` at `tick` (see CivGen.stage). The plan is built once per settlement; a
## stage is rebuilt only when the settlement gains a building, a field, a size tier or a tech tier.
func layout(sid: int, tick: int = -1) -> Dictionary:
	if not sets.has(sid):
		return {}
	var t := now() if tick < 0 else tick
	work_count += 1
	var s: Dictionary = sets[sid]
	var pop := CivGen.pop_at(s, t)
	var tech := CivGen.tech_at(civs[s.civ], t)
	var size := CivGen.size_tier(pop)
	var n := CivGen.buildings_for(pop)
	var nf := CivGen.fields_for(pop, tech)
	var key := ((n * 64 + nf) * 8 + tech) * 8 + size
	var st = _stages.get(sid)
	if st != null and int(st[0]) == key:
		return st[1]
	if not _plans.has(sid):
		_plans[sid] = CivGen.plan_new(seed, s)
		plan_count += 1
	if _land == null:
		_land = CivGen.Land.new(world)
	var lay := CivGen.stage(seed, _land, s, _plans[sid], n, tech, size, nf, civs[s.civ].species == "alien")
	lay["sid"] = sid
	lay["civ"] = s.civ
	lay["style"] = civs[s.civ].style
	lay["tech"] = tech
	lay["size"] = size
	lay["pop"] = pop
	lay["key"] = key
	_stages[sid] = [key, lay]
	return lay
