extends RefCounted
## net-slices: the live checkpoints (net/lockstep.gd, one slice a turn) cover EVERY part of Sim.state_array().
## The guard is a list (PARTS, and the colony's keys) checked against the SOURCE TEXT of state_array() and of every Sim
## function it calls, so a part appended there later fails here by name until it has a slice and a line in PARTS.
## Every line also proves itself: the part is changed in a live world of two colonies, the full hash must move, and so
## must the slice named for it.

const Lockstep = preload("res://net/lockstep.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Player = preload("res://sim/player.gd")
const Letters = preload("res://sim/letters.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Slices = preload("res://tests/test_net_slices.gd")
const TLS = preload("res://tests/test_lockstep.gd")
const WD2 = preload("res://tests/test_army_wire_defences2.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Sandbox = preload("res://sim/sandbox.gd")

const NEW := ["w:defences", "w:drops", "w:war", "w:traffic", "w:rules"]
const WORDS := {"w:defences": "the world (guns, traps and launchers)", "w:drops": "the world (soldiers from orbit)",
	"w:war": "the world (raids and wars)", "w:traffic": "the world (letters, ships and planes)",
	"w:rules": "the world (landing rules and players on their way in)", "w:army": "the world (armies)"}

## Functions state_array() calls that only read or choose, so their own names are no parts of the hash.
const NOT_READ := ["mp_world", "_flush_hero"]
## Words of the language, classes, and the containers whose fields are listed one by one.
const PLAIN := ["and", "or", "not", "if", "elif", "else", "for", "in", "var", "return", "null", "true", "false", "int",
	"bool", "String", "Array", "Dictionary", "PackedInt32Array", "JSON", "Player", "range", "players", "colony", "func", "is", "as",
	"p.hero", "p.colony", "p.pid"]

## part -> the slice that must show it. Names as in the source: a bare name is a field of Sim, "p." a player's seat, "h." his
## hero, "c." his colony. "p1" / "c1:stock": the part is changed on colony 1 (Sim's own hero_x and so on are colony 0's).
## The full hash holds name, civ, color and joined of colony 0 only (the slices hold them for every colony), so those four are
## changed on colony 0. A part without a case in _change() is a number, a yes/no or a word, and is changed by its type.
const PARTS := {
	"sun_on": "w:clock", "sun_pending": "w:clock", "sun_since": "w:clock",
	"weather_on": "w:clock", "wx_pending": "w:clock", "wx_since": "w:clock", "wx_cal": "w:clock", "wx_force": "w:clock",
	"c.drought_days": "w:clock", "c.rain_s": "w:clock",
	"seed": "w:clock", "tick": "w:clock", "paused": "w:clock", "speed": "w:clock", "rng": "w:clock", "difficulty": "w:clock",
	"day_time": "w:clock", "day": "w:clock", "storm_t": "w:clock", "storm_next": "w:clock",
	"_queue": "w:queue", "world": "w:terrain", "creatures": "w:creatures",
	"hero_x": "p0", "hero_y": "p0", "prev_x": "p0", "prev_y": "p0", "move_dx": "p0", "move_dy": "p0", "gait": "p0",
	"hero_gather": "p0", "hero_work": "p0", "hero_hp": "p0", "hero_down": "p0", "hero_calm": "p0", "hero_cold": "p0",
	"hero_cd": "p0", "hero_swing": "p0", "hero_guard": "p0", "hero_stuck": "p0", "hero_air": "p0",
	"attack_on": "p0", "attack_id": "p0", "game_over": "p0", "pack": "p0",
	"explored": "p0", "explore": "p0", "orders": "p0", "families": "p0", "trade": "p0",
	"p.name": "p0", "p.civ": "p0", "p.color": "p0", "p.joined": "p0", "p.present": "p1", "p.lost_at": "p1",
	"p.defeated": "p1", "p.explore": "p1", "p.orders": "p1", "p.families": "p1", "p.trade": "p1", "p.goals": "p1",
	"h.x": "p1", "h.y": "p1", "h.prev_x": "p1", "h.prev_y": "p1", "h.move_dx": "p1", "h.move_dy": "p1", "h.gait": "p1",
	"h.gather": "p1", "h.work": "p1", "h.hp": "p1", "h.down": "p1", "h.calm": "p1", "h.cold": "p1", "h.cd": "p1",
	"h.swing": "p1", "h.guard": "p1", "h.stuck": "p1", "h.attack_on": "p1", "h.attack_id": "p1", "h.pack": "p1", "h.air": "p1",
	"c.ground": "p1", "c.cit_host": "p1", "c.canonical": "c1:stock", "c.walls": "c1:walls",
	"army": "w:army", "raids": "w:war", "civ_war": "w:war", "town_fight": "w:war", "held_towns": "w:war", "drops": "w:drops",
	"relations": "w:relations", "defences": "w:defences", "deals": "w:deals", "diplo": "w:diplo",
	"letters": "w:traffic", "transport": "w:traffic", "joining": "w:rules", "land_rules": "w:rules",
	"hero_dig": "p0", "h.dig": "p1",   # SPACE: the tile a hero is told to dig out
}

# --- the source text --------------------------------------------------------------------------------------------------

## The body of `func fn(` (the first line with it), without strings and comments; "" = no such function.
static func _body(src: String, fn: String, strings := false) -> String:
	var head := RegEx.create_from_string("(?m)^(static )?func " + fn + "\\(").search(src)
	if head == null:
		return ""
	var out: PackedStringArray = []
	for line in src.substr(head.get_start()).split("\n"):
		if not out.is_empty() and line != "" and not line.begins_with("\t") and not line.begins_with("#"):
			break
		if not strings:
			line = RegEx.create_from_string("\"[^\"]*\"").sub(line, "\"\"", true)
		out.append(line.get_slice("#", 0))
	return "\n".join(out)

## Every part state_array() reads, in PARTS' names, following each Sim function it calls.
static func _parts_of(src: String) -> Dictionary:
	var parts := {}
	var todo: Array = ["state_array"]
	var done := {}
	var word := RegEx.create_from_string("(?<![\\w.])([A-Za-z_]\\w*(?:\\.[A-Za-z_]\\w*)*)(\\s*\\()?")
	while not todo.is_empty():
		var fn: String = todo.pop_front()
		if done.has(fn) or NOT_READ.has(fn):
			continue
		done[fn] = true
		var b := RegEx.create_from_string("players\\[[^\\]]*\\]").sub(_body(src, fn), "p", true)
		var line0 := b.get_slice("\n", 0)
		var local := {}
		for a in line0.substr(line0.find("(") + 1).split(","):
			var nm := RegEx.create_from_string("^\\s*(\\w+)").search(a)
			if nm != null:
				local[nm.get_string(1)] = true
		for m in RegEx.create_from_string("\\b(?:var|for)\\s+(\\w+)").search_all(b):
			local[m.get_string(1)] = true
		var text := b.substr(line0.length())
		for m in word.search_all(text):
			var w: PackedStringArray = m.get_string(1).split(".")
			if w.size() == 1 and m.get_string(2) != "" and _body(src, w[0]) != "":
				todo.append(w[0])
				continue
			if w[0] == "p0":
				w[0] = "p"
			if w[0] == "p" and w.size() > 2 and w[1] == "colony":
				w = w.slice(1)
			if w[0] == "colony" and w.size() > 1:
				w[0] = "c"
			var nm: String = w[0]
			if nm in ["p", "h", "c"]:
				if w.size() == 1:
					continue
				nm = "%s.%s" % [w[0], w[1]]
			elif local.has(nm):
				continue
			if not PLAIN.has(nm):
				parts[nm] = fn
	return parts

func test_net_slices_all_every_part_is_listed(t) -> void:
	var src := FileAccess.get_file_as_string("res://sim/sim.gd").replace("\r", "")
	var parts := _parts_of(src)
	t.check(parts.size() > 60, "the source text was read: %d parts" % parts.size())
	for nm: String in parts:
		t.check(PARTS.has(nm), "Sim.%s() has a part without a slice: %s. Give it one in net/lockstep.gd and a line in PARTS" % [parts[nm], nm])
	for nm: String in PARTS:
		t.check(parts.has(nm), "PARTS names %s, but state_array() no longer reads it" % nm)
	# The reader itself: a part appended to the text is seen, also behind a new function.
	var more := src.replace("func state_array() -> Array:\n", "func state_array() -> Array:\n\tvar zz = _zz_state()\n\tzz.append(zz_two)\n")
	more += "\nfunc _zz_state() -> Array:\n\treturn [zz_one.canonical()]\n"
	var seen := _parts_of(more)
	t.check(seen.has("zz_one") and seen.has("zz_two") and seen.size() == parts.size() + 2, "a new part is seen")

## The colony is sliced by the keys of its to_dict(): the three places that name them must name the same ones.
func test_net_slices_all_every_colony_key(t) -> void:
	var src := FileAccess.get_file_as_string("res://sim/colony.gd").replace("\r", "")
	var saved := _keys(_body(src, "to_dict", true), "(?:out\\[|[{,]\\s*)\"(\\w+)\"(?:\\]\\s*=|\\s*:)", ["instant"])
	var listed := _keys(_body(src, "canonical_keys", true), "\"(\\w+)\"", [])
	var cased := _keys(_body(src, "canonical_part", true), "(?m)^\\t+\"(\\w+)\":", [])
	t.check(saved.size() > 20, "the source text was read: %s" % [saved])
	t.check(listed == saved, "canonical_keys() misses %s, has too many %s" % [_less(saved, listed), _less(listed, saved)])
	t.check(cased == saved, "canonical_part() misses %s, has too many %s" % [_less(saved, cased), _less(cased, saved)])

static func _keys(text: String, pat: String, but: Array) -> Array:
	var out := {}
	for m in RegEx.create_from_string(pat).search_all(text):
		if not but.has(m.get_string(1)):
			out[m.get_string(1)] = true
	var ks: Array = out.keys()
	ks.sort()
	return ks

static func _less(a: Array, b: Array) -> Array:
	return a.filter(func(k): return not b.has(k))

# --- each part changes its slice --------------------------------------------------------------------------------------

static func _all(s) -> Dictionary:
	var out := {}
	for nm in Lockstep.slice_names(s):
		out[nm] = Lockstep.slice_hash(s, nm)
	return out

static func _changed(a: Dictionary, b: Dictionary) -> Array:
	var out: Array = []
	for k in b:
		if a.get(k, 0) != b[k]:
			out.append(k)
	return out

static func _row(ints: Array, lists: Array) -> Dictionary:
	var r := {}
	for k in ints:
		r[k] = 0
	for k in lists:
		r[k] = []
	return r

## Changes one part of the world a little. "" = done, else why not.
static func _change(s, part: String) -> String:
	var p = s.players[0 if PARTS[part] == "p0" else 1]
	match part:
		"wx_force": s.wx_force.append(1)
		"rng": s.rng.state += 1
		"_queue": s._queue.append({"type": "none", "tick": s.tick, "pid": 0})
		"world":
			var x: int = s.colony.home.x
			var y: int = s.colony.home.y
			s.world.set_tile(x, y, Defs.Terrain.WATER if s.world.base_tile(x, y) != Defs.Terrain.WATER else Defs.Terrain.GRASS)
		"creatures": s.creatures.next_id += 1
		"pack": s.pack[0] = int(s.pack.get(0, 0)) + 1
		"h.pack": p.hero.pack[0] = int(p.hero.pack.get(0, 0)) + 1
		"explored": s.explored.erase(s.explored.keys()[0])
		"explore": s.explore.wp_next += 1
		"p.explore": p.explore.wp_next += 1
		"orders": s.orders.free[1] = {"k": "free", "area": 1, "pr": 0}
		"p.orders": p.orders.free[1] = {"k": "free", "area": 1, "pr": 0}
		"families": s.families.year += 1
		"p.families": p.families.year += 1
		"trade": s.trade.keep[0] = 5
		"p.trade": p.trade.keep[0] = 5
		"p.goals": p.goals.dismissed = not p.goals.dismissed
		"c.ground":
			p.colony.ground.drop(p.colony, 0, 3, p.colony.home)
			return "" if not p.colony.ground.is_empty() else "nothing lies on the ground"
		"c.cit_host":
			if p.colony.cit_host == null:
				return "no households in this world"
			p.colony.cit_host.crate_store += 1
		"c.canonical": p.colony.stock[0] += 1
		"c.walls": return _wall(s)
		"c.drought_days": p.colony.drought_days += 1
		"c.rain_s": p.colony.rain_s += 1
		"army": return "" if s.army.spawn(0, 1, p.colony.home.x * Defs.SUB, p.colony.home.y * Defs.SUB) >= 0 else "no soldier"
		"raids": _camp(s, s.tick)
		"civ_war": s.civ_war.rows[1] = _row(s.civ_war.K_INT, s.civ_war.K_ARR)
		"town_fight": s.town_fight.fallen[int(s.civs.sets.keys()[0])] = s.tick
		"held_towns":
			var sid := int(s.civs.sets.keys()[0])
			s.held_towns.asks[sid] = {"sid": sid, "pid": 0, "civ": int(s.civs.sets[sid].civ), "until": s.tick + 900, "loot": 0, "broken": 0}
		"drops": s.drops.rows.append({"pid": 0, "foe": 1, "x": p.colony.home.x + 9, "y": p.colony.home.y, "men": {}})
		"land_rules": s.land_rules = {"x": p.colony.home.x, "y": p.colony.home.y, "cit": true, "sandbox": false, "instant": false}   # all five, as new_world
		"relations":
			s.relations.set_pvp(true, -1, s.tick)
			var got: Dictionary = s.relations.pact(0, 1, "offer", Slices.Rel.PACT_PEACE, s.tick)
			return String(got.get("err", ""))
		"defences":
			var why := "no tile"
			for r in range(5, 25):
				why = s.defences.add_trap(posmod(p.colony.home.x + r, Defs.WORLD_W), p.colony.home.y + 5, 1, s.tick)
				if why == "":
					break
			return why
		"deals": Slices._deals(s, 1)
		"diplo": Slices._papers(s, 1)
		"letters": _letter(s)
		"transport": _barge(s)
		"joining": s.joining.append({"pid": 2, "name": "Third", "civ": "Free Folk", "color": 2, "ls": Player.spread_new(2)})
		_:
			var o = s
			var nm := part
			if part.begins_with("p."):
				o = p
				nm = part.substr(2)
			elif part.begins_with("h."):
				o = p.hero
				nm = part.substr(2)
			var v = o.get(nm)
			match typeof(v):
				TYPE_INT: o.set(nm, v + 1)
				TYPE_BOOL: o.set(nm, not v)
				TYPE_STRING: o.set(nm, v + "x")
				_: return "tell _change() how to change it"
			if o.get(nm) == v:
				return "it did not change"
	return ""

## One piece of palisade on the first free tile near colony 1's home.
static func _wall(s) -> String:
	var c = s.players[1].colony
	var why := "no tile"
	for r in range(3, 20):
		why = c.walls.place(posmod(c.home.x + r, Defs.WORLD_W), c.home.y + 3, "palisade", 1, 1)
		if why == "":
			return ""
	return why

static func _camp(s, now: int) -> void:
	s.raids.add_camp(s.players[0].colony.home.x + Defs.WORLD_W / 2, s.players[0].colony.home.y, 0, now)

static func _letter(s) -> void:
	s.letters = Letters.new()
	s.letters.from_dict(s, {"next_id": 2, "letters": [{"id": 1, "from": 0, "to": 1, "text": "hi", "res": 0, "n": 0, "got": 0,
		"sent": 5, "state": "delivered", "at": 9, "read": false}]})

## A barge lying in the harbour of colony 0 with ten of the first good.
static func _barge(s) -> void:
	var h: Vector2i = s.players[0].colony.home
	var hold: Array = Defs.zeros()
	hold[0] = 10
	s.transport = Transport.new()
	s.transport.from_dict(s, {"next_id": 3, "ports": [{"id": 1, "pid": 0, "kind": 1, "bid": -1, "berth": [h.x, h.y],
		"land": [h.x, h.y], "owner": 0, "side": 1, "buf": Defs.zeros(), "cap": 100, "berths": 1}],
		"vessels": [{"id": 2, "pid": 0, "kind": 1, "line": 0, "home": 1, "at": 1, "to": 0, "st": 0, "t0": 0, "t1": Transport.FAR,
			"pts": [], "tpt": 0, "hold": hold, "hero": 0, "wait": 0, "w0": 0}]})

## Two colonies with households, 20 turns old.
static func _loop() -> TLS.Loop:
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var L := TLS.Loop.new(99)
	L.join()
	Sim.citizens_new_worlds = was
	L.run(20)
	return L

func test_net_slices_all_every_part_moves_its_slice(t) -> void:
	var L := _loop()
	var s = L.host.sim
	t.check(s.players.size() == 2 and s.army.live == 0, "two colonies, no soldiers")
	var full: int = s.state_hash()
	var now := _all(s)
	t.check(NEW.all(func(k): return now.get(k, -1) == 0), "nothing there yet = 0: %s" % [NEW.map(func(k): return now.get(k))])
	# The supply book without a soldier (a gun position alone) is no field of its own in the text: army.get("supply").
	s.army.supply.add_turret(Defs.tkey(5, 5), s.tick)
	var h := _all(s)
	t.check(s.state_hash() != full and _changed(now, h) == ["w:army"], "supplies without soldiers: %s" % [_changed(now, h)])
	for part: String in PARTS:
		full = s.state_hash()
		now = _all(s)
		var why := _change(s, part)
		t.check(why == "", "%s: changed: %s" % [part, why])
		if why != "":
			continue
		t.check(s.state_hash() != full, part + ": the full hash moves")
		h = _all(s)
		var got := _changed(now, h)
		t.check(got.has(PARTS[part]), "%s: %s moves (moved: %s)" % [part, PARTS[part], got])
	L.dispose()

## The new parts as they are in a save: the same slices after a load (a reloaded player must not differ for ever), and the
## walls' key is the same text as in the colony's own dictionary.
func test_net_slices_all_same_after_a_load(t) -> void:
	var L := _loop()
	var s = L.host.sim
	for part in ["c.walls", "defences", "drops", "raids", "town_fight", "held_towns", "letters", "transport", "joining", "land_rules"]:
		t.check(_change(s, part) == "", part + " is there")
	var c = s.players[1].colony
	t.check(c.canonical_part("walls") == JSON.stringify(c.to_dict()["walls"], "", true), "the walls' words are the save's")
	t.check(s.players[0].colony.canonical_part("walls") == "null", "no wall, no words")
	var b = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), b)
	t.check(err == "", "it loads: " + err)
	t.check(_changed(_all(s), _all(b)) == [], "the same slices after a load: %s" % [_changed(_all(s), _all(b))])
	t.check(NEW.all(func(k): return Lockstep.slice_hash(b, k) != 0), "and every new one has something")
	# What they cost.
	for k in NEW + ["w:army", "w:creatures", "c1:walls"]:
		var t0 := Time.get_ticks_usec()
		for i in 100:
			Lockstep.slice_hash(s, k)
		print("NET SLICES us %s %.1f" % [k, (Time.get_ticks_usec() - t0) / 100.0])
	L.dispose()

## SPACE: a planet whose last town is gone keeps its id counter: hashed while no colony is there, so sliced too.
func test_net_slices_all_ids_of_an_empty_planet(t) -> void:
	var s = Sim.new()
	s.new_world(7)
	s.world.next_id = 1
	t.check(s.ids_kept() == 0, "nothing was ever counted")
	s.world.next_id = 40
	var full: int = s.state_hash()
	var now := _all(s)
	t.check(s.ids_kept() == 40, "no colony carries it")
	s.world.next_id = 41
	t.check(s.state_hash() != full, "the full hash moves")
	t.check(_changed(now, _all(s)) == ["w:clock"], "only w:clock moves: %s" % [_changed(now, _all(s))])

# --- found, named, repaired -------------------------------------------------------------------------------------------

## Both machines at the same turn.
static func _level(L) -> void:
	for i in 50:
		if L.cl.turn >= L.host.turn:
			return
		L.pump()
		if L.cl.ready():
			L.cl.run_next()

## `harm` on the client only: a checkpoint finds it within one round, the host names it, one reload repairs it.
func _heal(t, L, what: String, k: String, words: String, harm: Callable) -> void:
	var span: int = Lockstep.slice_names(L.host.sim).size() + Lockstep.HASH_EVERY * 2
	L.desyncs.clear()
	L.run(span)
	_level(L)
	t.check(L.desyncs.is_empty(), "%s: the same on both: %s" % [what, L.desyncs])
	t.check(Lockstep.slice_hash(L.host.sim, k) != 0 and Lockstep.slice_hash(L.cl.sim, k) == Lockstep.slice_hash(L.host.sim, k), what + ": in the slice")
	var before := _all(L.cl.sim)
	var n: int = L.reloads
	harm.call(L.cl.sim)
	t.check(_changed(before, _all(L.cl.sim)) == [k], "%s: only %s shows it: %s" % [what, k, _changed(before, _all(L.cl.sim))])
	var said: Array = []
	var ask := func(i: Dictionary) -> void:      # whichever machine sees it first, as the session does with want_parts
		if not said.is_empty():
			return
		var recs = JSON.parse_string(JSON.stringify(L.cl.window_recs(int(i.turn))))
		said.append(L.host.host_parts(1, int(i.turn), recs))
	L.host.desynced.connect(ask)
	L.cl.desynced.connect(ask)
	L.run(span)
	L.host.desynced.disconnect(ask)
	L.cl.desynced.disconnect(ask)
	_level(L)
	t.check(said.size() == 1 and String(said[0]).begins_with("Desync in %s at tick " % words), "%s: named: %s" % [what, said])
	t.check(L.reloads == n + 1, "%s: one reload (%d)" % [what, L.reloads - n])
	t.check(_changed(_all(L.host.sim), _all(L.cl.sim)) == [] and L.cl.out_of_step == "", "%s: repaired: %s" % [what, _changed(_all(L.host.sim), _all(L.cl.sim))])
	L.desyncs.clear()
	L.run(span)
	t.check(L.desyncs.is_empty(), "%s: and stays the same: %s" % [what, L.desyncs])

func test_net_slices_all_found_and_repaired_war(t) -> void:
	var L := _loop()
	_level(L)
	var now: int = L.host.sim.tick
	for s in [L.host.sim, L.cl.sim]:
		_camp(s, now)
		s.town_fight.fallen[int(s.civs.sets.keys()[0])] = now
	_heal(t, L, "a raid", "w:war", WORDS["w:war"], func(s): s.raids.launched += 1)
	for s in [L.host.sim, L.cl.sim]:
		t.check(_change(s, "held_towns") == "", "a town was taken on both")
		var ask: Dictionary = s.held_towns.asks.values()[0]
		ask.until = s.tick + 1000000                 # still open after all the turns below,
		if s.diplo == null: s.diplo = Slices.Diplo.new()
		s.diplo._row(s, int(ask.civ), 0)[Slices.Diplo.WAR] = 1   # and at war: an ask in peace is settled at once
		s.diplo._after(s, s.tick)
	_heal(t, L, "a town a player took", "w:war", WORDS["w:war"], func(s): s.held_towns.asks[s.held_towns.asks.keys()[0]].broken += 1)
	_heal(t, L, "a fallen town", "w:war", WORDS["w:war"], func(s): s.town_fight.fallen[s.town_fight.fallen.keys()[0]] += 1)
	L.dispose()

## Sleeping camps whose state no load can work out again (a town was protected anew): in the save, so in the slice too.
func test_net_slices_all_found_and_repaired_pinned_camps(t) -> void:
	var L := _loop()
	_level(L)
	var hs = L.host.sim
	t.check(hs.raids.camp_count() > 0 and not hs.raids.awake and not hs.raids.pinned, "camps, asleep (%d)" % hs.raids.camp_count())
	t.check(Lockstep.slice_hash(hs, "w:war") == 0, "asleep and not pinned: nothing to compare")
	var now: int = hs.tick
	var full: int = hs.state_hash()
	for s in [hs, L.cl.sim]:
		s.raids.reprotect(1, now)
	t.check(hs.raids.pinned and hs.state_hash() == full, "pinned, and not in the full hash")
	var b = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(hs, 1), b) == "" and Lockstep.slice_hash(b, "w:war") == Lockstep.slice_hash(hs, "w:war"), "the same after a load")
	_heal(t, L, "a sleeping camp", "w:war", WORDS["w:war"], func(s): s.raids.camps[3] += 1)
	_heal(t, L, "the next event", "w:war", WORDS["w:war"], func(s): s.raids._next_event -= 1)
	L.dispose()

func test_net_slices_all_found_and_repaired_traffic(t) -> void:
	var L := _loop()
	_level(L)
	for s in [L.host.sim, L.cl.sim]:
		_letter(s)
		_barge(s)
	_heal(t, L, "a letter", "w:traffic", WORDS["w:traffic"], func(s): s.letters.letters[0].text = "ho")
	_heal(t, L, "a barge", "w:traffic", WORDS["w:traffic"], func(s): s.transport.vessels[2].hold[0] = 9)
	L.dispose()

func test_net_slices_all_found_and_repaired_walls(t) -> void:
	var L := _loop()
	_level(L)
	for s in [L.host.sim, L.cl.sim]:
		t.check(_wall(s) == "", "a palisade on both")
	_heal(t, L, "a wall", "c1:walls", "Guest's colony (walls)", func(s): s.players[1].colony.walls.hp[0] -= 1)
	L.dispose()

## The host has a gun, a trap and a manned tower when a friend joins: the world he is sent has the same slice, 600 ticks
## later (the gun shot at a bandit meanwhile) it is still the same, and a difference in a trap is found and repaired.
func test_net_slices_all_found_and_repaired_defences(t) -> void:
	var s = WD2._solo(WD2.SEED_D)
	var at: Vector2i = WD2._free_block(s, s.colony, 12, 1)
	t.check(at.x >= 0, "free ground")
	if at.x < 0:
		return
	var x := func(n: int) -> int: return posmod(at.x + n, Defs.WORLD_W)
	WD2._apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower"), Commands.wall(0, x.call(5), at.y, x.call(5), at.y, "gun_turret")])
	var u: int = WD2._soldier(s, AD.player_faction(0), x.call(2), at.y)
	WD2._apply_now(s, [Commands.garrison(0, at.x, at.y, [u])])
	t.check(s.defences.add_trap(x.call(11), at.y, 0, s.tick) == "", "a trap")
	t.check(s.defences.t_key.size() == 1 and s.defences.r_key.size() == 1 and s.defences.garrison_tower(u) >= 0, "a gun, a trap, a man in the tower")
	var L := TLS.Loop.new(0, s)
	L.join()
	for i in 20:
		if L.cl.sim != null:
			break
		L.run(1)
	_level(L)
	var hs = L.host.sim
	t.check(L.cl.sim != null and L.cl.sim.defences.garrison_tower(u) >= 0, "the friend is in, with the man in the tower")
	t.check(Lockstep.slice_hash(hs, "w:defences") != 0 and _changed(_all(hs), _all(L.cl.sim)) == [], "the same on both when he joins: %s" % [_changed(_all(hs), _all(L.cl.sim))])
	for q in [hs, L.cl.sim]:
		q.army.spawn("militia", AD.Faction.BANDIT, x.call(8) * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	var was: Array = Array(hs.defences.canonical())
	var t0: int = hs.tick
	for i in 700:
		if hs.tick >= t0 + 600:
			break
		L.run(1)
	_level(L)
	t.check(hs.tick >= t0 + 600 and L.cl.sim.tick == hs.tick, "600 ticks later (%d, %d)" % [hs.tick - t0, L.cl.sim.tick - t0])
	t.check(Array(hs.defences.canonical()) != was, "the gun was busy")
	t.check(hs.defences.t_key.size() == 1 and hs.defences.r_key.size() == 1 and hs.defences.garrison_tower(u) >= 0, "all three still there")
	t.check(L.desyncs.is_empty() and _changed(_all(hs), _all(L.cl.sim)) == [], "still the same: %s %s" % [L.desyncs, _changed(_all(hs), _all(L.cl.sim))])
	_heal(t, L, "a trap", "w:defences", WORDS["w:defences"], func(q): q.defences.r_hp[0] -= 1)
	L.dispose()

## A third player on his way in (his landing search is held, so he stays on the way).
func test_net_slices_all_found_and_repaired_joining(t) -> void:
	var L := _loop()
	_level(L)
	var was: int = Player.spread_budget
	Player.spread_budget = 0   # the search stands still at its first small piece of work
	for s in [L.host.sim, L.cl.sim]:
		s.enqueue_net(Commands.player_join(s.tick, 2, "Third", "Free Folk", 2, true))
	L.run(5)
	var hs = L.host.sim
	t.check(hs.joining.size() == 1, "he is on his way (players %d, on the way %d, failed %s)" % [hs.players.size(), hs.joining.size(), hs.join_failed])
	if hs.joining.size() == 1:
		_heal(t, L, "a player on his way", "w:rules", WORDS["w:rules"], func(s): s.joining[0]["ls"]["units"] += 1)
	L.dispose()
	Player.spread_budget = was

## A landing search with something of everything in it, in the save's words.
static func _search(pid: int) -> Dictionary:
	return {"pid": pid, "memo": [[1, 2, 3, 4, 5, 6, 7, 8, 9, 10], [1, 2, 4, 4, 5, 6, 7, 8, 9, 10]], "wm": [[5, 6, 7, 8], [5, 6, 8, 9]],
		"wf": 3, "cur": {"k": [1, 2, 3], "at": [1, 2, 3, 4, 5, 6, 7, 8, 9], "bad": [11, 12]}, "seen": [21, 22], "steps": 4,
		"units": 5, "hv": true, "fw": {"k": [3, 2, 1], "heap": [31, 33, 32], "seen": [41, 42], "pops": 6},
		"sc": {"at": [1, 2, 3, 4, 5, 6], "bad": [51, 52]}}

## The search's remembered answers and its open list, not only how many there are.
func test_net_slices_all_the_search_itself(t) -> void:
	var L := _loop()
	var s = L.host.sim
	s.joining.append({"pid": 2, "name": "Third", "civ": "Free Folk", "color": 2, "ls": Player.spread_from_save(_search(2))})
	var ls: Dictionary = s.joining[0]["ls"]
	var was := Lockstep.slice_hash(s, "w:rules")
	var full: int = s.state_hash()
	var turned := _search(2)
	for l in [turned.memo, turned.wm, turned.cur.bad, turned.seen, turned.fw.seen, turned.sc.bad]:
		(l as Array).reverse()
	s.joining[0]["ls"] = Player.spread_from_save(turned)
	t.check(Lockstep.slice_hash(s, "w:rules") == was, "the same things found in another order")
	s.joining[0]["ls"] = ls
	var cases := {"a remembered answer": func(d): d.memo[0][9] = 11, "a remembered place": func(d): d.memo[0][0] = 9,
		"a remembered flood": func(d): d.wm[0][3] = 7, "where it stands": func(d): d.cur.at[3] = 9, "a bad tile": func(d): d.cur.bad[0] = 13,
		"a tile seen": func(d): d.seen[0] = 23, "the open list": func(d): d.fw.heap[2] = 34,
		"the open list's order": func(d): d.fw.heap = [31, 32, 33], "the flood's tiles": func(d): d.fw.seen[1] = 43,
		"a bad tile of the last scan": func(d): d.sc.bad[1] = 53}
	for nm: String in cases:
		var d := _search(2)
		cases[nm].call(d)
		s.joining[0]["ls"] = Player.spread_from_save(d)
		t.check(Lockstep.slice_hash(s, "w:rules") != was, nm + " moves w:rules")
		t.check(s.state_hash() == full, nm + ": the full hash keeps its words")
	s.joining[0]["ls"] = ls
	t.check(Lockstep.slice_hash(s, "w:rules") == was, "and back")
	L.dispose()

func test_net_slices_all_words(t) -> void:
	var L := _loop()
	var plain := {}
	for nm in Lockstep.slice_names(L.host.sim):
		var w: String = L.host.part_name(nm)
		t.check(not w.contains("?") and not w.contains(":") and (not nm.begins_with("w:") or w.begins_with("the world (")), "%s in plain words: %s" % [nm, w])
		if nm.begins_with("w:"):
			t.check(not plain.has(w), "%s has words of its own: %s" % [nm, w])
			plain[w] = nm
	L.dispose()

## What a player's save keeps and the full hash does not: his hero's dig, the jobs the crew left open, the plants nobody
## goes to for now.
func test_net_slices_all_found_and_repaired_seat(t) -> void:
	var L := _loop()
	_level(L)
	# SPACE: the full hash holds all three as well (Sim.player_state, HostColony.canonical), the open jobs in their order.
	for s in [L.host.sim, L.cl.sim]:
		s.players[1].hero.dig = Defs.tkey(5, 5)
		s.players[1].colony.cit_host.posts = {900: 2, 901: 1}     # (no such buildings: nobody takes them)
		s.players[1].colony.cit_host.skip_commons(Defs.tkey(6, 6), s.tick + 1000000)
	var words: String = L.host.part_name("p1")
	_heal(t, L, "a dig", "p1", words, func(s): s.players[1].hero.dig += 1)
	_heal(t, L, "a job left open", "p1", words, func(s): s.players[1].colony.cit_host.posts[900] = 1)
	_heal(t, L, "a plant left alone", "p1", words, func(s): s.players[1].colony.cit_host._commons_skip[0][1] += 1)
	L.dispose()
	L = _loop()                   # (a new game: the host heals one player three times in five minutes, RESYNC_MAX)
	_level(L)
	for s in [L.host.sim, L.cl.sim]:
		s.players[1].founded = 3      # (as a town a ship founded has it; in the save, and not in the full hash)
	_heal(t, L, "when his town began", "p1", L.host.part_name("p1"), func(s): s.players[1].founded += 1)
	L.dispose()

## A chartered town's economy took 1.6 ms in its one turn: it comes in pieces. Together they are the save's words, each
## has a turn, and each part of the economy moves its own piece and no other.
func test_net_slices_all_the_economy_comes_in_pieces(t) -> void:
	var L := _loop()
	for s in [L.host.sim, L.cl.sim]:
		t.check(Sandbox.charter(s) == "", "the first town signs")
	var s = L.host.sim
	var e = s.players[0].colony.econ
	var names: Array = Lockstep.slice_names(s)
	var mine := names.filter(func(nm): return nm.begins_with("c0:econ"))
	t.check(mine == range(Econ.pieces()).map(func(i): return "c0:econ:%d" % i) and mine.size() > 3, "its pieces: %s" % [mine])
	t.check(names == Lockstep.slice_names(L.cl.sim), "the same list on both machines")
	var odd := range(names.size() * 2).filter(func(u): return Lockstep.slice_pick(s, u) != names[u % names.size()])
	t.check(odd.is_empty(), "each has its turn, not in %s" % [odd])
	t.check(Lockstep.slice_count(s) == names.size(), "a game with several planets counts them too: %d, there are %d" % [Lockstep.slice_count(s), names.size()])
	var d := {}
	var n := 0
	for i in Econ.pieces():
		n += e.piece(i).size()
		d.merge(e.piece(i))
	t.check(n == d.size() and JSON.stringify(d, "", true) == e.canonical(), "together they are the save's words: %d keys, the save has %d" % [n, e.to_dict().size()])
	t.check(JSON.stringify(e.to_dict()) == JSON.stringify(_as_before(e)), "the save has them in the order it always had")
	var other := _econ_other(e)
	for k: String in other:
		var now := _all(s)
		other[k].call()
		var i := 0 if not k in Econ.MOD_KEYS else 1 + Econ.MOD_KEYS.find(k) / Econ.PIECE_MODS
		t.check(_changed(now, _all(s)) == ["c0:econ:%d" % i], "%s: moves %s, not its piece %d alone" % [k, _changed(now, _all(s)), i])
	L.dispose()
	L = _loop()
	for x in [L.host.sim, L.cl.sim]:
		Sandbox.charter(x)
	_heal(t, L, "a price", "c0:econ:1", L.host.part_name("c0:econ:1"), func(x): x.players[0].colony.econ.market.prices[0] += 7)
	L.dispose()

## The economy's save as one function wrote it before it had pieces.
static func _as_before(e) -> Dictionary:
	var d := {"v": e.SAVE_V, "chartered": true, "h": e.h, "phase_next": e.phase_next, "seed": e.world_seed, "difficulty": e.difficulty,
		"charter_tick": e.charter_tick, "shocks": e.shocks.duplicate(true), "ledger": e.ledger.to_dict()}
	for i in Econ.MOD_KEYS.size():
		var md: Dictionary = e._mods[i].to_dict()
		if not (md.is_empty() and Econ.MOD_KEYS[i] in ["freight", "notables"]):
			d[Econ.MOD_KEYS[i]] = md
	if not e.cit_hand.is_empty():
		d["cit"] = e.cit_hand.duplicate(true)
	return d

## One other value in parts from each end and the middle of the economy.
static func _econ_other(e) -> Dictionary:
	return {"h": func(): e.h += 1, "cit": func(): e.cit_hand["goods"] = 99, "market": func(): e.market.prices[0] += 7, "gov": func(): e.gov.benefit += 1,
		"firms": func(): e.firms.next_serial += 1, "contracts": func(): e.contracts.next_cid += 1, "news": func(): e.news.next_seq += 1,
		"stats": func(): e.stats.news_seq += 1, "notables": func(): e.notables.recs.append([1, 2])}
