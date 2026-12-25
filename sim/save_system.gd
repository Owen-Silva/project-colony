extends RefCounted
## Versioned saves. Format: JSON object
##   { "format": "project-colony-save", "version": SAVE_VERSION, "settings_version": N,
##     "saved_at": unix, "sim": Sim.to_dict() }
## The world itself is never saved: it regenerates from the seed; "sim" carries the player's
## changes on top (sim.diffs) and the colony (sim.colony).
## v1 (foundation): hero only. v2: + colony, world diffs, difficulty, hero gathering.
## v3 (stage 1B): + time of day, weather, creatures, hero health/combat, explored chunks,
## colonist health/cold/downed/shelter fields.
## v4 (stage 2): + hero pack, 11 resources (Res arrays padded), houses/ranches/new chains,
## population growth timer, meal credit; hunting and hand-gathering fill the pack.
## Orders (lane orders, no version bump): "sim" may carry an optional "orders" key (sim/orders.gd: who is ordered,
## work areas); saves without it load with no orders, and older builds ignore it.
## Multiplayer (MP-CORE, net/MP_CONTRACT.md 5; no version bump): "sim" may carry an optional "players" array, written
## only for a multiplayer world (Sim.mp_world()): player 0's identity, then every pid >= 1 player with the same keys
## player 0 has at the top level. Player 0 stays at the top level; no key = one player; older builds ignore it.
## v6 (BIO-GEN): "sim" carries "gen" (1 = original worlds, 2 = biome worlds); older saves have none = gen 1.
## v7 (BIO-WIDE): a gen 2 "sim" carries "biomes" (hex of the planet's start set, slot order; new worlds roll 10-12
## biomes); a v6 gen 2 save has none = the 4-6 roll from its seed (Climate.roll_start_set), so it loads unchanged.
## Older builds refuse v7 (they would re-roll the old set and get another world).
## SPACE (no version bump: no game path writes it yet): a gen 2 "sim" may carry "params", a planet's settings without
## its biomes (WorldGen.params_to_save); none = the home planet. Builds before it would ignore the field and make another
## world, so the first build that saves away planets must raise the version for them, as v8 does for the sun.
## Older versions are migrated in _migrate(), never rejected.
## v8 (SUN): written ONLY when the world's real sun is on (or switching on): the "sim" then carries "sun".
## A sun-off world still saves as v7, byte-for-byte as before. Pre-sun builds read 1..7, so they refuse a sun
## world (they would play it on the shared clock and desync). This build reads v8 only with a "sun" key.
## v9 (lane sun-l3, live weather): written ONLY when live weather is on (or switching on): the "sim" carries "wx".
## Pre-weather builds read 1..8, so they refuse it. This build reads v9 only with a "wx" key.
## v10 (SPACE): written ONLY when the game has an away planet: the "sim" then carries "space" (sim/space/universe.gd),
## so older builds refuse it (they would lose the planets). With home alone the text is what it always was.
## v11 (ships in orbit): written ONLY while a ship stands in orbit, a warning, a fight, a fall or a mark is over a planet
## (sim/space/orbit.gd), soldiers from orbit are on the ground (drops.gd), or there is a fighter or a platform: on its way,
## or on a pad, finished or not (an older build would make a rocket of it). Older builds refuse it. When all that is over
## the next save is a v7 to v10 one again. A planet asleep has a number of its own in its text (books.gd), by the same rule.
## Every function here takes a Universe or a lone Sim; a lone Sim cannot load a v10 save.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Ships = preload("res://sim/space/ship.gd")
const Drops = preload("res://sim/space/drops.gd")

const SAVE_FORMAT := "project-colony-save"
const SAVE_VERSION := 7
const SUN_SAVE_VERSION := 8   # a sun world's version; see the v8 note above
const WEATHER_SAVE_VERSION := 9   # lane sun-l3: a live-weather world (sun on or off); see the v9 note above
const SPACE_SAVE_VERSION := 10   # SPACE: a game with an away planet (home's sun and weather on or off); see the v10 note
const ORBIT_SAVE_VERSION := 11   # ships in orbit or soldiers down from one; see the v11 note
const MAX_PID := 6         # Player.MAX
const MAX_BODY := 1000000   # a planet's id is below this
const QUICK_PATH := "user://saves/quick.json"

## The home Sim of a Universe, or the lone Sim itself.
static func _home(w):
	return w.home if w.has_method("add_body") else w

static func to_json(w, settings_version: int) -> String:
	return to_text(to_save(w, settings_version, true))

## The save as data. Parts of it are the sim's own arrays, not copies: make the text before the sim steps again, or take
## to_save_copy. lend: the buildings and people are the live ones too (nobody may write into it).
static func to_save(w, settings_version: int, lend := false) -> Dictionary:
	var sim = _home(w)
	return {
		"format": SAVE_FORMAT, "version": save_version_for(w), "settings_version": settings_version,
		"saved_at": int(Time.get_unix_time_from_system()), "sim": w.to_dict(lend),
		"info": {"day": sim.day, "day_time": sim.day_time, "difficulty": sim.difficulty, "seed": str(sim.seed),
			"colonists": sim.colony.population() if sim.colony != null else 0},   # for the Load list only; never read back into the sim
	}

## to_save with nothing of the sim's own in it: for a thread, while the sim steps on or is looked at. Copied once.
static func to_save_copy(w, settings_version: int) -> Dictionary:
	return to_save(w, settings_version, true).duplicate(true)

static func to_text(d: Dictionary) -> String:
	return JSON.stringify(d)   # compact (lane perf-late: half the bytes of the tab-indented form; keys still sorted)

## v8 only for a sun world, so pre-sun builds refuse it; every other world stays v7.
static func save_version_for(w) -> int:
	if _orbits(w):
		return ORBIT_SAVE_VERSION
	if w.has_method("add_body") and w.saves_space():   # SPACE
		return SPACE_SAVE_VERSION
	var sim = _home(w)
	if sim.weather_on or sim.wx_pending:   # lane sun-l3
		return WEATHER_SAVE_VERSION
	return SUN_SAVE_VERSION if (sim.sun_on or sim.sun_pending) else SAVE_VERSION

## Is there anything in `w` that only a build with orbit can read?
static func _orbits(w) -> bool:
	var sims := [w]
	if w.has_method("add_body"):
		if not w.orbit.is_empty() or w.fleet.rows.any(func(r): return int(r.kind) != Ships.Kind.TRANSPORT or int(r.ph) == Ships.Ph.ORBIT or r.has("stay") or r.has("down")):
			return true
		sims = w.bodies.values()
	return sims.any(func(s): return (s.get("drops") != null and not s.drops.is_empty()) \
		or s.players.any(func(p): return p.colony != null and _craft_on_pads(p.colony.buildings)))

## Does a fighter or a platform stand on one of these launch pads, or is one being built there? Live buildings or saved ones.
static func _craft_on_pads(list) -> bool:
	return typeof(list) == TYPE_ARRAY and list.any(func(b): return b is Dictionary and b.get("rk") is Dictionary and typeof(b.rk.get("k")) in [TYPE_INT, TYPE_FLOAT] and int(b.rk.k) != Ships.Kind.TRANSPORT)

## The same of a saved Sim: player 0's colony is at the top, the others' are in "players".
static func _craft_in(ds: Dictionary) -> bool:
	return ([ds] + _list(ds, "players")).any(func(p): return p is Dictionary and p.get("colony") is Dictionary and _craft_on_pads(p.colony.get("buildings")))

## Returns "" on success, else an error message. sim (a Universe or a lone Sim) is filled in place.
static func from_json(text: String, sim) -> String:
	var got := unpack(JSON.parse_string(text))
	if got[0] == "" and got[1].has("space") and not sim.has_method("add_body"):
		return "this save has other planets"
	if got[0] == "":
		sim.from_dict(got[1])
	return got[0]

## A parsed save -> [why it can not be loaded ("" = it can), the sim's part of it, for from_dict / load_step].
## A save with a "space" part is the whole game's: only a Universe loads it.
static func unpack(parsed) -> Array:
	if typeof(parsed) != TYPE_DICTIONARY:
		return ["not a JSON object", {}]
	var d: Dictionary = parsed
	if d.get("format", "") != SAVE_FORMAT:
		return ["wrong format tag", {}]
	var v := int(d.get("version", 0))
	var sun_save: bool = v == SUN_SAVE_VERSION and typeof(d.get("sim")) == TYPE_DICTIONARY and d["sim"].has("sun")
	var wx_save: bool = v == WEATHER_SAVE_VERSION and typeof(d.get("sim")) == TYPE_DICTIONARY and d["sim"].has("wx")   # lane sun-l3
	var space_save: bool = v == SPACE_SAVE_VERSION and typeof(d.get("sim")) == TYPE_DICTIONARY and d["sim"].has("space")
	var orbit_save: bool = v == ORBIT_SAVE_VERSION and typeof(d.get("sim")) == TYPE_DICTIONARY and (d["sim"].has("space") or d["sim"].has("drops") or _craft_in(d["sim"]))
	if (v < 1 or v > SAVE_VERSION) and not sun_save and not wx_save and not space_save and not orbit_save:
		return ["unsupported save version %d (this build reads 1..%d)" % [v, SAVE_VERSION], {}]
	if typeof(d.get("sim")) != TYPE_DICTIONARY:
		return ["no sim data in the save", {}]     # checked before from_dict: a script error there would leave a half-loaded sim
	d = _migrate(d, v)
	var ds: Dictionary = d["sim"]
	var why := _planet_problem(ds)   # SPACE: checked before from_dict too
	if why == "":
		why = Drops.problem(ds.get("drops", {}))
	if why == "" and ds.has("space"):
		why = _space_problem(ds["space"])
	return [why, ds if why == "" else {}]

## SPACE: a planet's own settings, "" = fine.
static func _planet_problem(ds: Dictionary) -> String:
	if not ds.has("params"):
		return ""
	if typeof(ds["params"]) != TYPE_DICTIONARY:
		return "bad planet settings in the save"
	return WorldGen.refusal(int(ds.get("gen", 1)),
			WorldGen.params_from_save(String(ds.get("biomes", "")).hex_decode(), ds["params"]))

## SPACE: the away planets, [[id, planet], ...] with rising ids, "" = fine.
static func _space_problem(sp) -> String:
	if typeof(sp) != TYPE_DICTIONARY or typeof(sp.get("bodies")) != TYPE_ARRAY:
		return "bad planets in the save"
	var last := 0
	for e in sp["bodies"]:
		if typeof(e) != TYPE_ARRAY or e.size() != 2 or typeof(e[1]) != TYPE_DICTIONARY or not (e[0] is int or e[0] is float) \
				or not (e[0] > last and e[0] < MAX_BODY and e[0] == int(e[0])):
			return "bad planets in the save"
		last = int(e[0])
		var why := _planet_problem(e[1])
		if why == "":
			why = Drops.problem(e[1].get("drops", {}))
		if why != "":
			return why
	for e in _list(sp, "away"):   # who is not at home: [[pid, planet or minus ship, 1 / 0], ...]
		if typeof(e) != TYPE_ARRAY or e.size() != 3 or not e.all(_whole) or e[0] < 0 or e[0] >= MAX_PID or absi(int(e[1])) >= MAX_BODY:
			return "bad heroes in the save"
	var f = sp.get("fleet", {})
	if typeof(f) != TYPE_DICTIONARY or not _whole(f.get("next", 1)):
		return "bad ships in the save"
	for r in _list(f, "rows"):
		if typeof(r) != TYPE_DICTIONARY or typeof(r.get("load")) != TYPE_DICTIONARY \
				or not ["id", "pid", "kind", "from", "to", "t0", "t1", "ph"].all(func(k): return _whole(r.get(k))) \
				or not _whole(r.get("pad", 0)) or not _whole(r.get("fuel", 0)) or not _whole(r.get("apart", 0)) or r.pid < 0 or r.pid >= MAX_PID \
				or typeof(r.get("name", "")) != TYPE_STRING or not (_list(r, "at").size() in [0, 2]) or not _list(r, "at").all(_whole) \
				or r.ph < 0 or r.ph > Ships.Ph.ORBIT or not (["hp", "sh"] + Ships.ORBIT_KEYS).all(func(k): return _whole(r.get(k, 0))) \
				or (r.has("route") and not load("res://sim/space/routes.gd").sound(r.route)):
			return "bad ships in the save"
	var no := String(load("res://sim/space/rest.gd").problem(sp, MAX_BODY))   # the planets asleep
	return no if no != "" else String(load("res://sim/space/orbit.gd").problem(sp))

## d[key] when it is a list, [] when it is missing, [null] (refused by every check above) when it is anything else.
static func _list(d: Dictionary, key: String) -> Array:
	var v = d.get(key, [])
	return v if typeof(v) == TYPE_ARRAY else [null]

static func _whole(v) -> bool:
	return typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and v == floor(v) and absf(v) < 9.0e15)

static func _migrate(d: Dictionary, from_version: int) -> Dictionary:
	if from_version < 2:
		# v1 had no colony or world changes: load as a fresh landing at the saved hero position.
		var s: Dictionary = d["sim"]
		s["colony"] = null
		s["diffs"] = []
		d["version"] = 2
	if from_version < 3:
		# v2 had no day/night, weather, creatures or health: morning of day 1, clear sky, a storm
		# no sooner than for a new game, everyone healthy (Colony.from_dict fills colonist fields).
		var s3: Dictionary = d["sim"]
		var t := int(s3.get("tick", 0))
		s3["day_time"] = Defs.START_DAY_TIME
		s3["day"] = 1
		s3["weather"] = [0, t + Defs.STORM_FIRST]
		s3["hero_health"] = [Defs.HERO_HP, 0, 0, 0, 0, 0]
		s3["attack"] = [false, 0]
		s3["game_over"] = false
		s3["creatures"] = null
		d["version"] = 3
	if from_version < 4:
		# v3 had 4 resources and no pack: Colony.from_dict pads every resource array with zeros
		# (new resources start empty), growth/meal credit start at 0, and the hero's pack starts
		# empty (stage 1 hand-gathering went straight to storage, so nothing was being carried).
		var s4: Dictionary = d["sim"]
		s4["pack"] = {}
		d["version"] = 4
	if from_version < 5:
		# v4 had no stage 3: Colony.from_dict starts the tech tree empty, with no roads, nothing mined
		# and auto-assign off; the 4 new resources pad in as zeros (like v3 -> v4).
		d["version"] = 5
	if from_version < 6:
		# v5 had no world gen: Sim.from_dict reads a missing "gen" as 1 (the original worlds, bit-identical).
		d["version"] = 6
	if from_version < 7:
		# v6 had no "biomes": Sim.from_dict rolls a gen 2 world's old 4-6 set from its seed (bit-identical).
		d["version"] = 7
	return d

static func save_file(path: String, sim, settings_version: int) -> String:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return "cannot write %s (%s)" % [path, error_string(FileAccess.get_open_error())]
	f.store_string(to_json(sim, settings_version))
	f.close()
	return ""

static func load_file(path: String, sim) -> String:
	if not FileAccess.file_exists(path):
		return "no save at %s" % path
	return from_json(FileAccess.get_file_as_string(path), sim)
