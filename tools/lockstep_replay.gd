extends SceneTree
## Lane lockstep-xplat: replays a recorded command stream (tools/lockstep_record.gd) on a fresh Sim and prints state
## hashes, so the same stream can be compared across machines / OSes / CPU architectures. Exactly what a lockstep peer
## does: Sim.new(), new_game(seed), then every tick the agreed commands for that tick go in through enqueue_net (in
## recorded order, AFTER a JSON round trip: ints arrive as floats, as over the network), then step().
## A fixture with "start": "town" (lane lockstep-xplat2) also runs sim/sandbox.gd setup_new(sim, "town", true) right
## after new_game, as the recorder did (the sandbox's developed, chartered town; the world-creation step a host does).
## Output (grep "^XPLAT"):
##   XPLAT start seed=S start=survival|town ticks=N cmds=C every=E fixture=...
##   XPLAT tick=T hash=H                       every E ticks (and every M ticks inside --dense=A-B:M)
##   XPLAT parts tick=T <name>=<hash> ...      per part: each state_array() element + each to_dict() key (sorted JSON,
##                                             full float precision) + queue contents; names: SA_NAMES, x<i>, d.<key>
##   XPLAT rec tick=T same|DIFF(...)           when the fixture carries the recorder's own hash at T
##   XPLAT end ticks=N hash=H pop=P idle_free_ticks=F idle_budget_hits=K ms=...
##   XPLAT recorder_match checked=N diff=D first_diff=T
## idle_budget_hits = ticks where Colony's 4-per-tick idle-think budget ran out (Colony._think returned at
## `_idle_left == 0`), counted through a static counter `idle_hits_dbg` that only a counter-patched colony.gd has
## (tools/cloud_lockstep_xplat.sh MODE=record makes that copy; it changes nothing else): "na" on the real tree.
## idle_free_ticks = ticks that ended with a jobless, empty-handed, up colonist with no task and no wait (a weak proxy:
## budget-skipped agents look like that, but so do a few others; see idle_free()).
## godot --headless --path . -s tools/lockstep_replay.gd [-- --fixture=res://tools/fixtures/lockstep_xplat.json
##     --every=1800 --dense=A-B:M --ticks=N --parts=1]
## Cloud (Linux / Windows / macOS): tools/cloud_lockstep_xplat.sh

const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Sandbox = preload("res://sim/sandbox.gd")

const DEFAULT_FIXTURE := "res://tools/fixtures/lockstep_xplat.json"

## Names of the fixed state_array() elements (sim/sim.gd state_array, 1e14f9d); optional tail elements are x37, x38...
const SA_NAMES := ["seed", "tick", "hero_x", "hero_y", "prev_x", "prev_y", "move_dx", "move_dy", "paused", "speed",
	"rng_state", "queue_n", "difficulty", "hero_gather", "hero_work", "colony", "diffs", "day_time", "day", "storm_t",
	"storm_next", "hero_hp", "hero_down", "hero_calm", "hero_cold", "hero_cd", "hero_swing", "hero_guard", "hero_stuck",
	"attack_on", "attack_id", "game_over", "creatures", "explored_n", "gait", "pack", "explore"]

func _initialize() -> void:
	# A recording starts in a world with the shared clock and the old storms, whatever a new world of the game starts with.
	Sim.sun_new_worlds = false
	Sim.weather_new_worlds = false
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var path: String = args.get("fixture", DEFAULT_FIXTURE)
	var every := int(args.get("every", "1800"))
	var show_parts: bool = String(args.get("parts", "1")) != "0"
	var dense := _dense(String(args.get("dense", "")))
	var fx = load_fixture(path)
	if fx == null:
		print("XPLAT error: cannot read fixture ", path)
		quit(2)
		return
	if int(fx.get("sky", 0)) == 1:      # recorded in a world with the real sun and the weather
		Sim.sun_new_worlds = true
		Sim.weather_new_worlds = true
	var ticks := int(fx["ticks"])
	if args.has("ticks"):
		ticks = mini(ticks, int(args["ticks"]))
	var cmds: Array = fx["cmds"]
	var rec := {}                # tick -> recorder hash (fixture "hashes": [[tick, hash], ...])
	for h in fx.get("hashes", []):
		rec[int(h[0])] = int(h[1])
	var rec_parts := {}          # tick -> {name: hash}
	for row in fx.get("parts", []):
		rec_parts[int(row[0])] = row[1]
	var start := String(fx.get("start", "survival"))
	print("XPLAT start seed=%d start=%s ticks=%d cmds=%d every=%d fixture=%s os=%s arch=%s" % [int(fx["seed"]), start,
		ticks, cmds.size(), every, path, OS.get_name(), Engine.get_architecture_name()])
	var t0 := Time.get_ticks_msec()
	var s
	if start == "cit_town":
		s = cit_town_start(int(fx["seed"]))
	else:
		s = Sim.new()
		s.new_game(int(fx["seed"]))
	if start == "town":
		Sandbox.setup_new(s, "town", true)
	var colony_scr: Object = load("res://sim/colony.gd")
	var exact_on: bool = colony_scr.get("idle_hits_dbg") != null
	var last_dbg := int(colony_scr.get("idle_hits_dbg")) if exact_on else 0
	var hits := 0
	var hits_exact := 0
	var ci := 0
	var checked := 0
	var ndiff := 0
	var first_diff := -1
	for i in ticks:
		while ci < cmds.size() and int(cmds[ci][0]) == s.tick:
			s.enqueue_net(cmds[ci][1])
			ci += 1
		s.step()
		if idle_free(s) > 0:
			hits += 1
		if exact_on:
			var v := int(colony_scr.get("idle_hits_dbg"))
			if v != last_dbg:
				hits_exact += 1
				last_dbg = v
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()   # (Sim.event: the parallel recipient list)
			Pathfind.fail_log.clear()
		var at_cp: bool = s.tick % every == 0 or (s.tick >= dense[0] and s.tick <= dense[1] and s.tick % dense[2] == 0)
		if at_cp:
			var h: int = s.state_hash()
			print("XPLAT tick=%d hash=%d" % [s.tick, h])
			var ps: Array = []
			if show_parts or rec_parts.has(s.tick):
				ps = parts(s)
			if show_parts:
				print("XPLAT parts tick=%d %s" % [s.tick, _fmt(ps)])
			if rec.has(s.tick):
				checked += 1
				if rec[s.tick] == h:
					print("XPLAT rec tick=%d same" % s.tick)
				else:
					ndiff += 1
					if first_diff < 0:
						first_diff = s.tick
					print("XPLAT rec tick=%d DIFF rec=%d replay=%d parts=%s" % [s.tick, rec[s.tick], h,
						",".join(_diff_names(ps, rec_parts.get(s.tick, {})))])
	if ci < cmds.size():
		print("XPLAT note: %d recorded commands at ticks >= %d were not replayed (--ticks)" % [cmds.size() - ci, ticks])
	print("XPLAT end ticks=%d hash=%d pop=%d idle_free_ticks=%d idle_budget_hits=%s ms=%d" % [s.tick,
		s.state_hash(), s.colony.population(), hits, str(hits_exact) if exact_on else "na", Time.get_ticks_msec() - t0])
	print("XPLAT recorder_match checked=%d diff=%d first_diff=%d" % [checked, ndiff, first_diff])
	quit(0)

## --dense=A-B:M -> [A, B, M]; none -> an empty window.
static func _dense(v: String) -> Array:
	if v == "" or not v.contains(":"):
		return [1, 0, 1]
	var ab := v.split(":")[0].split("-")
	return [int(ab[0]), int(ab[1]), maxi(1, int(v.split(":")[1]))]

## Reads the stream: plain JSON, or gzip (.gz) JSON. Always the parsed (JSON round-tripped) data.
static func load_fixture(path: String):
	var text := ""
	if path.ends_with(".gz"):
		var raw := FileAccess.get_file_as_bytes(path)
		if raw.is_empty():
			return null
		text = raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP).get_string_from_utf8()
	else:
		text = FileAccess.get_file_as_string(path)
	if text == "":
		return null
	return JSON.parse_string(text)

## Colonists that ended the tick jobless, empty-handed, up, with no task and no wait: what an agent the idle budget
## skipped looks like (an idle search that finds nothing leaves a wander task or wait 30).
## Lane charter-handover: "start": "cit_town" = a citizens world (self-running families) with the sandbox's
## developed town, NOT chartered; the recorder signs the charter mid-run as an ordinary econ_charter command.
static func cit_town_start(sd: int):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(sd)
	Sim.citizens_new_worlds = false
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	return s

static func idle_free(s) -> int:
	var n := 0
	for a in s.colony.agents:
		if int(a.get("b", 0)) == 0 and int(a.get("carry", -1)) < 0 and (a.get("task", {}) as Dictionary).is_empty() \
				and int(a.get("wait", 0)) == 0 and not bool(a.get("down", false)):
			n += 1
	return n

## Per-part hashes: [[name, hash], ...]. state_array() elements one by one, then every to_dict() key as sorted
## full-precision JSON (covers civs, families, trade, orders, ground, army and the queue contents, which state_array
## only counts).
static func parts(s) -> Array:
	var out: Array = []
	var sa: Array = s.state_array()
	for i in sa.size():
		out.append([SA_NAMES[i] if i < SA_NAMES.size() else "x%d" % i, hash(sa[i])])
	var d: Dictionary = s.to_dict()
	var keys := d.keys()
	keys.sort()
	for k in keys:
		out.append(["d." + String(k), hash(JSON.stringify(d[k], "", true, true))])
	return out

static func _fmt(ps: Array) -> String:
	var bits: PackedStringArray = []
	for p in ps:
		bits.append("%s=%d" % [p[0], p[1]])
	return " ".join(bits)

static func _diff_names(ps: Array, want: Dictionary) -> PackedStringArray:
	var out: PackedStringArray = []
	for p in ps:
		if want.has(p[0]) and int(want[p[0]]) != int(p[1]):
			out.append(p[0])
	return out
