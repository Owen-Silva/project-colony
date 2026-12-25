extends RefCounted
## What a civ's soldiers do at the player's place besides robbing it (lane war-l5; civ_war.gd owns the march):
##  OUTPOST  one of his outposts in or beside the civ's land, on Chill too. Held HOLD_TICKS without a standing soldier of
##           his within REACH, it is theirs and its store is lost (once: a held outpost is never chosen again). The row
##           stays in his colony with "held" = civ id + 1: no store, no porters, nothing new on its land. His own
##           soldiers, there for HOLD_TICKS with none of theirs within REACH, win it back, empty.
##  SIEGE    Hard only, civ tech TECH_MIN or more, and only after an earlier host has failed against this player: they
##           go from building to building and break up to SIEGE_FALLS of them (never the crate; walls in their way fall
##           by the army's own rule). Defenders within REACH stop it, as in a siege between players (sim.gd _rel_siege).
## One aim a trip: neither takes goods home. Nothing starts while the player is offline, and nothing goes on once
## his shield is up (civ_war._on).
## Everything here is saved and hashed only while there is something in it.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const Relations = preload("res://sim/army/relations.gd")
const Outp = preload("res://sim/outposts.gd")
const Levels = preload("res://sim/levels.gd")
const Pad = preload("res://sim/space/pad.gd")

const RAID := 1                 # = CivWar.Aim (civ_war.gd preloads this file; test_civ_siege.gd holds the two together)
const OUTPOST := 2
const SIEGE := 3
const RETAKE := 4             # a town of theirs he holds (the rules: held_towns.gd)
const HERE := 3                 # = CivWar.St.HERE

const PASS_TICKS := 30          # = CivWar.PASS_TICKS
const HOLD_TICKS := 30 * 60     # 60 seconds
const REACH := Raids.LOOT_REACH_TILES
const BESIDE := 10              # tiles between the outpost's land and the civ's that still count as beside it
const TECH_MIN := 2
const SIEGE_FALLS := 5          # buildings a siege breaks before it goes home

var posts := {}       # outpost id * 8 + pid -> [civ id, 1 = it is theirs (0 = being taken), ticks the taking or winning back has run]
var failed := {}      # civ id * 8 + pid -> 1: a host of theirs came to him and went home with nothing, or not at all
var done := {}        # civ id -> what its host at work has done: buildings broken, or 1 for the outpost it took

# --- Choosing ----------------------------------------------------------------------------------

## A host was just raised against the home (civ_war.gd _muster): does it come for something else?
func choose(sim, war, r: Dictionary) -> void:
	var cid := int(r.cid)
	var pid := int(r.pid)
	var c = war._cs(cid)
	if sim.held_towns.aim_at(sim, war, r):
		return
	if sim.difficulty == Defs.Difficulty.HARD and int(c.tech) >= TECH_MIN and failed.has(cid * 8 + pid):
		r.aim = SIEGE
		return
	var b = _outpost_near(sim, cid, war._colony(sim, pid), Vector2i(c.x, c.y))
	if b == null:
		return
	var at := _mid(b)
	var e: Vector2i = war._edge_to(sim, cid, at)
	if e.x < 0:
		return
	r.aim = OUTPOST
	r.tx = at.x
	r.ty = at.y
	r.ex = e.x
	r.ey = e.y
	r.arrive_tick = int(r.launch_tick) + war._walk(c, at)

## What they come for, said with the warning ("" = goods, as ever).
static func want(aim: int, town := "the town you hold") -> String:
	if aim == OUTPOST:
		return "They come to take your outpost and all that is in its store."
	if aim == SIEGE:
		return "They come to break your walls and buildings."
	if aim == RETAKE:
		return "They come to take back %s." % town
	return ""

func warn(sim, r: Dictionary) -> void:
	var w := want(int(r.aim), sim.held_towns.target_town(r)) if int(r.aim) == RETAKE else want(int(r.aim))
	if w != "":
		_tell(sim, int(r.cid), int(r.pid), w)

## News lines of a host that never comes near the town.
static func words(sim, r: Dictionary, text: String) -> String:
	if int(r.aim) == RETAKE:
		return text.replace("your colony", sim.held_towns.target_town(r))
	return text.replace("your colony", "your outpost") if int(r.aim) == OUTPOST else text

## They leave now: sets the aim of the trip (a plan that no longer holds turns into a raid) and returns where they go.
func launch(sim, war, r: Dictionary) -> Vector2i:
	var col = war._colony(sim, int(r.pid))
	if int(r.aim) == OUTPOST or int(r.aim) == RETAKE:
		if _post(col, r) != null if int(r.aim) == OUTPOST else sim.held_towns.target(r) >= 0:
			return Vector2i(int(r.tx), int(r.ty))
		var e: Vector2i = war._edge(sim, int(r.cid), int(r.pid))
		if e.x >= 0:
			r.ex = e.x
			r.ey = e.y
	elif int(r.aim) == SIEGE and sim.difficulty == Defs.Difficulty.HARD:
		return col.home
	r.aim = RAID
	return col.home

## The finished outpost nearest to the civ's land, if its own land lies in or beside that (the first built on a tie).
func _outpost_near(sim, cid: int, col, town: Vector2i) -> Variant:
	var best = null
	var bd := BESIDE + 1
	var g = sim.world.gen
	for b in col.buildings:
		if String(b.kind) != Outp.KIND or not bool(b.done) or b.has("held"):
			continue
		var at := _mid(b)
		if g.gen_ver >= 2 and g.land_label(at.x, at.y) != g.land_label(posmod(town.x, Defs.WORLD_W), town.y):
			continue   # (nobody walks over water)
		for sid in sim.civs.sets:   # (the smallest gap: the order does not matter)
			var s: Dictionary = sim.civs.sets[sid]
			if int(s.civ) != cid or sim.held_towns.rows.has(sid):
				continue
			var gap := _gap(at, Vector2i(int(s.x), int(s.y)), Defs.OUTPOST_R + int(s.r), bd)
			if gap < bd:
				bd = gap
				best = b
	return best

## Whole tiles between two circles whose radii add up to rr (0 = they touch), or `most` if it is no less than that.
static func _gap(a: Vector2i, b: Vector2i, rr: int, most: int) -> int:
	var dx: int = Defs.wrap_dx(a.x, b.x)
	var dy := a.y - b.y
	var d2 := dx * dx + dy * dy
	for g in most:
		if d2 <= (rr + g) * (rr + g):
			return g
	return most

static func _mid(b: Dictionary) -> Vector2i:
	return Vector2i(posmod(int(b.x) + int(b.w) / 2, Defs.WORLD_W), int(b.y) + int(b.h) / 2)

## The outpost this host goes for, while it still stands and is still his.
static func _post(col, r: Dictionary) -> Variant:
	if col == null:
		return null
	for b in col.buildings:
		if String(b.kind) == Outp.KIND and bool(b.done) and not b.has("held") and _mid(b) == Vector2i(int(r.tx), int(r.ty)):
			return b
	return null

# --- At work -----------------------------------------------------------------------------------

## One pass of a host at the player's place, its first soldier at `at`. True = nothing (more) to do here.
func here(sim, war, r: Dictionary, at: Vector2i, standing: int) -> bool:
	if not war._on(sim, int(r.pid)):
		return true   # (his shield is up: they leave him alone)
	if int(r.aim) == RETAKE:
		return sim.held_towns.retake(sim, r)
	if int(r.aim) == OUTPOST:
		return _hold(sim, war, r)
	return _break(sim, war, r, at, standing)

func _hold(sim, war, r: Dictionary) -> bool:
	var cid := int(r.cid)
	var pid := int(r.pid)
	var col = war._colony(sim, pid)
	var found = _post(col, r)
	if found == null:
		return true
	var b: Dictionary = found
	var goal := _mid(b)
	var key := int(b.id) * 8 + pid
	var p: Array = posts.get(key, [cid, 0, 0])
	if int(p[0]) != cid:
		return false   # (another civ's soldiers are at it)
	if not _any_near(sim, war, r, goal) or _guarded(sim, AD.player_faction(pid), goal):
		posts.erase(key)
		return false
	if not posts.has(key):
		_tell(sim, cid, pid, "Soldiers of %s are taking your outpost. Send soldiers there within 60 seconds to keep it and its store." % war._name(sim, r))
	p[2] = int(p[2]) + PASS_TICKS
	posts[key] = p
	if int(p[2]) <= HOLD_TICKS:
		return false
	var lost := Outp._total(b)
	col._release_all_for(int(b.id))
	col.set_workers(int(b.id), 0)
	b.erase("ostore")
	b["held"] = cid + 1
	Outp.on_change(col, b)
	posts[key] = [cid, 1, 0]
	done[cid] = 1
	col.note_away("posts")
	col.note_away("goods", lost)
	_tell(sim, cid, pid, "%s took your outpost%s. Keep your soldiers there for 60 seconds to win it back." % [war._name(sim, r),
		" and the %d goods in its store" % lost if lost > 0 else ""])
	return true

## Any soldier of the host on his feet, not running, is at `goal` (the first one may be held up on the way).
static func _any_near(sim, war, r: Dictionary, goal: Vector2i) -> bool:
	var army = sim.army
	for u in war._units(sim, r):
		if army.state[u] != AD.St.DOWNED and army.state[u] != AD.St.ROUT \
				and war._dist(army.x[u] / AD.SUB, army.y[u] / AD.SUB, goal.x, goal.y) <= REACH:
			return true
	return false

func _break(sim, war, r: Dictionary, at: Vector2i, standing: int) -> bool:
	if sim.difficulty != Defs.Difficulty.HARD:
		return true
	var cid := int(r.cid)
	var pid := int(r.pid)
	var col = war._colony(sim, pid)
	var found = _next(sim, col, at)
	if found == null:
		return true
	var b: Dictionary = found
	var goal := _mid(b)
	if int(r.tx) != goal.x or int(r.ty) != goal.y:
		r.tx = goal.x
		r.ty = goal.y
		war._orders(sim, r, AD.Op.MOVE, goal.x, goal.y)
	if col.dist_to_building(at, b) > REACH or _guarded(sim, AD.player_faction(pid), at):
		return false
	if sim.relations.add_bld_damage(pid, int(b.id), standing * Relations.BLD_DMG_PER_MAN) < sim._bld_hp(b):
		return false
	_fall(sim, col, pid, b)
	_tell(sim, cid, pid, "Soldiers of %s destroyed your %s." % [war._name(sim, r), Levels.name_of(b).to_lower() + Pad.on_it(b)])
	done[cid] = int(done.get(cid, 0)) + 1
	return int(done[cid]) >= SIEGE_FALLS or _next(sim, col, at) == null

## The building at home nearest to them that they can walk to (the crate, buildings[0], excepted), or null.
static func _next(sim, col, at: Vector2i) -> Variant:
	var best = null
	var bd := 1 << 30
	var g = sim.world.gen
	var l: int = g.land_label(col.home.x, col.home.y) if g.gen_ver >= 2 else 0
	for i in range(1, col.buildings.size()):
		var b: Dictionary = col.buildings[i]
		var d: int = col.dist_to_building(at, b)
		if d >= bd or String(b.kind) == Outp.KIND:
			continue
		var m := _mid(b)
		if Defs.tile_dist(m, col.home) > Defs.COLONY_RADIUS or (g.gen_ver >= 2 and g.land_label(m.x, m.y) != l):
			continue
		bd = d
		best = b
	return best

## As a building lost in a siege between players (sim.gd _rel_siege_fall), without the relations between players.
static func _fall(sim, col, pid: int, b: Dictionary) -> void:
	sim.relations.clear_bld(pid, int(b.id))
	col._release_all_for(int(b.id))
	if b.kind == "ranch":
		col._free_sheep(b, int(b.get("herd", 0)))
	col._remove_building(b)
	col.note_away("lost")

## The host turns back, or none of it is left. got = goods it took; called_off = peace, a shield, hunger: that is no
## failure. Returns what a siege broke, or 1 for an outpost taken.
func leave(sim, r: Dictionary, got: int, called_off: bool) -> int:
	var cid := int(r.cid)
	var n := int(done.get(cid, 0))
	done.erase(cid)
	var key := cid * 8 + int(r.pid)
	if n + got > 0:
		failed.erase(key)
	elif not called_off:
		failed[key] = 1
	if int(r.aim) == SIEGE:
		sim._rel_bld_prune()
	return n

# --- Every pass --------------------------------------------------------------------------------

## The outposts they hold (civ_war.gd step, after the hosts): his soldiers win them back; a fallen civ holds nothing.
func step(sim, war) -> void:
	for cid in _sorted(done):
		if not _at_work(war, cid):
			done.erase(cid)
	for key in _sorted(posts):
		var p: Array = posts[key]
		var cid := int(p[0])
		var pid: int = key % 8
		var col = war._colony(sim, pid)
		var b = col.building(key / 8) if col != null else null
		if int(p[1]) == 0:
			if b == null or not _at_work(war, cid):
				posts.erase(key)
			continue
		if b == null or not b.has("held"):
			posts.erase(key)
			continue
		if int(b.workers) > 0:
			col.set_workers(int(b.id), 0)
		var c = war._cs(cid)
		if c == null or not c.alive:
			_give_back(col, b, key)
			_tell(sim, cid, pid, "%s has fallen. Your outpost is yours again." % war._name(sim, {"cid": cid}))
			continue
		var at := _mid(b)
		if not _guarded(sim, AD.player_faction(pid), at) or _guarded(sim, AD.Faction.CIV_FIRST + cid, at):
			p[2] = 0
			continue
		p[2] = int(p[2]) + PASS_TICKS
		if int(p[2]) > HOLD_TICKS:
			_give_back(col, b, key)
			_tell(sim, cid, pid, "You won your outpost back from %s. Its store is empty." % war._name(sim, {"cid": cid}))

func _give_back(col, b: Dictionary, key: int) -> void:
	b.erase("held")
	Outp.on_change(col, b)
	posts.erase(key)

## A soldier of faction f who can still fight is there: one who is down, runs for his life or has lost his nerve guards
## nothing (the rule of the towns, town_fight.gd).
static func _guarded(sim, f: int, at: Vector2i) -> bool:
	return sim.town_fight._guarded(sim.army, f, [at.x, at.y], REACH)

static func _at_work(war, cid: int) -> bool:
	return war.rows.has(cid) and int(war.rows[cid].state) == HERE and int(war.rows[cid].aim) >= OUTPOST

## Seconds this player's soldiers have held an outpost he lost, of 60.
func back_seconds(pid: int, bid: int) -> int:
	var p: Array = posts.get(bid * 8 + pid, [0, 0, 0])
	return clampi((int(p[2]) - PASS_TICKS) / 30, 0, 60) if int(p[1]) == 1 else 0

## The quarrel is over: the next one starts without this memory.
func forgive(cid: int, pid: int) -> void:
	failed.erase(cid * 8 + pid)

## The player starts over.
func on_restart(pid: int) -> void:
	for key in failed.keys():
		if int(key) % 8 == pid:
			failed.erase(key)
	for key in posts.keys():
		if int(key) % 8 == pid:
			posts.erase(key)

static func _tell(sim, cid: int, pid: int, text: String) -> void:
	if sim.diplo != null:
		sim.diplo._tell(sim, cid, pid, text)

# --- Save / hash -------------------------------------------------------------------------------

func has_state() -> bool:
	return not (posts.is_empty() and failed.is_empty() and done.is_empty())

static func _sorted(d: Dictionary) -> Array:
	var ks: Array = d.keys()
	ks.sort()
	return ks

func canonical() -> Array:
	if not has_state():
		return []
	var a: Array = ["siege", posts.size(), failed.size(), done.size()]
	for k in _sorted(posts):
		a.append(k)
		a.append_array(posts[k])
	a.append_array(_sorted(failed))
	for k in _sorted(done):
		a.append(k)
		a.append(done[k])
	return a

func to_dict() -> Dictionary:
	return {"posts": _sorted(posts).map(func(k): return [k] + posts[k]), "failed": _sorted(failed),
		"done": _sorted(done).map(func(k): return [k, done[k]])}

func from_dict(d: Dictionary) -> void:
	posts = {}
	failed = {}
	done = {}
	for o in d.get("posts", []):
		if typeof(o) == TYPE_ARRAY and o.size() == 4:
			posts[int(o[0])] = [int(o[1]), int(o[2]), int(o[3])]
	for k in d.get("failed", []):
		failed[int(k)] = 1
	for o in d.get("done", []):
		if typeof(o) == TYPE_ARRAY and o.size() == 2:
			done[int(o[0])] = int(o[1])
