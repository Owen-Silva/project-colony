extends RefCounted
## The planet's other civilizations at runtime (lane civs, 2026-12-05). Owned by the Sim (sim.civs).
## DESIGN "Everything exists from day 1" + "Civilizations": placed from the seed when the world is
## created (old saves: only in land the player has not explored). Their sites and tech schedule are
## pure functions of (seed, civ id); their LIFE (lane civs2) is the macro sim in civ_life.gd (`life`):
## one coarse step per civ per game day (births, ageing, deaths, harvest, goods, trade between civs,
## famine, crashes, migration to other civs and to the player's families, collapse into ruins), spread
## over the day. sim.gd calls step(tick) only when tick >= next_due (one compare per tick).
## Settlement population = the civ's population shared by settlement cap; layouts follow it (grow, shrink
## with abandoned buildings, ruins after a fall). View queries never run growth maths: work_count counts
## them (tests: far civs cost nothing).
## Agreements with players: sim/civs/diplo.gd; no attacks yet. What civs do to the player's world today: their settlement
## sites are cleared land (WorldGen.civ_sites), the player can't build there ("belongs to <civ>"), the
## colony's gatherers don't harvest there, and their emigrants may come to the player (families).
##
## API for later lanes (map/minimap, stage 6 diplomacy, economy currencies):
##   civ_ids() -> Array[int]
##   civ(id) -> {id, name, species, style, tech, tech_name, pop, color (0xRRGGBB), capital (sid),
##       capital_name, settlements: [sid], territory: [x, y, r], alive, mood, cause}   ({} if no such civ)
##   settlement(sid) -> {id, civ, name, x, y, r, pop, tech, size, size_name, capital: bool, ruins: bool,
##       mood, cause, line ("Name: 123 people. Thriving: full granaries")}
##   summary(id) -> CivLife.summary (population by band, food/goods stock, surplus/shortage lists, wealth,
##       stability, mood + cause line, prices, recent events with causes, totals)
##   prices(id) -> {"food": coins per 100, "goods": coins per 100, "money": bool (coin; else barter)}
##   player_trade(id, food_pm, goods_pm, coin_mills, tick) -> bool: the player's trade lands in the civ's stocks
##       (the only way sim/trade.gd changes a civ)
##   news(n) -> last n events, every civ: [{tick, civ, kind, text}], newest last
##   groups_on_road() -> migrant groups walking now: [{from, to (-1 = the player), adults, children,
##       elders, reason, arrive (tick), home (walking back)}]
##   (the tick argument of civ/settlement/layout is ignored since lane civs2: life is the live state)
##   settlements_in_rect(x, y, w, h) -> Array[int] sids whose site touches the tile rect (x wraps). No growth math.
##   territory_at(x, y) -> civ id or -1 (territories never overlap)
##   owner_at(x, y) -> civ id or -1: inside a settlement site (cleared, owned land)
##   layout(sid, tick = now) -> CivGen.stage() dict (buildings, walls, fields, roads, props), cached per stage

const CD = preload("res://sim/civs/civ_defs.gd")
const CivGen = preload("res://sim/civs/civ_gen.gd")
const CivLife = preload("res://sim/civs/civ_life.gd")
const Player = preload("res://sim/player.gd")
const Defs = preload("res://sim/defs.gd")

var seed := 0
var world
var _sim: WeakRef            # the Sim, for its tick (weak: the Sim owns us)
var civs := {}               # civ id -> static civ dict (CivGen.civ_params + name, territory, settlements)
var sets := {}               # settlement id -> static settlement dict (CivGen._settlement)
var placed := "seed"         # "seed" = placed at world creation; "old_save" = placed on loading an older save
var _site_chunks := {}       # chunk key -> [sid, ...] whose site overlaps the chunk
var _plans := {}             # sid -> CivGen.plan() (once per settlement, first time it is needed)
var frozen := {}             # sid -> [n, nf, tech, size]: a town with soldiers fighting in it keeps its stage (town_fight.gd owns this; never saved here)
var held := {}               # sid -> the row of a town a player keeps (held_towns.gd owns this; never saved here)
var _stages := {}            # sid -> [stage key, layout]: the last layout built
var work_count := 0          # growth evaluations (civ / settlement / layout); tests: far civs and ticks add 0
var plan_count := 0          # plans built
var _land                    # CivGen.Land: generated terrain by chunk, for layouts
var life                     # CivLife: every civ's macro life (lane civs2)
var next_due := 1 << 60      # sim.gd: call step(tick) when tick >= this (mirrors life.next_due)

# --- Setup ------------------------------------------------------------------------------------

## New world: place every civ from the seed (landing = the colony's landing tile).
func setup_new(p_seed: int, p_world, landing: Vector2i, sim = null) -> void:
	_begin(p_seed, p_world, sim)
	placed = "seed"
	assert(world.gen.civ_sites.is_empty(), "civs: placement must read the raw (uncleared) terrain")
	_take(CivGen.place(seed, world.gen, landing))
	_start_life(null)

## Old save without civs: place them only in land the player has not explored. `explored` = chunk key ->
## true; `seen_pts` = tiles (colony, hero) round which OLD_SAVE_EXPLORED_R tiles also count as explored.
func setup_old_save(p_seed: int, p_world, landing: Vector2i, explored: Dictionary, seen_pts: Array, sim = null) -> void:
	_begin(p_seed, p_world, sim)
	placed = "old_save"
	assert(world.gen.civ_sites.is_empty(), "civs: placement must read the raw (uncleared) terrain")
	_take(CivGen.place(seed, world.gen, landing, explored, seen_pts))
	_start_life(null)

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
	return {"v": 1, "placed": placed, "civs": cl, "sets": sl, "life": life.to_save() if life != null else null}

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
	_start_life(d.get("life"))
	return true

# --- Life (lane civs2: sim/civs/civ_life.gd) ----------------------------------------------------

## Start every civ's macro life now: from `saved` (civs save "life" key), else from the growth curve at
## the current tick (new game: pop0; an older save: the curve's population then), with land sampled once.
func _start_life(saved) -> void:
	var t := now()
	life = CivLife.new()
	var have: Dictionary = saved.get("civ", {}) if typeof(saved) == TYPE_DICTIONARY else {}
	for id in civ_ids():
		var c: Dictionary = civs[id]
		var room := 0
		var pop := 0
		for sid in c.settlements:
			room += int(sets[sid].cap)
			pop += CivGen.pop_at(sets[sid], t)
		var cap: Dictionary = sets[c.capital]
		var land: Array = [100, 100] if have.has(str(id)) else land_of(id)
		life.add_civ(id, {"name": c.name, "x": cap.x, "y": cap.y, "tech0": c.tech0, "tech_steps": c.tech_steps,
			"room": room, "pop": pop, "fert": land[0], "mat": land[1]})
	life.finish(seed, t)
	if typeof(saved) == TYPE_DICTIONARY:
		life.from_save(saved)
	next_due = life.next_due

## The sim's hook: run whatever is due (a civ's day, a migrant group arriving at its destination).
func step(tick: int) -> void:
	if life == null or tick < life.next_due:
		return
	var s = _sim.get_ref() if _sim != null else null
	life.step(tick, _colonies(s))
	next_due = life.next_due

## MP-WORLD: what civ life steps against: one player = that colony (the single-player call, no allocation);
## more = every player colony in pid order, and the players' civ names for shared news.
func _colonies(s):
	if s == null:
		return null
	var ps = s.get("players")
	if ps == null or ps.is_empty():
		return s.colony
	if ps.size() == 1:
		return ps[0].colony
	var cols: Array = []
	var names: Array = []
	for p in ps:
		cols.append(p.colony)
		names.append(civ_name(Player.civ_id_of(int(p.pid))))
	life.player_names = names
	return cols

## Run every due step up to `tick` against `colony` (tests and soaks; the sim uses step()). `colony` may also be
## an Array of colonies indexed by pid (civ_life.step).
func advance_to(tick: int, colony = null) -> void:
	life.advance_to(tick, colony)
	next_due = life.next_due

## [fertility %, materials %] of a civ's territory (7x7 samples of generated terrain; 100 = average).
const _FOOD_SCORE := [100, 60, 20, 30, 70, 5, 0, 90, 40, 80, 80, 60, 100, 100, 100, 90]
const _MAT_SCORE := [30, 100, 90, 20, 0, 100, 0, 40, 90, 60, 30, 70, 30, 30, 30, 40]
func land_of(id: int) -> Array:
	var tr: Array = civs[id].territory
	var r: int = tr[2]
	var f := 0
	var m := 0
	var n := 0
	for j in 7:
		for i in 7:
			var y := clampi(int(tr[1]) + (j - 3) * r / 3, 0, Defs.WORLD_H - 1)
			var tt: int = world.gen.terrain_at(int(tr[0]) + (i - 3) * r / 3, y)
			f += int(_FOOD_SCORE[tt])
			m += int(_MAT_SCORE[tt])
			n += 1
	return [40 + f * 75 / (n * 100), 40 + m * 100 / (n * 100)]

func summary(id: int) -> Dictionary:
	return life.summary(id, now()) if life != null else {}

## The player's trade with civ `id` (lane trade's caravans call this at each swap; trade never writes
## civs.life itself): food_pm / goods_pm = pm of the civ's food / goods it received (+) or gave (-),
## coin_mills = coin it received (+) or paid (-). Lands in its macro stocks (each floors at 0) through
## CivLife.player_trade. false = no life yet or no such civ (nothing changed).
func player_trade(id: int, food_pm: int, goods_pm: int, coin_mills: int, tick: int) -> bool:
	if life == null:
		return false
	return life.player_trade(id, food_pm, goods_pm, coin_mills, tick)

func prices(id: int) -> Dictionary:
	var s := summary(id)
	if s.is_empty():
		return {}
	return {"food": int(s.prices.food), "goods": int(s.prices.goods), "money": bool(s.money)}

## Read-only: one civ's daily numbers for the money markets (sim/econ/civ_money.gd). Milli-units a day; the harvest
## is corrected for the season of the civ's last step, so a normal winter does not read as a crash. {} = unknown.
func macro(id: int) -> Dictionary:
	if life == null or not civs.has(id) or not life.civ.has(id):
		return {}
	var c = life.civ[id]
	var season: int = life.LC.season_of(now())
	var last: int = life.LC.season_of(maxi(0, int(c.next) - life.LC.DAY_TICKS))
	var food: int = int(c.prod) * 95 / int(CD.SEASON_FOOD_PCT[last])     # 95 = the four seasons' mean
	var goods: int = int(c.gprod)
	if food == 0 and goods == 0 and c.alive:
		food = int(c.need)
		goods = int(c.gneed)
	return {"name": String(civs[id].name), "alive": bool(c.alive), "tech": int(c.tech), "pop": int(life.pop_of(id)),
		"stab": int(c.stab), "wealth": int(c.wealth), "need": int(c.need), "food_out": food, "goods_out": goods,
		"food_price": int(life.price_of(c, life.FOOD, season)), "goods_price": int(life.price_of(c, life.GOODS, season))}

func news(n: int = 10) -> Array:
	var out: Array = []
	if life == null:
		return out
	for i in range(maxi(0, life.news.size() - n), life.news.size()):
		var e: Array = life.news[i]
		out.append({"tick": int(e[0]), "civ": int(e[1]), "kind": String(e[2]), "text": String(e[3])})
	return out

func groups_on_road() -> Array:
	var out: Array = []
	if life == null:
		return out
	for g in life.groups:
		out.append({"from": int(g.from), "to": int(g.to), "adults": int(g.adults), "children": int(g.children),
			"elders": int(g.elders), "reason": String(g.reason), "arrive": int(g.arrive), "home": bool(g.home),
			"pid": CivLife.pid_of_dest(int(g.to)) if not bool(g.home) else -1})   # MP-WORLD: the player it walks to, -1 = a civ
	return out

## A settlement's share of its civ's people (by settlement cap; the capital takes the remainder).
func _share(sid: int, people: int) -> int:
	var s: Dictionary = sets[sid]
	var c: Dictionary = civs[s.civ]
	var tot := 0
	for x in c.settlements:
		tot += int(sets[x].cap)
	if int(c.capital) != sid:
		return people * int(s.cap) / maxi(1, tot)
	var rest := people
	for x in c.settlements:
		if x != sid:
			rest -= people * int(sets[x].cap) / maxi(1, tot)
	return maxi(0, rest)

## A settlement left its civ or came back (held_towns.gd): what _start_life would make of it now.
func resettle(id: int) -> void:
	var c: Dictionary = civs[id]
	var room := 0
	for sid in c.settlements:
		room += int(sets[sid].cap)
	var cs = life.civ[id]
	cs.room0 = maxi(1, room)
	var cap: Dictionary = sets[c.capital]
	if cs.x != int(cap.x) or cs.y != int(cap.y):
		cs.x = int(cap.x)
		cs.y = int(cap.y)
		life.neighbours()

func _life_pop(sid: int) -> int:
	if held.has(sid):
		return (int(held[sid].ch) + int(held[sid].ad) + int(held[sid].el)) / 1000
	return _share(sid, life.pop_of(int(sets[sid].civ))) if life != null else CivGen.pop_at(sets[sid], now())

func _life_tech(id: int, t: int) -> int:
	return int(life.civ[id].tech) if life != null and life.civ.has(id) else CivGen.tech_at(civs[id], t)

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
	var tech := _life_tech(id, t)
	var pop := 0
	if life != null:
		pop = life.pop_of(id)
	else:
		for sid in c.settlements:
			pop += CivGen.pop_at(sets[sid], t)
	var lc = life.civ[id] if life != null else null
	return {"id": id, "name": c.name, "species": c.species, "style": c.style, "tech": tech,
		"tech_name": CD.TECH_NAMES[tech], "pop": pop, "color": c.color, "capital": c.capital,
		"capital_name": sets[c.capital].name, "settlements": c.settlements.duplicate(),
		"territory": c.territory.duplicate(), "alive": lc == null or lc.alive,
		"mood": "steady" if lc == null else lc.mood, "cause": "" if lc == null else lc.cause}

func settlement(sid: int, tick: int = -1) -> Dictionary:
	if not sets.has(sid):
		return {}
	var t := now() if tick < 0 else tick
	work_count += 1
	var s: Dictionary = sets[sid]
	var pop := _life_pop(sid)
	if held.has(sid):   # a player keeps it: its people, not the civ's
		var h: Dictionary = held[sid]
		var hs := CivGen.size_tier(pop)
		var how: String = "They have nothing to eat" if int(h.hungry) != 0 else ("They want to be free" if int(h.unrest) >= 500 else "They live in peace")
		return {"id": sid, "civ": s.civ, "name": s.name, "x": s.x, "y": s.y, "r": s.r, "pop": pop, "tech": int(h.tech),
			"size": hs, "size_name": CD.SIZE_NAMES[hs], "capital": false, "ruins": false, "held": int(h.pid),
			"mood": "hungry" if int(h.hungry) != 0 else ("restless" if int(h.unrest) >= 500 else "steady"), "cause": how,
			"line": "%s: %d people. %s" % [s.name, pop, how]}
	var lc = life.civ[int(s.civ)] if life != null else null
	var ruins: bool = lc != null and not lc.alive
	var size := CivGen.size_tier(pop if not ruins else _share(sid, life.peak_of(int(s.civ))))
	var mood: String = "steady" if lc == null else lc.mood
	var cause: String = "" if lc == null else lc.cause
	var line := "%s (%s): %s" % [s.name, civs[s.civ].name, cause] if ruins else 		"%s (%s): %d people. %s" % [s.name, civs[s.civ].name, pop, cause]
	return {"id": sid, "civ": s.civ, "name": s.name, "x": s.x, "y": s.y, "r": s.r, "pop": pop,
		"tech": _life_tech(int(s.civ), t), "size": size, "size_name": "ruins" if ruins else CD.SIZE_NAMES[size],
		"capital": int(civs[s.civ].capital) == sid, "ruins": ruins, "mood": mood, "cause": cause, "line": line}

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

## An AI civ's name, or a player's (MP-WORLD: virtual civ id Player.civ_id_of(pid), net/MP_CONTRACT.md 1): their
## civ name, else "<username>'s colony", else "your colony" (single player: no names), "" when unknown.
func civ_name(id: int) -> String:
	if civs.has(id):
		return String(civs[id].name)
	var pid := Player.pid_of_civ(id)
	if pid < 0:
		return ""
	var s = _sim.get_ref() if _sim != null else null
	var ps = s.get("players") if s != null else null
	if ps == null or pid >= ps.size():
		return ""
	var p = ps[pid]
	if String(p.civ) != "":
		return String(p.civ)
	if String(p.name) != "":
		return "%s's colony" % String(p.name)
	return "your colony" if ps.size() == 1 else "colony %d" % (pid + 1)

## Layout of settlement `sid` now (see CivGen.stage). The plan is built once per settlement; a stage is
## rebuilt only when the settlement gains or loses a building, a field, a size tier or a tech tier.
## Lane civs2: the buildings are those of its PEAK population (a shrinking town keeps its empty houses
## until they fade, CD.RUIN_FADE_DAYS); "occupied" = how many of `buildings` (a prefix: the inner ones)
## are lived in, the rest are abandoned; "ruins" = the civ has fallen (nothing occupied, no fields).
func layout(sid: int, tick: int = -1) -> Dictionary:
	if not sets.has(sid):
		return {}
	var t := now() if tick < 0 else tick
	work_count += 1
	var s: Dictionary = sets[sid]
	var mine = held.get(sid)
	var ruins: bool = mine == null and life != null and not life.alive(int(s.civ))
	var pop := 0 if ruins else _life_pop(sid)
	var peak := maxi(pop, int(mine.peak) / 1000 if mine != null else _share(sid, life.peak_of(int(s.civ)))) if life != null else pop
	var tech := _life_tech(int(s.civ), t) if mine == null else int(mine.tech)
	var size := CivGen.size_tier(peak)
	var n := CivGen.buildings_for(peak)
	var occ := 0 if ruins else mini(n, CivGen.buildings_for(pop))
	var nf := 0 if ruins else CivGen.fields_for(pop, tech)
	if frozen.has(sid):
		var fz: Array = frozen[sid]
		n = fz[0]
		nf = fz[1]
		tech = fz[2]
		size = fz[3]
		occ = mini(occ, n)
	var skey := ((n * 64 + nf) * 8 + tech) * 8 + size          # what CivGen.stage depends on
	var key := (skey * 512 + occ) * 2 + (1 if ruins else 0)
	var st = _stages.get(sid)
	if st != null and int(st[0]) == key:
		st[1]["pop"] = pop                                        # people change more often than the key
		return st[1]
	if st != null and int(st[0]) / 1024 == skey:                # only occupancy changed: same stage
		var re: Dictionary = (st[1] as Dictionary).duplicate()
		re["pop"] = pop
		re["occupied"] = occ
		re["ruins"] = ruins
		re["key"] = key
		_stages[sid] = [key, re]
		return re
	if not _plans.has(sid):
		_plans[sid] = CivGen.plan_new(seed, s)
		plan_count += 1
	if _land == null:
		_land = CivGen.Land.new(world)
	var lay := CivGen.stage(seed, _land, s, _plans[sid], n, tech, size, nf, civs[s.civ].species == "alien")
	lay["sid"] = sid
	lay["civ"] = s.civ
	lay["style"] = civs[s.civ].style
	lay["n"] = n
	lay["nf"] = nf
	lay["tech"] = tech
	lay["size"] = size
	lay["pop"] = pop
	lay["occupied"] = occ
	lay["ruins"] = ruins
	lay["key"] = key
	_stages[sid] = [key, lay]
	return lay
