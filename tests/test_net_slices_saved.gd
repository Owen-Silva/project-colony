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
	"sun_on", "weather_on", "h.air", "hero_air", "p.lost_at", "hero_gather", "h.gather"]

## A key (and all below it) no slice shows, and why that is right. "*" = any row or id.
const EXCEPT := {
	"seed": "the planet itself: sent once with the world, and nothing changes it afterwards",
	"gen": "the planet itself",
	"params": "the planet itself",
	"biomes": "the planet itself",
	"players.*.away": "the letter a player reads when he comes back; nothing in the sim reads it to decide anything",
	"civs": "w:civs is the hash of the save's own words (civs.to_save()), so it holds every one of them",
	"colony_weather": "worked out again from the clock and the weather in every step",
}

## Words that may stand in a key instead of the ones that do (another word there would be no save of this game).
const OTHER := {
	"colony.buildings.*.kind": ["house", "farm"],
	"players.*.colony.buildings.*.kind": ["house", "farm"],
}

## Keys of the save's own functions that this world does not have, and why that is enough.
const ABSENT := {}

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
	s.players[0].goals.dismissed = true
	s.players[1].away = {"since": s.tick, "day": 1}
	s.joining.append({"pid": 2, "name": "Third", "civ": "Free Folk", "color": 2, "ls": Player.spread_from_save(NS._search(2))})
	for p in s.players:
		var h = p.colony.cit_host
		h.posts = {1: 1, 2: 2}
		h.held = {1: 1}
		h.pins = {3: 1}
		h.skip_commons(Defs.tkey(5, 5), s.tick + 90)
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

func test_net_slices_saved_every_key(t) -> void:
	var L := _rich(t)
	var say := OS.get_environment("COLONY_SAVED_KEYS") != ""
	var d: Dictionary = JSON.parse_string(_text(L.host.sim))
	var b = _load(d)
	var text := _text(b)
	for pid in 2:
		var a0: Array = L.host.sim.player_state(pid, false)
		var b0: Array = b.player_state(pid, false)
		for i in maxi(a0.size(), b0.size()):
			var x := var_to_str(a0[i]) if i < a0.size() else "none"
			var y := var_to_str(b0[i]) if i < b0.size() else "none"
			if x != y:
				var at := 0
				while at < mini(x.length(), y.length()) and x[at] == y[at]:
					at += 1
				print("SEAT %d word %d of %d: %s | %s" % [pid, i, a0.size(), x.substr(maxi(0, at - 60), 160).c_escape(), y.substr(maxi(0, at - 60), 160).c_escape()])
		print("SEAT %d more: %s | %s" % [pid, Lockstep._seat_more(L.host.sim.players[pid]), Lockstep._seat_more(b.players[pid])])
	var now := NS._all(b)
	t.check(NS._changed(NS._all(L.host.sim), now) == [], "the same slices after a load: %s" % [NS._changed(NS._all(L.host.sim), now)])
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
			["res://sim/civs/town_fight.gd", "to_dict", d["town_fight"], []]]:
		var body := NS._body(FileAccess.get_file_as_string(r[0]).replace("\r", ""), r[1], true)
		var ks := NS._keys(body, pat, r[3])
		t.check(ks.size() > 0, "%s %s: the source text was read" % [r[0], r[1]])
		for k: String in ks:
			var nm := "%s.%s" % [String(r[0]).get_file().get_basename(), k]
			t.check((r[2] as Dictionary).has(k) or ABSENT.has(nm), "%s is saved (%s), but the test's world has none: make it in _rich(), or give the reason on ABSENT" % [nm, r[1]])
