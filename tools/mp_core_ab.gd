extends SceneTree
## Lane mp-core-p (multiplayer stage 2): the main-vs-lane proof for MP-CORE. MP-CORE moves the hero into per-player
## objects, adds sim.players, per-player step loops and a by/scope check on commands. With one player and no `by`,
## single player must stay bit-for-bit identical to origin/main and no slower. This file runs UNCHANGED on both trees
## (tools/cloud_mp_core_ab.sh copies it into a clone of main), so it only uses APIs main has: Sim.new, new_game,
## enqueue, step, state_hash, SaveSystem.to_json/from_json, Sandbox.setup_new, Sim.citizens_new_worlds, Sim.prof,
## the balance player (tests/test_balance.gd) and the lockstep bots (tests/lockstep_bot.gd), each side its own copy.
##
## Cases (--case=balance,town,saves,n2cost; default balance,town,saves):
##   balance  tests/test_balance.gd Player (Chill, the scripted player + hero) exactly as tools/perf5_bench.gd drives it,
##            per seed, citizens off and/or on (Sim.citizens_new_worlds before new_game).
##   town     Sim.new + new_game(seed) + Sandbox.setup_new(s, "town", true) (the developed, chartered town) driven by two
##            tests/lockstep_bot.gd bots (slots 0 and 1, every tick, through s.enqueue, no `by`), as
##            tools/lockstep_record.gd --start=town does (tools/fixtures/lockstep_xplat_town.json).
##   saves    every save-format JSON in --files (default: res://tests/fixtures + res://tools/fixtures) and in --gen and
##            --own (dirs of saves written mid-run by balance/town; on cloud --gen is BASE's dir on both sides, so the
##            lane loads main's saves, and --own the side's own). Saves from --gen written with citizens off also load as
##            a v1 and a v2 save (the migration paths of tests/run_tests.gd: hero_gather/hero_work/hero_health...).
##            Per save: state_hash after from_json, after a to_json/from_json round trip, and after 600 more ticks.
##   n2cost   seed 11, no input, Chill, one colony vs two (add_player at the default landing), Sim.prof on: per-tick
##            Sim.step and every Sim.prof slot. n=2 needs Sim.add_player: main runs n=1 alone (the per-slot baseline).
## Output, one line per run (Sim.step timed alone with Time.get_ticks_usec(); the first --warmup ticks are left out of
## mean/p99/worst on both sides; hashes = state_hash at 1/4, 2/4, 3/4 and the end of the run):
##   MPAB run tag=<side> case=<case> seed=<n> cit=<0|1> rep=<r> hashes=<q1,q2,q3,end> mean=<us> p99=<us> worst=<us>
##   MPAB save tag=<side> name=<fixture> h=<a,b,c>        (ERR:<message> in place of a hash when from_json fails)
##   MPAB n2 tag=<side> seed=<n> cit=<c> n=<1|2> step_mean=<us> step_p99=<us> slots=<m0;...;m6> ms=<wall>
##   MPAB slots tag=<side> case=<case> seed=<n> cit=<c> rep=<r> step_mean=<us> slots=<m0;...;m6>  (runs with Sim.prof on)
## godot --headless --path . -s tools/mp_core_ab.gd -- --tag=lane --case=balance,town,saves --seeds=1-4 --minutes=30
##     --reps=2 --cit=0,1 [--town-seeds=11 --town-minutes=20 --town-reps=1 --warmup=300 --savedir=ABS --gen=ABS
##     --own=ABS --files=ABS1,ABS2 --hold=600 --variants=1 --n2-seed=11 --n2-minutes=30]
## Cloud: tools/cloud_mp_core_ab.sh (base = a clone of origin/main and lane = this tree, side by side, one runner).

const TB = preload("res://tests/test_balance.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const SaveSystem = preload("res://sim/save_system.gd")

var opt := {"tag": "x", "case": "balance,town,saves", "seeds": "1-4", "minutes": "30", "reps": "2", "cit": "0,1",
	"town-seeds": "11", "town-minutes": "20", "town-reps": "1", "warmup": "300", "savedir": "user://mpab",
	"gen": "", "own": "", "files": "", "hold": "600", "variants": "1", "n2-seed": "11", "n2-minutes": "30"}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = kv[1]
		else:
			print("MPAB warn unknown arg %s" % a)
	var tag: String = opt.tag
	var savedir: String = opt.savedir
	DirAccess.make_dir_recursive_absolute(savedir)
	print("MPAB start tag=%s args=%s" % [tag, JSON.stringify(opt)])
	var t0 := Time.get_ticks_msec()
	for c in String(opt.case).split(","):
		match c:
			"balance":
				_case_balance(tag, savedir)
			"town":
				_case_town(tag, savedir)
			"saves":
				_case_saves(tag)
			"n2cost":
				_case_n2(tag)
			"":
				pass
			_:
				print("MPAB warn unknown case %s" % c)
	print("MPAB done tag=%s ms=%d" % [tag, Time.get_ticks_msec() - t0])
	quit(0)

# ---------------------------------------------------------------- cases

func _case_balance(tag: String, savedir: String) -> void:
	var ticks := int(float(opt.minutes) * 60.0 * Defs.TICK_RATE)
	for cit in _ints(opt.cit):
		for sd in _ints(opt.seeds):
			for r in int(opt.reps):
				Sim.citizens_new_worlds = cit == 1
				var p = TB.Player.new(sd, Defs.Difficulty.CHILL)   # new_game + the tick-0 difficulty command
				Sim.citizens_new_worlds = false
				var s = p.s
				var save_at := ticks / 2 if r == 0 else -1
				var before := func(i: int) -> void:
					if i % TB.THINK_TICKS == 0:
						p._think()
					Pathfind.fail_log.clear()
					p._hero()
					Pathfind.fail_log.clear()
				var after := func() -> void:
					p._note()
				var res := _drive(s, ticks, before, after, save_at, "%s/balance_s%d_c%d.json" % [savedir, sd, cit])
				_print_run(tag, "balance", sd, cit, r, res)

func _case_town(tag: String, savedir: String) -> void:
	var ticks := int(float(opt["town-minutes"]) * 60.0 * Defs.TICK_RATE)
	for cit in _ints(opt.cit):
		for sd in _ints(opt["town-seeds"]):
			for r in int(opt["town-reps"]):
				_prof(false)
				Sim.citizens_new_worlds = cit == 1
				var s = Sim.new()
				s.new_game(sd)
				Sim.citizens_new_worlds = false
				Sandbox.setup_new(s, "town", true)
				var bots := [Bot.new(0), Bot.new(1)]
				var save_at := ticks / 2 if r == 0 else -1
				var before := func(_i: int) -> void:
					for b in bots:
						b.act(s, s.tick)
				var after := func() -> void:
					if s.tick % 64 == 0:
						Pathfind.fail_log.clear()
				var res := _drive(s, ticks, before, after, save_at, "%s/town_s%d_c%d.json" % [savedir, sd, cit])
				_print_run(tag, "town", sd, cit, r, res)

func _case_saves(tag: String) -> void:
	_prof(false)
	var items: Array = []           # [name, text]
	var files: Array = []
	if String(opt.files) != "":
		for f in String(opt.files).split(","):
			if f != "":
				files.append(f)
	else:
		for d in ["res://tests/fixtures", "res://tools/fixtures"]:
			for f in _json_in(d):
				files.append(f)
	for f in files:
		var text := FileAccess.get_file_as_string(f)
		if _is_save(text):
			items.append(["fixture:" + String(f).get_file(), text])
	for pair in [["gen", String(opt.gen)], ["own", String(opt.own)]]:
		if pair[1] == "":
			continue
		for f in _json_in(pair[1]):
			var text := FileAccess.get_file_as_string(f)
			if not _is_save(text):
				continue
			var base_name: String = String(f).get_file()
			items.append(["%s:%s" % [pair[0], base_name], text])
			if pair[0] == "gen" and int(opt.variants) == 1 and base_name.contains("_c0"):
				items.append(["gen:%s@v1" % base_name, _as_v1(text)])
				items.append(["gen:%s@v2" % base_name, _as_v2(text)])
	print("MPAB saves tag=%s count=%d" % [tag, items.size()])
	var hold := int(opt.hold)
	for it in items:
		var a = Sim.new()
		var err: String = SaveSystem.from_json(it[1], a)
		if err != "":
			print("MPAB save tag=%s name=%s h=ERR:%s" % [tag, it[0], err.replace(" ", "_").replace(",", ";")])
			continue
		var ha: int = a.state_hash()
		var b = Sim.new()
		var err2: String = SaveSystem.from_json(SaveSystem.to_json(a, 1), b)
		var hb := "ERR:" + err2.replace(" ", "_").replace(",", ";") if err2 != "" else str(b.state_hash())
		for i in hold:
			a.step()
			if a.tick % 64 == 0:
				a.events.clear()
				_clear_event_to(a)
				Pathfind.fail_log.clear()
		print("MPAB save tag=%s name=%s h=%d,%s,%d" % [tag, it[0], ha, hb, a.state_hash()])

func _case_n2(tag: String) -> void:
	var sd := int(opt["n2-seed"])
	var ticks := int(float(opt["n2-minutes"]) * 60.0 * Defs.TICK_RATE)
	var warm := int(opt.warmup)
	var probe = Sim.new()
	var has_mp: bool = probe.has_method("add_player")   # main: n=1 only (the per-slot baseline)
	_prof(true)
	for cit in _ints(opt.cit):
		for n in ([1, 2] if has_mp else [1]):
			var t0 := Time.get_ticks_msec()
			Sim.citizens_new_worlds = cit == 1
			var s = Sim.new()
			s.new_game(sd)
			Sim.citizens_new_worlds = false
			s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
			var extra = null
			if n == 2:
				extra = s.call("add_player", "Bench", "Benchers", 1)
			if n == 2 and extra == null:
				print("MPAB n2 tag=%s seed=%d cit=%d n=2 add_player=null" % [tag, sd, cit])
				continue
			var us := PackedInt32Array()
			var slot_sum := PackedInt64Array()
			slot_sum.resize(Sim.prof.size())
			for i in ticks:
				var u0 := Time.get_ticks_usec()
				s.step()
				var d := Time.get_ticks_usec() - u0
				if i >= warm:
					us.append(d)
					for k in slot_sum.size():
						slot_sum[k] += Sim.prof[k]
				if s.tick % 64 == 0:
					s.events.clear()
					_clear_event_to(s)
					Pathfind.fail_log.clear()
			var st := _stats(us)
			var slots := PackedStringArray()
			for k in slot_sum.size():
				slots.append("%.2f" % (float(slot_sum[k]) / maxi(1, us.size())))
			print("MPAB n2 tag=%s seed=%d cit=%d n=%d step_mean=%.2f step_p99=%d slots=%s hash=%d ms=%d" % [tag, sd, cit,
				n, st.mean, st.p99, ";".join(slots), s.state_hash(), Time.get_ticks_msec() - t0])
	_prof(false)

# ---------------------------------------------------------------- the step loop

## Steps `s` for `ticks`: before(i) then the timed Sim.step, then after(); events cleared every 64 ticks (perf5 and
## lockstep_record do the same). At tick index save_at the save text goes to save_path (outside the timing).
func _drive(s, ticks: int, before: Callable, after: Callable, save_at: int, save_path: String) -> Dictionary:
	var t_start := Time.get_ticks_msec()
	var warm := int(opt.warmup)
	var us := PackedInt32Array()
	us.resize(maxi(0, ticks - warm))
	var qh: Array = []
	var q := maxi(1, ticks / 4)
	var slot_sum := PackedInt64Array()
	slot_sum.resize(Sim.prof.size())
	for i in ticks:
		before.call(i)
		var u0 := Time.get_ticks_usec()
		s.step()
		var d := Time.get_ticks_usec() - u0
		if i >= warm:
			us[i - warm] = d
			if Sim.prof_on:
				for k in slot_sum.size():
					slot_sum[k] += Sim.prof[k]
		if s.tick % 64 == 0:
			s.events.clear()
			_clear_event_to(s)
		after.call()
		if i == save_at:
			var f := FileAccess.open(save_path, FileAccess.WRITE)
			if f != null:
				f.store_string(SaveSystem.to_json(s, 1))
				f.close()
			else:
				print("MPAB warn cannot write %s" % save_path)
		if (i + 1) % q == 0 and qh.size() < 3:
			qh.append(s.state_hash())
	qh.append(s.state_hash())
	var slots := PackedStringArray()
	if Sim.prof_on:
		for k in slot_sum.size():
			slots.append("%.2f" % (float(slot_sum[k]) / maxi(1, us.size())))
	return {"us": us, "qh": qh, "ms": Time.get_ticks_msec() - t_start, "pop": s.colony.population(), "slots": ";".join(slots)}

func _print_run(tag: String, c: String, sd: int, cit: int, r: int, res: Dictionary) -> void:
	var st := _stats(res.us)
	var hs := PackedStringArray()
	for h in res.qh:
		hs.append(str(h))
	print("MPAB run tag=%s case=%s seed=%d cit=%d rep=%d hashes=%s mean=%.2f p99=%d worst=%d pop=%d ms=%d" % [tag, c, sd,
		cit, r, ",".join(hs), st.mean, st.p99, st.worst, res.pop, res.ms])
	if String(res.slots) != "":
		print("MPAB slots tag=%s case=%s seed=%d cit=%d rep=%d step_mean=%.2f slots=%s" % [tag, c, sd, cit, r, st.mean, res.slots])

# ---------------------------------------------------------------- helpers

## Sim.prof_on / Colony.prof_on (static) as one switch; the balance Player turns both on itself (as in perf5).
func _prof(on: bool) -> void:
	Sim.prof_on = on
	var col: Object = load("res://sim/colony.gd")
	if col.get("prof_on") != null:
		col.set("prof_on", on)

static func _stats(u: PackedInt32Array) -> Dictionary:
	var n := u.size()
	if n == 0:
		return {"mean": 0.0, "p99": 0, "worst": 0}
	var s := u.duplicate()
	s.sort()
	var tot := 0
	for x in u:
		tot += x
	return {"mean": float(tot) / n, "p99": s[mini(n - 1, int(n * 0.99))], "worst": s[n - 1]}

## "1-4" / "1,3,7" / "0,1" -> ints.
static func _ints(spec: String) -> Array:
	var out: Array = []
	for part in spec.split(","):
		if part.contains("-"):
			var ab := part.split("-")
			for v in range(int(ab[0]), int(ab[1]) + 1):
				out.append(v)
		elif part != "":
			out.append(int(part))
	return out

static func _json_in(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.ends_with(".json"):
			out.append(dir.path_join(f))
	out.sort()
	return out

## A save file (its format tag), not a lockstep fixture or anything else.
static func _is_save(text: String) -> bool:
	var d = JSON.parse_string(text)
	return typeof(d) == TYPE_DICTIONARY and d.get("format", "") == SaveSystem.SAVE_FORMAT

## What a v1 build wrote (tests/run_tests.gd test_save_v1_migrates).
static func _as_v1(text: String) -> String:
	var d: Dictionary = JSON.parse_string(text)
	d["version"] = 1
	for k in ["colony", "diffs", "difficulty", "hero_gather", "hero_work"]:
		d["sim"].erase(k)
	return JSON.stringify(d)

## What a v2 build wrote (tests/run_tests.gd test_save_v2_migrates_to_v3).
static func _as_v2(text: String) -> String:
	var d: Dictionary = JSON.parse_string(text)
	d["version"] = 2
	for k in ["day_time", "day", "weather", "hero_health", "attack", "game_over", "creatures", "explored"]:
		d["sim"].erase(k)
	if typeof(d["sim"].get("colony")) == TYPE_DICTIONARY:
		for ag in d["sim"]["colony"].get("agents", []):
			for k in ["hp", "cold", "down", "sh", "inside"]:
				ag.erase(k)
	return JSON.stringify(d)

# Sim.event keeps a parallel recipient list (event_to) on the lane; main has none and this file runs unchanged there.
func _clear_event_to(s) -> void:
	var et = s.get("event_to")
	if et != null:
		et.clear()
