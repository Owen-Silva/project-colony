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
## Older versions are migrated in _migrate(), never rejected.

const Defs = preload("res://sim/defs.gd")

const SAVE_FORMAT := "project-colony-save"
const SAVE_VERSION := 7
const QUICK_PATH := "user://saves/quick.json"

static func to_json(sim, settings_version: int) -> String:
	var d := {
		"format": SAVE_FORMAT, "version": SAVE_VERSION, "settings_version": settings_version,
		"saved_at": int(Time.get_unix_time_from_system()), "sim": sim.to_dict(),
		"info": {"day": sim.day, "day_time": sim.day_time, "difficulty": sim.difficulty, "seed": str(sim.seed),
			"colonists": sim.colony.population()},   # for the Load list only; never read back into the sim
	}
	return JSON.stringify(d, "\t")

## Returns "" on success, else an error message. sim is filled in place.
static func from_json(text: String, sim) -> String:
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return "not a JSON object"
	var d: Dictionary = parsed
	if d.get("format", "") != SAVE_FORMAT:
		return "wrong format tag"
	var v := int(d.get("version", 0))
	if v < 1 or v > SAVE_VERSION:
		return "unsupported save version %d (this build reads 1..%d)" % [v, SAVE_VERSION]
	if typeof(d.get("sim")) != TYPE_DICTIONARY:
		return "no sim data in the save"     # checked before from_dict: a script error there would leave a half-loaded sim
	d = _migrate(d, v)
	sim.from_dict(d["sim"])
	return ""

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
