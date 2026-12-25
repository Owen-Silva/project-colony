extends RefCounted
## small-8: every value a save keeps is compared by the live checkpoints (net/lockstep.gd, one slice a turn). A joiner starts
## from the save, so what is saved can differ between two machines, and what no slice shows would then differ unseen.
## A rich world is saved, each of its values is changed ALONE in the save's words and loaded, and some slice must move. A
## key added later fails here by name until it is in a slice, or on the list EXCEPT with the reason why it need not be.
## COLONY_SAVED_KEYS=1 prints each key as it is tried.

const Lockstep = preload("res://net/lockstep.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Weather = preload("res://sim/weather.gd")
const Player = preload("res://sim/player.gd")
const AD = preload("res://sim/army/army_defs.gd")
const NS = preload("res://tests/test_net_slices_all.gd")
const TLS = preload("res://tests/test_lockstep.gd")

## The optional parts of the world (test_net_slices_all.gd knows how to make each).
const PARTS := ["c.walls", "defences", "raids", "civ_war", "town_fight", "letters", "transport", "deals", "diplo", "relations",
	"army", "c.ground", "orders", "p.orders", "trade", "p.trade", "pack", "h.pack", "explore", "p.explore", "p.goals",
	"sun_on", "weather_on", "h.air", "hero_air", "p.lost_at", "hero_gather", "h.gather", "families", "p.families",
	"held_towns", "drops", "land_rules"]

## A key (and all below it) no slice shows, and why that is right. "*" = any row or id.
const EXCEPT := {
	"seed": "the planet itself: sent once with the world, and nothing changes it afterwards",
	"gen": "the planet itself",
	"players.*.away": "the letter a player reads when he comes back; nothing in the sim reads it to decide anything",
	"civs": "w:civs is the hash of the save's own words (civs.to_save()), so it holds every one of them",
	"colony_weather": "worked out again from the clock and the weather in every step",
	"raids.seed": "the world's seed again (w:clock has it)",
	"transport.version": "counts changes so that an open panel draws itself anew; nothing in the sim reads it to decide anything",
}

## Words that may stand in a key instead of the ones that do (another word there would be no save of this game).
const OTHER := {
	"colony.buildings.*.kind": ["house", "farm"],
	"players.*.colony.buildings.*.kind": ["house", "farm"],
}

## Keys of the save's own functions that this world does not have, and why that is enough.
const ABSENT := {
	"sim.absent": "only a world of one writes it: test_net_slices_saved_a_world_of_one",
	"sim.founded": "only a world of one writes it here (else each player has his own): test_net_slices_saved_a_world_of_one",
	"sim.ids": "only a planet without a town writes it: test_net_slices_saved_a_world_of_one",
	"sim.params": "the planet itself: sent once with the world (a made planet only)",
	"sim.biomes": "the planet itself (a made planet only)",
	"army.orders": "w:army hashes army.canonical(), which has orders.canonical()",
	"army.veh": "w:army hashes army.canonical(), which has veh.canonical()",
	"army.ships": "w:army hashes army.canonical(), which has ships.canonical()",
}

## Lists saved as one long word (base64): another letter in the middle, so that it still has its length.
const PACKED := ["wear", "value", "full", "part_k", "part_m", "seen", "src"]

# --- a world with something of everything -----------------------------------------------------------------------------

static func _rich(t) -> TLS.Loop:
	var L := NS._loop()
	var s = L.host.sim
	for part: String in PARTS:
		var why := NS._change(s, part)
		t.check(why == "", "%s is there: %s" % [part, why])
	s.wx_force = PackedInt32Array()
	for i in Weather.F_N:
		s.wx_force.append(1)
	s.hero_dig = Defs.tkey(7, 9)
	s.players[1].hero.dig = Defs.tkey(8, 9)
	s.players[1].founded = s.tick + 2
	s.players[0].goals.dismissed = true
	s.players[1].away = {"t0": s.tick, "born": 0, "came": 0, "built": 1, "died": {"hunger": 1}, "tech": 0}
	s.joining.append({"pid": 2, "name": "Third", "civ": "Free Folk", "color": 2, "ls": Player.spread_from_save(NS._search(2))})
	for p in s.players:
		var h = p.colony.cit_host
		h.posts = {1: 1, 2: 2}
		h.held = {1: 1}
		h.pins = {3: 1}
		h.skip_commons(Defs.tkey(5, 5), s.tick + 90)
		h.cit.chartered = true
		h.cit._mk_to = PackedInt32Array([1])
		h.cit._mk_debt = [[1, 2, 3]]
		p.families.rest_left = 5
		var tk := Defs.tkey(5, 5)
		p.explore.seen[p.explore._chunk_of_tile(tk)] = {tk: 5}
	s.pack = {"logs": 1}
	s.players[1].hero.pack = {"logs": 1}
	var civ := int(s.civs.sets.keys()[0])
	for p in s.players:
		p.trade.routes[civ] = {"mode": 1, "port": 0, "force": false, "bad": 0, "pts": [Vector2i(5, 5), Vector2i(6, 5)]}
	var taken := int(s.civs.sets.keys()[-1])       # a town player 0 holds, beside the one that asks what to do with it
	var row := NS._row(s.held_towns.K_INT, s.held_towns.K_ARR)
	for k in s.held_towns.K_INT:
		row[k] = 1
	row.merge({"sid": taken, "civ": int(s.civs.sets[taken].civ), "pid": 0, "due": [0, 2], "last": [0, 3]}, true)
	s.held_towns.rows[taken] = row
	s.drops.rows[0].men = {0: {"cls": 1, "t0": 5, "grad": 9, "kit": [1, 0], "who": {"age": 900, "skill": 2}, "lo": [[1, 2]], "down": 3}}
	s.drops.rows[0].goods = [[0, 3]]
	s.diplo.truce[civ * 8 + 1] = s.tick + 900
	s.diplo.decl[civ * 8 + 1] = s.tick + 900
	s.relations.pvp_seen = true
	s.relations.bdmg[1] = 5
	s.relations.came |= s.relations._came_bit(1, 0)  # his soldiers stand here against player 0
	s.defences.r_kind[0] = s.defences.TRAP_MINE
	s.defences.g_u = PackedInt32Array([0])
	s.defences.g_key = PackedInt32Array([Defs.tkey(5, 5)])
	s.defences.g_big = PackedInt32Array([0])
	s.army.stand[0] = 0                            # soldier 0 mans that gun, as the game writes it down
	s.army.state[0] = AD.St.GARRISON
	s.army.supply.add_turret(Defs.tkey(5, 5), s.tick)
	s.army.focus_mp = [PackedInt32Array([5, 5])]
	s.army.hero_frac_mp = PackedInt32Array([50])
	s.army._rp = PackedInt32Array([s.tick + 9, 0])
	s.army.air[0] = 3
	s.army._swim_live = true                       # (goes with a breath that is not full)
	return L

# --- the walk ---------------------------------------------------------------------------------------------------------

static func _plain(v) -> bool:
	return not (v is Array or v is Dictionary)

## Every value of a parsed save: its name ("*" for a row of a list and for an id) -> where the first and the last one are.
## A short row with a plain value in it keeps its places ("hero.0"), a longer one is a column.
static func _walk(v, path: Array, nm: String, out: Dictionary) -> void:
	if v is Dictionary:
		for k in v:
			_walk(v[k], path + [k], ("" if nm == "" else nm + ".") + ("*" if String(k).is_valid_int() else String(k)), out)
	elif v is Array:
		var row: bool = v.size() <= 16 and v.any(_plain)
		for i in v.size():
			if row or i < 40 or i == v.size() - 1:
				_walk(v[i], path + [i], nm + "." + (str(i) if row else "*"), out)
	elif out.has(nm):
		out[nm] = [out[nm][0], path]
	else:
		out[nm] = [path]

static func _at(d, path: Array):
	for k in path:
		d = d[k]
	return d

static func _put(d, path: Array, v) -> void:
	_at(d, path.slice(0, -1))[path[-1]] = v

## Other values for one of a save: one more, one less, nothing; the other of two; another word.
static func _others(v, nm: String) -> Array:
	if OTHER.has(nm):
		return OTHER[nm]
	match typeof(v):
		TYPE_BOOL: return [not v]
		TYPE_INT, TYPE_FLOAT: return [v + 1, v - 1, 0] if v != 0 else [1, 2]
		TYPE_STRING when nm.get_slice(".", nm.get_slice_count(".") - 1) in PACKED and (v as String).length() > 3:
			var i: int = (v as String).length() / 2
			return [v.substr(0, i) + ("B" if v[i] != "B" else "C") + v.substr(i + 1)]
		TYPE_STRING: return [str((v as String).to_int() + 1)] if (v as String).is_valid_int() else [v + "x"]
	return [1]   # null

static func _excused(nm: String) -> String:
	for k: String in EXCEPT:
		if nm == k or nm.begins_with(k + "."):
			return k
	return ""

static func _text(s) -> String:
	return JSON.stringify(s.to_dict(true), "", true)

static func _load(d: Dictionary):
	var s = Sim.new()
	s.from_dict(d)
	return s

## Where the soldiers' words of two worlds differ first.
static func _first(a, b) -> String:
	var x: Array = a._army_state()
	var y: Array = b._army_state()
	for i in mini(x.size(), y.size()):
		if hash(x[i]) != hash(y[i]):
			for j in (mini(x[i].size(), y[i].size()) if typeof(x[i]) >= TYPE_ARRAY else 0):
				if hash(x[i][j]) != hash(y[i][j]):
					return ", soldiers' part %d word %d: %s, %s" % [i, j, x[i][j], y[i][j]]
			return ", soldiers' part %d: %s, %s" % [i, str(x[i]).left(80), str(y[i]).left(80)]
	return ", soldiers' parts: %d, %d" % [x.size(), y.size()]

func test_net_slices_saved_every_key(t) -> void:
	var L := _rich(t)
	var say := OS.get_environment("COLONY_SAVED_KEYS") != ""
	var d: Dictionary = JSON.parse_string(_text(L.host.sim))
	var b = _load(d)
	var text := _text(b)
	var now := NS._all(b)
	var other := NS._changed(NS._all(L.host.sim), now)
	t.check(other == [], "the same slices after a load: %s%s" % [other, _first(L.host.sim, b) if "w:army" in other else ""])
	L.dispose()
	d = JSON.parse_string(text)
	var keys := {}
	_walk(d, [], "", keys)
	var t0 := Time.get_ticks_msec()
	var loads := 0
	var used := {}
	var idle: Array = []
	var unseen: Array = []
	for nm: String in keys:
		var ex := _excused(nm)
		if ex != "":
			used[ex] = true
			continue
		if say:
			print("SAVED KEY ", nm)
		var seen := false
		var kept := false
		for path: Array in keys[nm]:
			var was = _at(d, path)
			for v in _others(was, nm):
				_put(d, path, v)
				var s = _load(d)
				loads += 1
				if NS._changed(now, NS._all(s)) != []:
					seen = true
				elif _text(s) != text:
					kept = true
				if seen or kept:
					break
			_put(d, path, was)
			if seen or kept:
				break
		if kept:
			unseen.append(nm)
		elif not seen:
			idle.append(nm)
	print("SAVED KEYS %d, loads %d, %d ms" % [keys.size(), loads, Time.get_ticks_msec() - t0])
	print("SAVED KEYS not kept by a load: ", idle)
	print("SAVED KEYS no slice shows: ", unseen)
	t.check(JSON.stringify(d, "", true) == JSON.stringify(JSON.parse_string(text), "", true), "the save itself is as it was")
	t.check(keys.size() > 300, "a rich world: %d keys" % keys.size())
	for nm in unseen:
		t.check(false, "%s is saved, but no slice shows it: put it in one (net/lockstep.gd), or on EXCEPT with the reason" % nm)
	for k in EXCEPT:
		t.check(used.has(k), "EXCEPT names %s, but the save has no such key" % k)

# --- the world is rich enough ------------------------------------------------------------------------------------------

## The keys the save's own functions write, by their source text: each is in the world above, or on ABSENT with a reason.
func test_net_slices_saved_the_world_has_every_key(t) -> void:
	var L := _rich(t)
	var d: Dictionary = JSON.parse_string(_text(L.host.sim))
	L.dispose()
	var seat: Dictionary = d["players"][1]
	var cz: Dictionary = seat["citizens"]
	var pat := "(?:\\[|[{,]\\s*)\"(\\w+)\"(?:\\]\\s*=|\\s*:)"
	for r in [["res://sim/sim.gd", "to_dict", d, ["pid", "name", "civ", "color", "ls", "off", "fail"]], ["res://sim/sim.gd", "_player_dict", seat, []],
			["res://sim/sim.gd", "_player_id", seat, []], ["res://sim/sim.gd", "_wx_save", d["wx"], []],
			["res://sim/citizens/host_colony.gd", "to_save", cz["host"], ["host"]],
			["res://sim/citizens/citizens.gd", "to_save", cz, []], ["res://sim/families.gd", "to_save", seat["families"], []],
			["res://sim/trade.gd", "to_save", seat["trade"], []], ["res://sim/orders.gd", "to_dict", seat["orders"], []],
			["res://sim/army/army.gd", "to_dict", d["army"], []], ["res://sim/army/relations.gd", "to_dict", d["relations"], []],
			["res://sim/army/defences.gd", "to_dict", d["defences"], []], ["res://sim/civs/diplo.gd", "to_dict", d["diplo"], []],
			["res://sim/civs/town_fight.gd", "to_dict", d["town_fight"], []], ["res://sim/civs/held_towns.gd", "to_dict", d["held_towns"], []],
			["res://sim/space/drops.gd", "to_dict", d["drops"]["rows"][0], ["rows"]]]:
		var body := NS._body(FileAccess.get_file_as_string(r[0]).replace("\r", ""), r[1], true)
		var ks := NS._keys(body, pat, r[3])
		t.check(ks.size() > 0, "%s %s: the source text was read" % [r[0], r[1]])
		for k: String in ks:
			var nm := "%s.%s" % [String(r[0]).get_file().get_basename(), k]
			t.check((r[2] as Dictionary).has(k) or ABSENT.has(nm), "%s is saved (%s), but the test's world has none: make it in _rich(), or give the reason on ABSENT" % [nm, r[1]])

## SPACE: what only a world of one player, or a planet without a town, writes: a slice shows each of them as well.
func test_net_slices_saved_a_world_of_one(t) -> void:
	var s = Sim.new()
	s.new_world(7)
	s.world.next_id = 40
	s.players[0].present = false
	s.players[0].founded = 5
	var d: Dictionary = JSON.parse_string(_text(s))
	var now := NS._all(_load(d))
	t.check(not d.has("players"), "a world of one")
	for r in [["absent", false, "p0"], ["founded", 6, "p0"], ["ids", 41, "w:clock"]]:
		t.check(d.has(r[0]), "%s is saved" % r[0])
		var other := d.duplicate(true)
		other[r[0]] = r[1]
		var moved := NS._changed(now, NS._all(_load(other)))
		t.check(moved == [r[2]], "%s: %s shows it: %s" % [r[0], r[2], moved])

## Two towns that lived a while: a machine that loads the world has the slices of the one that ran on (else the next
## checkpoint after a join would call a healthy world broken).
func test_net_slices_saved_a_lived_in_town_loads_the_same(t) -> void:
	var L := NS._loop()
	L.run(600)
	var s = L.host.sim
	var cit = s.colony.cit_host.cit
	t.check(cit.hh.cap > 1 and cit._tick > 0, "families live there")
	var b = _load(JSON.parse_string(_text(s)))
	t.check(NS._changed(NS._all(s), NS._all(b)) == [], "other slices after a load: %s" % [NS._changed(NS._all(s), NS._all(b))])
	L.dispose()
