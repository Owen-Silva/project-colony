extends SceneTree
## v0.2.1 lane L17: the half of the bench that must also run on the v0.2.0 tag (e30c0232). It uses ONLY APIs that
## exist at v0.2.0 (Sim.new/new_game/step, colony.place/debug_complete/add_colonists/set_workers/_rings, the
## army_spawn / army_focus commands, SaveSystem.to_json), so tools/qa/cloud_army_l17.sh copies this one file into a
## v0.2.0 worktree and runs it there and here in the same job.
##   godot --headless --path . -s tools/l17_compat.gd -- --mode=n1 [--ticks=3000] [--tag=lane]
##       N=1 scene: one 60-person colony, no army. Prints
##       "L17N1 tag=.. ticks=.. mean_us=.. p99_us=.. worst_us=.. pop=.."
##   godot --headless --path . -s tools/l17_compat.gd -- --mode=save --out=<file.json>
##       builds the same colony plus a small fight, plays 3000 ticks, writes SaveSystem.to_json(sim, 1) to <file> and
##       <file>.meta.json (tick, pop, buildings, army live). Prints "L17SAVE ok tick=.. bytes=.." or "L17SAVE FAIL ..".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const WARM := 600

func _init() -> void:
	var o := _opts()
	var mode := String(o.get("mode", "n1"))
	if mode == "n1":
		_n1(int(o.get("ticks", "3000")), String(o.get("tag", "lane")))
	elif mode == "save":
		_save(String(o.get("out", "l17_out/v020_save.json")))
	else:
		print("L17COMPAT FAIL unknown mode %s" % mode)
	quit(0)

func _opts() -> Dictionary:
	var d := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			d[kv[0]] = kv[1]
	return d

## The army_perf_ladder "none" colony: storage x2, farm x4, forager, 10 houses, 55 more colonists, full staff.
static func colony60(seed: int = 77):
	var s = Sim.new()
	s.new_game(seed)
	var c = s.colony
	for k in ["storage", "storage", "farm", "farm", "farm", "farm", "forager"]:
		_place(c, k)
	for i in 10:
		_place(c, "house")
	c.add_colonists(55)
	for b in c.buildings:
		if b.done and int(Defs.bdef(b.kind).get("cap", 0)) > 0:
			c.set_workers(b.id, int(Defs.bdef(b.kind).cap))
	return s

static func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(20):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0

static func stats(v: PackedInt32Array) -> Dictionary:
	var sum := 0
	var mx := 0
	for x in v:
		sum += x
		mx = maxi(mx, x)
	var so := v.duplicate()
	so.sort()
	var n := so.size()
	return {"mean": float(sum) / maxf(1.0, n), "p99": so[mini(n - 1, n * 99 / 100)] if n > 0 else 0, "worst": mx,
		"p50": so[n / 2] if n > 0 else 0}

func _n1(ticks: int, tag: String) -> void:
	var s = colony60()
	for i in WARM:
		s.step()
	var v := PackedInt32Array()
	v.resize(ticks)
	for t in ticks:
		var t0 := Time.get_ticks_usec()
		s.step()
		v[t] = Time.get_ticks_usec() - t0
	var st := stats(v)
	print("L17N1 tag=%s ticks=%d mean_us=%.1f p50_us=%d p99_us=%d worst_us=%d pop=%d" % [tag, ticks, st.mean, st.p50,
		st.p99, st.worst, s.colony.population()])

func _save(path: String) -> void:
	var s = colony60()
	for i in WARM:
		s.step()
	# a small fight east of home (v0.2.0 commands), so the save carries army rows too
	var c = s.colony
	var cx := posmod(int(c.home.x) + 60, Defs.WORLD_W)
	var cy := int(c.home.y)
	s.enqueue({"type": "army_spawn", "tick": s.tick, "kind": "militia", "faction": 0, "x": cx, "y": cy + 3, "n": 12, "squad": -2})
	s.enqueue({"type": "army_spawn", "tick": s.tick, "kind": "bandit_thug", "faction": 1, "x": cx, "y": cy - 6, "n": 12, "squad": -2})
	s.enqueue({"type": "army_focus", "tick": s.tick, "points": [[cx, cy]]})
	for i in 2400:
		s.step()
	var text: String = SaveSystem.to_json(s, 1)
	if text == "":
		print("L17SAVE FAIL empty save")
		return
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		print("L17SAVE FAIL cannot write %s" % path)
		return
	f.store_string(text)
	f.close()
	var live := -1
	if s.get("army") != null:
		live = int(s.army.live)
	var meta := {"tick": s.tick, "pop": c.population(), "buildings": c.buildings.size(), "army_live": live,
		"hash": s.state_hash()}
	var m := FileAccess.open(path + ".meta.json", FileAccess.WRITE)
	m.store_string(JSON.stringify(meta))
	m.close()
	print("L17SAVE ok tick=%d bytes=%d pop=%d buildings=%d army_live=%d" % [s.tick, text.length(), meta.pop,
		meta.buildings, live])
