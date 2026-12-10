extends SceneTree
## QA night Q3 systems (lane qanight-sys): focused checks the soak / progress data does not answer. Report-only: it
## reads the game and drives it with the sim's own commands; it never changes game code.
##
##   --mode=s3 (headless): a new world played by the stage 3 pacing player (tests/test_stage3_pacing.gd S3Player) to
##     --min game minutes, the whole tech tree queued once the player queues its own stage 3 research, roads laid from
##     the first storage to up to 6 workplaces once Roads is researched. Probes:
##       hauling   haul tasks per second, with a hand cart (task.cart) or not, units per ground trip, ground piles
##       roads     SUB units walked per tick by unloaded adults on a road tile vs off one (storm slow-down excluded)
##       power     every network's supply / demand / ratio each second (negative, NaN, demand > 0 with ratio 0 ...)
##       night     share of colonists with a bed who are inside at night (shelter call) vs by day
##       hazards   storm seconds, cold seconds, colonist hp drops (injuries), downs, stalkers, fires, deaths by cause
##       stock     any negative stock / NaN
##     and A/B tests on clones (SaveSystem to_json -> from_json, no player) at --ab game min (0 = when work_orders is
##     researched): a production target rule (target 1 vs none: output over --abmin min), restock (input buffer), and
##     the immigration policy (open / limited / closed: accept_migrants on a 4+2+1 group, then pop after 1 min).
##     godot --headless --path . -s tools/qa/systems.gd -- --mode=s3 --seed=1 --min=130 --out=<dir>
##   --mode=fx (windowed): main.tscn world "QA sys fx s<seed>" (title's create path), the hero placed next to a tree
##     then a rock, gathering by command; a screenshot sequence of the crack stages and the break / buck / pick-up;
##     then time stepped to night: shots at the colony (light, people going home).
##     godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/systems.gd -- --mode=fx --seed=7 --out=<dir>
## Judge by the one line "SYS END {...}" (json); per-minute rows "SYS row ..."; anomalies "SYS BAD ...".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Tech = preload("res://sim/tech.gd")
const Industry = preload("res://sim/industry.gd")
const Automation = preload("res://sim/automation.gd")
const S3 = preload("res://tests/test_stage3_pacing.gd")
const R = Defs.Res
const T = Defs.Terrain
const MIN := 1800

var cfg := {"mode": "s3", "seed": 1, "min": 130, "diff": "chill", "out": "qa_out/systems", "ab": 0, "abmin": 3,
	"real": 15.0, "days": 2}
var bad: Array = []
var t0 := Time.get_ticks_msec()

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			var k := kv[0]
			if cfg.has(k):
				if typeof(cfg[k]) == TYPE_INT:
					cfg[k] = int(kv[1])
				elif typeof(cfg[k]) == TYPE_FLOAT:
					cfg[k] = float(kv[1])
				else:
					cfg[k] = kv[1]
	var out: String = cfg.out
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://" + out)
	cfg.out = out
	DirAccess.make_dir_recursive_absolute(out)
	if cfg.mode == "fx":
		_run_fx()
	elif cfg.mode == "dawn":
		_run_dawn()
		quit(0)
	else:
		_run_s3()
		quit(0)

# --- dawn mode: the S-7 slow tick (every colonist leaves shelter and thinks in the same tick at dawn) -----------------
## --mode=dawn: the sandbox Developed town (Sandbox.setup_new "town", as soak --sandbox=1), stepped --days game days
## (default 1) while a dawn probe runs each dawn; also used at the end of --mode=s3.

const Sandbox = preload("res://sim/sandbox.gd")
const Colony = preload("res://sim/colony.gd")
const Pathfind = preload("res://sim/pathfind.gd")

func _run_dawn() -> void:
	Colony.prof_on = true
	var s = Sim.new()
	s.new_game(int(cfg.seed) & 0x7fffffff)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	var res: Array = []
	var days := maxi(1, int(cfg.get("days", 2)))
	for d in days:
		res.append(_dawn_probe(s, "sandbox d%d" % d))
		if (Time.get_ticks_msec() - t0) / 60000.0 > float(cfg.real):
			break
	_save_json("dawn_s%d.json" % int(cfg.seed), {"cfg": cfg, "dawns": res, "bad": bad})
	var last: Dictionary = res.back()
	print("SYS END %s" % JSON.stringify({"mode": "dawn", "dawns": res.size(), "pop": s.colony.population(),
		"dawn_ms": last.dawn_ms, "normal_ms_mean": last.normal_ms_mean, "think_ms_sum": last.think_ms_sum,
		"woke": last.woke, "bad": bad.size()}))

## Steps s to the last night tick, times the dawn tick against the 30 ticks before it, and on a clone wakes every
## sheltering colonist by hand (what _tick_agent does when night_call drops: _release, then _think), timing each.
func _dawn_probe(s, label: String) -> Dictionary:
	var guard := 0
	var normal := PackedInt64Array()
	while int(s.day_time) != Defs.DAY_TICKS - 1 and guard < Defs.DAY_TICKS + 10:
		guard += 1
		var u := Time.get_ticks_usec()
		s.step()
		if int(s.day_time) >= Defs.DAY_TICKS - 31 and int(s.day_time) < Defs.DAY_TICKS - 1:
			normal.append(Time.get_ticks_usec() - u)
	var k = _clone(s)
	var sh0 := 0
	for a in s.colony.agents:
		if String(a.task.get("k", "")) == "shelter":
			sh0 += 1
	var u0 := Time.get_ticks_usec()
	s.step()                                         # the dawn tick
	var dawn_us := Time.get_ticks_usec() - u0
	var col_parts := Array(Colony.prof)
	var after := PackedInt64Array()
	for i in 30:
		var u := Time.get_ticks_usec()
		s.step()
		after.append(Time.get_ticks_usec() - u)
	var per: Array = []
	var by_task := {}
	var think_sum := 0
	if k != null:
		var c = k.colony
		c.night_call = false
		c._paths_left = Colony.PATHS_PER_TICK
		for a in c.agents.duplicate():
			if String(a.task.get("k", "")) != "shelter":
				continue
			var pf := Pathfind.calls
			var u := Time.get_ticks_usec()
			c._release(a)
			a.wait = 0
			if a.task.get("k", "") == "shelter":
				a.task = {}
			if a.path.is_empty() and a.task.is_empty():
				c._think(a)
			var dt := Time.get_ticks_usec() - u
			think_sum += dt
			var tk := String(a.task.get("k", "")) if a.task is Dictionary else ""
			var key := "%s%s" % [tk if tk != "" else "-", "/worker" if int(a.b) != 0 else "/idle"]
			if not by_task.has(key):
				by_task[key] = [0, 0]
			by_task[key][0] += 1
			by_task[key][1] += dt
			per.append({"id": int(a.id), "us": dt, "task": tk, "b": int(a.b), "carry": int(a.carry), "ls": int(a.get("ls", 0)),
				"pf": Pathfind.calls - pf, "wait": int(a.wait)})
	per.sort_custom(func(x, y): return int(x.us) > int(y.us))
	var nm := 0.0
	for v in normal:
		nm += v
	nm /= maxf(1.0, normal.size())
	var am := 0.0
	for v in after:
		am += v
	am /= maxf(1.0, after.size())
	var r := {"label": label, "tick": s.tick, "pop": s.colony.population(), "buildings": s.colony.buildings.size(),
		"sheltering": sh0, "dawn_ms": snappedf(dawn_us / 1000.0, 0.01), "dawn_col_prof": col_parts,
		"normal_ms_mean": snappedf(nm / 1000.0, 0.001), "after_ms_mean": snappedf(am / 1000.0, 0.001),
		"after_ms_max": snappedf(Array(after).max() / 1000.0, 0.01), "woke": per.size(),
		"think_ms_sum": snappedf(think_sum / 1000.0, 0.01), "by_task": by_task, "top": per.slice(0, 8)}
	print("SYS dawn %s" % JSON.stringify(r))
	return r

func _bad(what: String) -> void:
	if bad.size() < 200:
		bad.append(what)
		print("SYS BAD " + what)

func _save_json(name: String, d: Dictionary) -> void:
	var f := FileAccess.open(String(cfg.out).path_join(name), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(d, " "))
		f.close()

# --- s3 mode -------------------------------------------------------------------------------------------------------

class SP extends S3.S3Player:
	var host                         # the SceneTree script (bad())
	var tree_queued := false
	var roads_laid := false
	var pr := {}                     # probe accumulators
	var prev_pos := {}               # agent id -> [x, y]
	var prev_hp := {}
	var prev_ev: Array = []
	var deaths_by := {}
	var ev_counts := {}
	var rows: Array = []

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)
		for k in ["haul_s", "haul_cart_s", "haul_trip_n", "haul_trip_units", "haul_trip_max", "road_d", "road_n",
				"off_d", "off_n", "night_bed_s", "night_in_s", "day_bed_s", "day_in_s", "storm_s", "cold_s",
				"hp_drops", "downs_s", "stalkers_max", "fire_s", "fire_max", "pw_checks", "pw_brown_s",
				"pw_dead_s", "neg_stock", "trip_cart_units", "trip_cart_n"]:
			pr[k] = 0

	func _note() -> void:
		super._note()
		_probe_tick()

	func _probe_tick() -> void:
		var c = s.colony
		# roads: unloaded adults' step length per tick, on a road vs off (only when roads exist; no storm slow-down)
		var roads_on: bool = not c.roads.is_empty() and int(c.move_pct) == 100
		for a in c.agents:
			var id := int(a.id)
			if roads_on and int(a.carry) < 0 and int(a.get("ls", 0)) == 0 and not a.get("down", false):
				var pp = prev_pos.get(id)
				if pp != null:
					var d := maxi(absi(int(a.x) - int(pp[0])), absi(int(a.y) - int(pp[1])))
					if d > 0 and d < Defs.SUB:
						if c.roads.has(Defs.tkey(int(pp[0]) / Defs.SUB, int(pp[1]) / Defs.SUB)):
							pr.road_d += d
							pr.road_n += 1
						else:
							pr.off_d += d
							pr.off_n += 1
			prev_pos[id] = [int(a.x), int(a.y)]
		if s.tick % 30 != 0:
			return
		_probe_second()

	func _probe_second() -> void:
		var c = s.colony
		var night: bool = s.is_night()
		var storm: bool = int(s.storm_t) > 0
		if storm:
			pr.storm_s += 1
		var cold := 0
		var downs := 0
		for a in c.agents:
			var id := int(a.id)
			var t: Dictionary = a.task if a.task is Dictionary else {}
			if String(t.get("k", "")) == "haul":
				pr.haul_s += 1
				if t.get("cart", false):
					pr.haul_cart_s += 1
				if String(t.get("s", "")) == "dst" and int(a.carry) >= 0:
					var key := "trip_%d_%d" % [id, int(t.get("g", 0))]
					if not pr.has(key):
						pr[key] = 1
						pr.haul_trip_n += 1
						pr.haul_trip_units += int(a.amt)
						pr.haul_trip_max = maxi(int(pr.haul_trip_max), int(a.amt))
						if t.get("cart", false):
							pr.trip_cart_n += 1
							pr.trip_cart_units += int(a.amt)
			if int(a.get("cold", 0)) > 0:
				cold += 1
			if a.get("down", false):
				downs += 1
			var hp := int(a.hp)
			if prev_hp.has(id) and hp < int(prev_hp[id]):
				pr.hp_drops += 1
			prev_hp[id] = hp
			if int(a.get("sh", 0)) > 0 and Families_can_work(a):
				if c.night_call and night and not storm:
					pr.night_bed_s += 1
					if a.get("inside", false):
						pr.night_in_s += 1
				elif not c.night_call:
					pr.day_bed_s += 1
					if a.get("inside", false):
						pr.day_in_s += 1
		if cold > 0:
			pr.cold_s += 1
		pr.downs_s += downs
		pr.stalkers_max = maxi(int(pr.stalkers_max), int(s.creatures.count(Defs.Creature.STALKER)))
		var fires := 0
		for b in c.buildings:
			if int(b.get("fire", 0)) > 0:
				fires += 1
		if fires > 0:
			pr.fire_s += 1
			pr.fire_max = maxi(int(pr.fire_max), fires)
		for n in c.power.networks:
			pr.pw_checks += 1
			var sup := int(n.supply)
			var dem := int(n.demand)
			var rat := int(n.ratio)
			if sup < 0 or dem < 0 or rat < 0 or rat > 100:
				host._bad("power net %d supply %d demand %d ratio %d at min %.1f" % [int(n.id), sup, dem, rat, s.tick / 1800.0])
			if dem > 0 and sup > 0 and sup < dem:
				pr.pw_brown_s += 1
			if dem > 0 and sup <= 0:
				pr.pw_dead_s += 1
		for r in Defs.RES_COUNT:
			var v = c.stock[r]
			if int(v) < 0 or (typeof(v) == TYPE_FLOAT and is_nan(v)):
				pr.neg_stock += 1
				host._bad("stock %d = %s at min %.1f" % [r, str(v), s.tick / 1800.0])
		_scan_events()
		if s.tick % MIN == 0:
			_minute_row()
		_driver()

	static func Families_can_work(a: Dictionary) -> bool:
		return int(a.get("ls", 0)) == 0

	func _scan_events() -> void:
		var ev: Array = s.events
		if ev == prev_ev:
			return
		var k := mini(prev_ev.size(), ev.size())
		while k > 0:
			if prev_ev.slice(prev_ev.size() - k) == ev.slice(0, k):
				break
			k -= 1
		for i in range(k, ev.size()):
			var m := String(ev[i])
			var cause := ""
			if m.begins_with("A colonist died ("):
				cause = m.substr(17, m.find(")") - 17)
				deaths_by[cause] = int(deaths_by.get(cause, 0)) + 1
			var tag := m.left(28)
			var re := RegEx.create_from_string("[0-9]+")
			tag = re.sub(tag, "#", true)
			ev_counts[tag] = int(ev_counts.get(tag, 0)) + 1
		prev_ev = ev.duplicate()

	func _minute_row() -> void:
		var c = s.colony
		var sup := 0
		var dem := 0
		for n in c.power.networks:
			sup += int(n.supply)
			dem += int(n.demand)
		var row := {"min": s.tick / MIN, "pop": c.population(), "techs": c.tech.done.size(), "roads": c.roads.size(),
			"pw_sup": sup, "pw_dem": dem, "nets": c.power.networks.size(), "haul_s": pr.haul_s, "cart_s": pr.haul_cart_s,
			"carts": c.tech.bonus_pct("carts"), "planks": c.stock[R.PLANKS], "logs": c.stock[R.LOGS],
			"stone": c.stock[R.STONE], "parts": c.produced[R.PARTS], "iron": c.produced[R.IRON], "hp_drops": pr.hp_drops,
			"stalkers_max": pr.stalkers_max, "fire_s": pr.fire_s, "storm_s": pr.storm_s}
		rows.append(row)
		if int(row.min) % 10 == 0:
			print("SYS row %s" % JSON.stringify(row))

	# The whole tree + roads (the S3Player only plays its own plan).
	func _driver() -> void:
		var c = s.colony
		if queued and not tree_queued:
			tree_queued = true
			for n in Tech.NODES:
				var nid := String(n.id)
				if not c.tech.done.has(nid) and c.tech.current != nid and not c.tech.queue.has(nid):
					s.enqueue(Commands.research_queue(s.tick, nid, "add"))
			print("SYS tree queued at min %.1f" % (s.tick / 1800.0))
		if not roads_laid and c.tech.rule_unlocked("roads") and int(c.stock[R.STONE]) >= 80:
			roads_laid = true
			var store = null
			for b in c.buildings:
				if b.done and String(b.kind) in ["crate", "storage", "warehouse"]:
					store = b
					break
			if store == null:
				return
			var n := 0
			for b in c.buildings:
				if n >= 6 or not b.done or int(b.workers) <= 0 or b == store:
					continue
				n += 1
				s.enqueue(Commands.road(s.tick, int(store.x), int(store.y) + int(store.h), int(b.x), int(b.y) + int(b.h)))
			print("SYS roads ordered: %d runs from %s#%d at min %.1f" % [n, store.kind, store.id, s.tick / 1800.0])

func _clone(s) -> Variant:
	var b = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), b)
	if err != "":
		_bad("clone failed: " + err)
		return null
	return b

func _steps(s, n: int) -> void:
	for i in n:
		s.step()

func _ab_tests(s) -> Dictionary:
	var out := {"at_min": snappedf(s.tick / 1800.0, 0.1)}
	var c = s.colony
	# 1. production target rule
	var pick = null
	for b in c.buildings:
		if b.done and int(b.workers) > 0 and Automation.output_res(c, b) >= 0 and int(b.get("target", 0)) == 0 \
				and not (String(b.kind) in ["crate", "storage", "house", "hut", "farm"]):
			pick = b
			break
	if pick == null:
		for b in c.buildings:
			if b.done and int(b.workers) > 0 and Automation.output_res(c, b) >= 0:
				pick = b
				break
	if pick != null:
		var r := Automation.output_res(c, pick)
		var res := {}
		for v in [0, 1, 9999]:
			var k = _clone(s)
			if k == null:
				continue
			k.enqueue(Commands.set_target(k.tick, int(pick.id), v))
			var p0 := int(k.colony.produced[r])
			_steps(k, int(cfg.abmin) * MIN)
			var kb = k.colony.building(int(pick.id))
			res["target_%d" % v] = {"made": int(k.colony.produced[r]) - p0, "rule": int(kb.get("target", 0)) if kb != null else -1,
				"workers": int(kb.workers) if kb != null else -1, "stock": int(k.colony.stock[r])}
		out["target"] = {"building": "%s#%d" % [pick.kind, pick.id], "res": r, "stock_at_start": int(c.stock[r]),
			"min": int(cfg.abmin), "runs": res}
	# 2. restock rule on a building with inputs
	var pick2 = null
	for b in c.buildings:
		if b.done and not Automation.inputs(b).is_empty():
			pick2 = b
			break
	if pick2 != null:
		var res2 := {}
		for v in [0, 20]:
			var k = _clone(s)
			if k == null:
				continue
			k.enqueue(Commands.set_restock(k.tick, int(pick2.id), v))
			_steps(k, int(cfg.abmin) * MIN)
			var kb = k.colony.building(int(pick2.id))
			var inp := []
			if kb != null:
				for rp in Automation.inputs(kb):
					var r := int(rp[0])
					inp.append([r, int(kb.inp[r])])
			res2["restock_%d" % v] = {"inputs": inp, "rule": int(kb.get("restock", 0)) if kb != null else -1,
				"in_cap": Automation.in_cap(kb) if kb != null else -1}
		out["restock"] = {"building": "%s#%d" % [pick2.kind, pick2.id], "runs": res2}
	# 3. immigration policy
	var res3 := {}
	for pol in ["open", "limited", "closed"]:
		var k = _clone(s)
		if k == null:
			continue
		k.enqueue({"type": "set_immigration_policy", "tick": k.tick, "policy": pol})
		_steps(k, 30)
		var pop0: int = k.colony.population()
		var beds: int = k.colony.housing_capacity()
		var n: int = k.families.accept_migrants({"adults": 4, "children": 2, "elders": 1, "from": -1})
		var n2: int = k.families.accept_migrants({"adults": 4, "children": 0, "elders": 0, "from": -1})
		_steps(k, MIN)
		res3[pol] = {"policy_now": k.families.policy, "pop0": pop0, "beds": beds, "accepted": n, "accepted_2nd": n2,
			"pop_after_1min": k.colony.population()}
		if pol == "closed" and (n > 0 or n2 > 0):
			_bad("closed policy accepted migrants")
		if k.colony.population() != pop0 + n + n2:
			_bad("policy %s: accepted %d+%d but pop %d -> %d" % [pol, n, n2, pop0, k.colony.population()])
	out["immigration"] = res3
	return out

func _run_s3() -> void:
	var diff: int = Defs.Difficulty.HARD if String(cfg.diff) == "hard" else Defs.Difficulty.CHILL
	var p = SP.new(int(cfg.seed), diff)
	p.host = self
	var ab := {}
	var cap := int(cfg.min) * MIN
	print("SYS s3 seed=%d diff=%s min=%d" % [cfg.seed, cfg.diff, cfg.min])
	while p.s.tick < cap:
		p.run(MIN, "")
		var c = p.s.colony
		if ab.is_empty() and ((int(cfg.ab) > 0 and p.s.tick >= int(cfg.ab) * MIN) or
				(int(cfg.ab) == 0 and c.tech.rule_unlocked("work_orders") and c.tech.rule_unlocked("logistics")
				and p.s.tick >= 60 * MIN)):
			print("SYS ab start at min %.1f" % (p.s.tick / 1800.0))
			ab = {"started_min": p.s.tick / MIN}
			ab.merge(_ab_tests(p.s), true)
			print("SYS ab %s" % JSON.stringify(ab))
		if (Time.get_ticks_msec() - t0) / 60000.0 > float(cfg.real):
			print("SYS stop: real-time cap %.0f min at game min %d" % [cfg.real, p.s.tick / MIN])
			break
	var c = p.s.colony
	var pr: Dictionary = p.pr
	var clean := {}
	for k in pr:
		if not String(k).begins_with("trip_"):
			clean[k] = pr[k]
		elif String(k) in ["trip_cart_units", "trip_cart_n"]:
			clean[k] = pr[k]
	var road_mean := float(pr.road_d) / maxf(1.0, float(pr.road_n))
	var off_mean := float(pr.off_d) / maxf(1.0, float(pr.off_n))
	var sm := {"seed": cfg.seed, "diff": cfg.diff, "end_min": p.s.tick / MIN, "pop": c.population(),
		"techs_done": c.tech.done.size(), "techs_total": Tech.NODES.size(), "roads": c.roads.size(),
		"carts_pct": c.tech.bonus_pct("carts"), "road_step_mean": snappedf(road_mean, 0.01),
		"off_step_mean": snappedf(off_mean, 0.01), "road_speed_ratio": snappedf(road_mean / maxf(0.01, off_mean), 0.001),
		"road_samples": pr.road_n, "night_inside_pct": snappedf(100.0 * pr.night_in_s / maxf(1.0, pr.night_bed_s), 0.1),
		"day_inside_pct": snappedf(100.0 * pr.day_in_s / maxf(1.0, pr.day_bed_s), 0.1),
		"haul_trip_mean": snappedf(float(pr.haul_trip_units) / maxf(1.0, pr.haul_trip_n), 0.01),
		"cart_trip_mean": snappedf(float(pr.trip_cart_units) / maxf(1.0, pr.trip_cart_n), 0.01),
		"deaths": p.deaths_by, "probe": clean, "ab": ab, "bad": bad.size(), "real_s": (Time.get_ticks_msec() - t0) / 1000.0}
	_save_json("systems_s%d_%s.json" % [cfg.seed, cfg.diff], {"cfg": cfg, "summary": sm, "rows": p.rows,
		"events": p.ev_counts, "bad": bad})
	print("SYS END %s" % JSON.stringify(sm))

# --- fx mode (windowed) --------------------------------------------------------------------------------------------

var main
var shots := 0

func _shot(tag: String) -> void:
	await process_frame
	var img: Image = root.get_texture().get_image()
	if img != null:
		shots += 1
		img.save_png(String(cfg.out).path_join("fx_%02d_%s.png" % [shots, tag]))

func _find_target(s, kinds: Array) -> Variant:
	var h: Vector2i = s.hero_tile()
	for r in range(2, 25):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if p.y < 1 or p.y >= Defs.WORLD_H - 1:
					continue
				if not (int(s.world.tile(p.x, p.y)) in kinds) or s.hero_step(p) != "cut":
					continue
				for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var q: Vector2i = p + o
					# hero_free takes sub-tile units (sim.gd hero_free divides by SUB), not tiles
					if s.hero_free(posmod(q.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2, q.y * Defs.SUB + Defs.SUB / 2):
						return [p, Vector2i(posmod(q.x, Defs.WORLD_W), q.y)]
	return null

func _break_seq(s, kinds: Array, name: String) -> Dictionary:
	var f = _find_target(s, kinds)
	if f == null:
		_bad("fx: no %s near the hero" % name)
		return {"found": false}
	var p: Vector2i = f[0]
	var q: Vector2i = f[1]
	s.hero_x = q.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = q.y * Defs.SUB + Defs.SUB / 2
	for i in 20:
		await process_frame
	s.enqueue(Commands.gather(s.tick, p.x, p.y))
	var seq: Array = []
	var last_step := ""
	var last_q := -1
	var after := 0
	var t_start := Time.get_ticks_msec()
	await _shot("%s_before" % name)
	while Time.get_ticks_msec() - t_start < 90000:
		await process_frame
		var st: String = s.hero_step(p)
		var fr: float = s.hero_work_frac()
		var qn := int(fr * 4.0)
		if st != last_step:
			seq.append({"tick": s.tick, "step": st, "gather": s.hero_gather, "frac": s.hero_work_frac()})
			print("SYS fx %s step '%s' -> '%s' at tick %d" % [name, last_step, st, s.tick])
			last_step = st
			last_q = -1
			after = 6
			await _shot("%s_step_%s" % [name, st if st != "" else "done"])
		elif qn != last_q and st != "":
			last_q = qn
			await _shot("%s_%s_q%d" % [name, st, qn])
		elif after > 0:
			after -= 1
			if after % 3 == 0:
				await _shot("%s_after_%s" % [name, st if st != "" else "done"])
		if s.hero_gather < 0 and after <= 0:
			break
	await _shot("%s_end" % name)
	return {"found": true, "tile": [p.x, p.y], "seq": seq, "real_s": (Time.get_ticks_msec() - t_start) / 1000.0,
		"ended_gather": s.hero_gather}

func _run_fx() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 5:
		await process_frame
	var store = main.world_store
	var meta: Dictionary = store.create_world("QA sys fx s%d" % int(cfg.seed), int(cfg.seed), Defs.Difficulty.CHILL, "")
	if meta.is_empty():
		print("SYS END {\"fail\": \"create_world\"}")
		quit(1)
		return
	main._on_new_world(String(meta.id))
	for i in 30:
		await process_frame
	# a new world opens on the Landing laws modal; while it is up the hero never starts the gather (cac3b9 rerun 43a72b)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
		for i in 10:
			await process_frame
	var s = main.sim
	var res := {"world": meta.id}
	res["tree"] = await _break_seq(s, [T.FOREST], "tree")
	res["rock"] = await _break_seq(s, [T.ROCK, T.BOULDER], "rock")
	# night: step the sim until 1 game min into the night, hero at the crate
	var home: Vector2i = s.colony.home
	s.hero_x = home.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = (home.y + 3) * Defs.SUB + Defs.SUB / 2
	var guard := 0
	while not (s.is_night() and int(s.day_time) >= Defs.NIGHT_START + MIN) and guard < 400:
		guard += 1
		for i in 120:
			s.step()
		await process_frame
	for i in 20:
		await process_frame
	await _shot("night_colony")
	var ins := 0
	var beds := 0
	for a in s.colony.agents:
		if int(a.get("sh", 0)) > 0:
			beds += 1
			if a.get("inside", false):
				ins += 1
	res["night"] = {"day_time": s.day_time, "is_night": s.is_night(), "night_call": s.colony.night_call,
		"with_bed": beds, "inside": ins, "pop": s.colony.population()}
	_save_json("fx_s%d.json" % int(cfg.seed), {"cfg": cfg, "res": res, "bad": bad})
	print("SYS END %s" % JSON.stringify({"mode": "fx", "shots": shots, "tree_steps": res.tree.get("seq", []).size(),
		"rock_steps": res.rock.get("seq", []).size(), "night": res.night, "bad": bad.size(), "world": meta.id}))
	quit(0)
