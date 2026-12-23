extends SceneTree
## Lane late-fast: every kept answer of sim/colony.gd (campfire_tiles, capacity, idle_blds) worked out twice, on every
## call, for whole game days in a busy town: tests/look_town.gd (both players place, cancel, upgrade, set priorities; every
## panel is read between every two steps) plus, in both copies alike, houses that burn down, a firm that goes
## bankrupt and has its building pulled down, and soldiers of player 0 who knock down buildings of player 1.
##   godot --headless --path . -s tools/kept_long.gd -- --days=3 --families=60 --seed=4242
## One line at the end: "KEPT GATE OK|BAD ...". OK needs no wrong answer, equal copies and every event seen.

const Town = preload("res://tests/look_town.gd")
const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const ArmyCmd = preload("res://sim/army/commands_army.gd")
const Player = preload("res://sim/player.gd")
const Rel = preload("res://sim/army/relations.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Hazards = preload("res://sim/hazards.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")

const CHUNK := 100
const HARD_FROM := 6000        # fires burn a building down on Hard only
const UP_AFTER := 1500         # an upgrade that stood this long is finished here (the script keeps the store too low for its goods)

var w = Town.new()
var lit := {}                  # building id -> true: set on fire here
var burned := 0
var razed := 0
var sieged := 0
var finished := 0
var upgraded := 0
var removed := 0
var _bust := -1                # the tick a firm went bankrupt here
var _known := [{}, {}]         # pid -> {id: [done, kind, lv]} as last seen
var _ups := {}                 # building id -> the tick its upgrade was first seen
var _target := 0               # the campfire player 0's soldiers stand at
var _post := Vector2i.ZERO

func _init() -> void:
	var o := {"days": "3", "families": "60", "seed": "4242"}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		if kv.size() == 2:
			o[kv[0]] = kv[1]
	Colony.cache_verify = true
	var why: String = w.make(int(o.seed), int(o.families), true)
	if why != "":
		print("KEPT GATE BAD no town: " + why)
		quit(1)
		return
	var ticks := int(float(o.days) * Defs.DAY_TICKS)
	var t0 := Time.get_ticks_msec()
	var done := 0
	var hard := false
	while done < ticks and w.bad_at < 0:
		if done >= HARD_FROM and not hard:
			hard = true
			_both(Commands.set_difficulty(w.looked.tick, Defs.Difficulty.HARD))
		if hard and burned == 0 and done % 1000 == 0:
			_ignite()
		if done >= 3000 and razed == 0:
			_bankrupt()
		if hard and sieged < 2:
			_siege(done)
		_finish_upgrades()
		w.run(CHUNK, 25)
		done += CHUNK
		_count()
		if done % 3000 == 0:
			print("KEPT %d / %d ticks, %d s | kept %d, made %d, wrong %d | finished %d upgraded %d removed %d burned %d razed %d sieged %d | hash %d" % [
				done, ticks, (Time.get_ticks_msec() - t0) / 1000, Colony.cache_stats[0], Colony.cache_stats[1], Colony.cache_stats[2],
				finished, upgraded, removed, burned, razed, sieged, w.plain.state_hash()])
	print("KEPT sent %s | landed %s" % [w.sent, w.changed])
	var missing := PackedStringArray()
	var seen := {"building": finished, "upgrades": upgraded, "demolition": razed, "fire": burned, "war": sieged,
		"cancel": int(w.changed.get("cancel", 0)), "priority": int(w.changed.get("set_priority", 0))}
	for k in seen:
		if int(seen[k]) == 0:
			missing.append(k)
	var ok: bool = w.bad_at < 0 and w.reads.problems() == "" and Colony.cache_stats[2] == 0 and missing.is_empty() \
		and Colony.cache_stats[0] > 10000
	print("KEPT GATE %s seed=%s days=%.2f kept=%d made=%d wrong=%d never_happened=[%s] differ_at=%d not_made=[%s] %s %s" % [
		"OK" if ok else "BAD", o.seed, float(done) / Defs.DAY_TICKS, Colony.cache_stats[0], Colony.cache_stats[1],
		Colony.cache_stats[2], ", ".join(missing), w.bad_at, w.reads.problems(), "; ".join(w.bad_what), "; ".join(Colony.cache_wrong)])
	quit(0 if ok else 1)

func _both(c: Dictionary) -> void:
	for s in [w.plain, w.looked]:
		s.enqueue(c.duplicate(true))
		s.apply_due()

## Three wooden houses of player 0 on fire: on Hard one burns down unless somebody puts it out in time.
func _ignite() -> void:
	var n := 0
	var c = w.looked.players[0].colony
	for b in c.buildings.duplicate():
		var id := int(b.id)
		if n < 3 and b.done and id != w.camp and Defs.burns(b.kind) and int(b.get("fire", 0)) == 0 and not lit.has(id) and not b.has("eo"):
			for s in [w.plain, w.looked]:
				Hazards.ignite(s.players[0].colony, s.players[0].colony.building(id))
			lit[id] = true
			n += 1

## An upgrade of player 0 that has stood UP_AFTER steps gets all its work at once: the builders' own function.
func _finish_upgrades() -> void:
	var c = w.looked.players[0].colony
	var now := {}
	for id in c._upg.duplicate():
		now[id] = int(_ups.get(id, c.tick))
		if c.tick - int(now[id]) >= UP_AFTER:
			for s in [w.plain, w.looked]:
				var cc = s.players[0].colony
				var b = cc.building(int(id))
				Levels.work_upgrade(cc, b, Levels.step_work(String(b.kind), int(b.up)) * 100)
			now.erase(id)
	_ups = now

## A working firm goes bankrupt (its building stands empty), 200 steps later (before a new owner takes it) the empty building is pulled down: the
## economy's own two functions, called early. No firm has a building on the map yet: one gets a house first.
func _bankrupt() -> void:
	var f = w.looked.players[0].colony.econ.firms if w.looked.players[0].colony.econ != null else null
	if f == null:
		return
	if _bust < 0:
		for fid in f.status.size():
			if int(f.status[fid]) == DE.FS_ACTIVE and int(f.cell[fid]) >= 0 and w.looked.players[0].colony.econ_building_at(int(f.cell[fid])) != null \
					and w.looked.players[0].colony.econ_building_at(int(f.cell[fid])).has("eo"):
				for s in [w.plain, w.looked]:
					var e = s.players[0].colony.econ
					e.sim = s          # set only during a tick; without it host() is null and the map is never touched
					e.firms._bankrupt(e, fid, DE.Cause.VACANT)
					e.sim = null
				_bust = w.looked.tick
				print("KEPT firm %d bankrupt at tick %d" % [fid, _bust])
				return
		_give_firm_a_house(f)
	elif w.looked.tick - _bust >= 200 and f.vacant.is_empty():
		_bust = -1                 # somebody took the empty building: the next firm
	elif w.looked.tick - _bust >= 200:
		var had: int = w.looked.players[0].colony.buildings.size()
		for s in [w.plain, w.looked]:
			var e = s.players[0].colony.econ
			e.sim = s
			e.firms._demolish(e, e.firms.vacant.pop_back(), DE.Cause.DECAYED)
			e.sim = null
		if w.looked.players[0].colony.buildings.size() < had:
			razed += 1
		print("KEPT pulled down: %d buildings, then %d" % [had, w.looked.players[0].colony.buildings.size()])
		_bust = -1

func _give_firm_a_house(f) -> void:
	var fid: int = f.status.find(DE.FS_ACTIVE)
	if fid < 0:
		print("KEPT no active firm among %d" % f.status.size())
		return
	var c = w.looked.players[0].colony
	for r in range(5, 40, 3):
		for i in 2 * r + 1:
			for y in [c.home.y - r, c.home.y + r]:
				var x := posmod(c.home.x + i - r, Defs.WORLD_W)
				if c.placement_error("house", x, y) != "":
					continue
				var ids: Array = []
				for s in [w.plain, w.looked]:
					var cc = s.players[0].colony
					ids.append(cc.econ_place("house", Defs.tkey(x, y), DE.ACC_FIRM + fid, 1))
					cc.econ.firms.cell[fid] = Defs.tkey(x, y)
				print("KEPT firm %d gets house %s at (%d, %d)" % [fid, ids, x, y])
				return

## Twelve militia of player 0 on guard at a new campfire of player 1, away from its own soldiers, protection over.
func _siege(done: int) -> void:
	var c = w.looked.players[1].colony
	if _target == 0 or c.building(_target) == null:
		var h: Vector2i = c.home
		for r in range(16, 40, 2):
			for k in 16:
				var x := posmod(h.x + (k * 7) % (2 * r + 1) - r, Defs.WORLD_W)
				if _target == 0 or c.building(_target) == null:
					for y in [h.y - r, h.y + r]:
						if c.placement_error("campfire", x, y) == "" and not w.looked._rel_guarded(AD.player_faction(1), Vector2i(x, y), 12):
							var ids: Array = []
							for s in [w.plain, w.looked]:
								var cc = s.players[1].colony
								var id: int = cc.place("campfire", x, y)
								if id > 0:
									cc.debug_complete(id)
								ids.append(id)
							if ids[0] > 0 and ids[0] == ids[1]:
								_target = ids[0]
								_post = Vector2i(x, y)
								_known[1][_target] = [true, "campfire", 1]   # it can fall before the next _count()
							break
		if _target == 0 or c.building(_target) == null:
			return
		_both(ArmyCmd.army_spawn(w.looked.tick, "militia", Player.faction_of(0), posmod(_post.x + 1, Defs.WORLD_W), _post.y, 12))
	for s in [w.plain, w.looked]:
		s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick
	var a = w.looked.army
	for sq in a.squads.n:
		if a.squads.is_live(sq) and int(a.squads.faction[sq]) == Player.faction_of(0) and a.squads.size(sq) > 0:
			var u: int = a.squads.members[sq][0]
			var at := Vector2i(int(a.x[u]) / AD.SUB, int(a.y[u]) / AD.SUB)
			if maxi(absi(Defs.wrap_dx(at.x, _post.x)), absi(at.y - _post.y)) < 40:
				var c2 := Commands.army_order(w.looked.tick, [sq], "guard", _post.x, _post.y)
				c2["by"] = 0
				_both(c2)
	if done % 3000 == 0:
		print("KEPT siege at %s of building %d, damage %s" % [_post, _target, w.looked.relations.bdmg])

## What happened to the buildings since the last look at them.
func _count() -> void:
	for pid in 2:
		var now := {}
		for b in w.looked.players[pid].colony.buildings:
			now[int(b.id)] = [bool(b.done), String(b.kind), int(b.get("lv", 1))]
		for id in _known[pid]:
			var o: Array = _known[pid][id]
			if not now.has(id):
				removed += 1
				if pid == 0 and lit.has(id):
					burned += 1
				if pid == 1 and id == _target:
					sieged += 1
			else:
				if now[id][0] and not o[0]:
					finished += 1
				elif now[id][1] != o[1] or now[id][2] != o[2]:
					upgraded += 1
		_known[pid] = now
