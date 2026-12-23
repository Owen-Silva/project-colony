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

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")

const SAVE_FORMAT := "project-colony-save"
const SAVE_VERSION := 7
const SUN_SAVE_VERSION := 8   # a sun world's version; see the v8 note above
const WEATHER_SAVE_VERSION := 9   # lane sun-l3: a live-weather world (sun on or off); see the v9 note above
const QUICK_PATH := "user://saves/quick.json"

static func to_json(sim, settings_version: int) -> String:
	return to_text(to_save(sim, settings_version, true))

## The save as data. Parts of it are the sim's own arrays, not copies: make the text before the sim steps again, or take
## to_save_copy. lend: the buildings and people are the live ones too (nobody may write into it).
static func to_save(sim, settings_version: int, lend := false) -> Dictionary:
	return {
		"format": SAVE_FORMAT, "version": save_version_for(sim), "settings_version": settings_version,
		"saved_at": int(Time.get_unix_time_from_system()), "sim": sim.to_dict(lend),
		"info": {"day": sim.day, "day_time": sim.day_time, "difficulty": sim.difficulty, "seed": str(sim.seed),
			"colonists": sim.colony.population()},   # for the Load list only; never read back into the sim
	}

## to_save with nothing of the sim's own in it: for a thread, while the sim steps on or is looked at. Copied once.
static func to_save_copy(sim, settings_version: int) -> Dictionary:
	return to_save(sim, settings_version, true).duplicate(true)

static func to_text(d: Dictionary) -> String:
	return JSON.stringify(d)   # compact (lane perf-late: half the bytes of the tab-indented form; keys still sorted)

## v8 only for a sun world, so pre-sun builds refuse it; every other world stays v7.
static func save_version_for(sim) -> int:
	if sim.weather_on or sim.wx_pending:   # lane sun-l3
		return WEATHER_SAVE_VERSION
	return SUN_SAVE_VERSION if (sim.sun_on or sim.sun_pending) else SAVE_VERSION

## Returns "" on success, else an error message. sim is filled in place.
static func from_json(text: String, sim) -> String:
	var got := unpack(JSON.parse_string(text))
	if got[0] == "":
		sim.from_dict(got[1])
	return got[0]

## A parsed save -> [why it can not be loaded ("" = it can), the sim's part of it, for Sim.from_dict / load_step].
static func unpack(parsed) -> Array:
	if typeof(parsed) != TYPE_DICTIONARY:
		return ["not a JSON object", {}]
	var d: Dictionary = parsed
	if d.get("format", "") != SAVE_FORMAT:
		return ["wrong format tag", {}]
	var v := int(d.get("version", 0))
	var sun_save: bool = v == SUN_SAVE_VERSION and typeof(d.get("sim")) == TYPE_DICTIONARY and d["sim"].has("sun")
	var wx_save: bool = v == WEATHER_SAVE_VERSION and typeof(d.get("sim")) == TYPE_DICTIONARY and d["sim"].has("wx")   # lane sun-l3
	if (v < 1 or v > SAVE_VERSION) and not sun_save and not wx_save:
		return ["unsupported save version %d (this build reads 1..%d)" % [v, SAVE_VERSION], {}]
	if typeof(d.get("sim")) != TYPE_DICTIONARY:
		return ["no sim data in the save", {}]     # checked before from_dict: a script error there would leave a half-loaded sim
	d = _migrate(d, v)
	var ds: Dictionary = d["sim"]
	if ds.has("params"):   # SPACE: checked before from_dict too
		if typeof(ds["params"]) != TYPE_DICTIONARY:
			return ["bad planet settings in the save", {}]
		var why: String = WorldGen.refusal(int(ds.get("gen", 1)),
				WorldGen.params_from_save(String(ds.get("biomes", "")).hex_decode(), ds["params"]))
		if why != "":
			return [why, {}]
	return ["", ds]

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
