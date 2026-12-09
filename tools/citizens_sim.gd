extends SceneTree
## Headless citizens harness (CITIZENS_CONTRACT.md section 6): the citizens facade on the fake colony
## (sim/citizens/host_stub.gd). Checks the ledger every tick, times citizens.step alone, replays the run and hashes it.
##   godot --headless --path . -s tools/citizens_sim.gd -- [--seed=1] [--difficulty=1] [--minutes=60]
##         [--fixture=normal|cpu200|real] [--ascii] [--seeds=1-3] [--cit=1] [--top=12]
## normal: the landing party runs --minutes game minutes (default 60); a status line every 5 game minutes; PASS =
##   ledger never broke, replay matched, every household in its own home, nobody hungry, food left > 0, CPU in budget.
## cpu200: 60 households / 200 people / ~150 finished buildings, 2 game days (default); PASS = CPU budget only.
## real (lane cit-perf): the real Sim (Chill landing, no input) on --seeds for --minutes (default 30) with citizens
##   on (--cit=1) or off (--cit=0); per-tick profile of Sim.step's parts (Sim.prof) with colony.step + citizens split
##   into cit.step, think (commons) and cit_place (HostColony.prof): mean / p99 / worst per column, the --top worst
##   ticks with their parts, and the end state hash. Judge nothing; it prints CITPROF lines.
## --ascii also prints the layout with every status line. CPU-heavy: run it through the test queue, not by hand.

const Defs = preload("res://sim/defs.gd")
const DefsCit = preload("res://sim/citizens/defs_cit.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const SimScript = preload("res://sim/sim.gd")

const TICKS_MIN := Defs.TICK_RATE * 60
const AVG_MAX_MS := 0.10
const WORST_MAX_MS := 0.40

var opt := {"seed": 1, "difficulty": 1, "minutes": -1, "fixture": "normal", "ascii": false, "seeds": "1-3", "cit": 1,
	"top": 12, "verify": 0, "probe": 1}

func _init() -> void:
	_parse(OS.get_cmdline_user_args())
	if opt.fixture == "real":
		_real()
		quit(0)
		return
	var cpu200: bool = opt.fixture == "cpu200"
	var minutes: int = opt.minutes
	if minutes <= 0:
		minutes = 20 if cpu200 else 60
	print("CITSIM seed=%d difficulty=%d minutes=%d fixture=%s" % [opt.seed, opt.difficulty, minutes, opt.fixture])
	var a := _run(minutes, cpu200, false)
	var fails: Array = []
	if String(a.ledger) != "":
		fails.append("ledger: " + String(a.ledger))
	if float(a.avg_ms) > AVG_MAX_MS:
		fails.append("avg_ms %.4f > %.2f" % [a.avg_ms, AVG_MAX_MS])
	if float(a.worst_ms) > WORST_MAX_MS:
		fails.append("worst_ms %.4f > %.2f" % [a.worst_ms, WORST_MAX_MS])
	if cpu200:
		# budget only: the ledger line is informative here
		if String(a.ledger) != "":
			fails.remove_at(0)
			print("CITSIM note ledger broke (not judged in cpu200): %s" % a.ledger)
	else:
		var b := _run(minutes, false, true)
		if String(b.hash) == String(a.hash) and String(b.ledger) == String(a.ledger):
			print("CITSIM replay match")
		else:
			print("CITSIM replay MISMATCH (%s vs %s)" % [String(a.hash).substr(0, 16), String(b.hash).substr(0, 16)])
			fails.append("replay mismatch")
		var homeless: Array = a.no_home
		if not homeless.is_empty():
			fails.append("households without their own home: %s" % str(homeless))
		if int(a.hungry) > 0:
			fails.append("%d hungry at the end" % int(a.hungry))
		if int(a.food) <= 0:
			fails.append("no food left (families + public)")
	if fails.is_empty():
		print("CITSIM result PASS")
	else:
		print("CITSIM result FAIL %s" % "; ".join(PackedStringArray(fails)))
	quit(0 if fails.is_empty() else 1)

func _parse(args: PackedStringArray) -> void:
	for s in args:
		var kv := s.trim_prefix("--").split("=", true, 1)
		var k := kv[0]
		var v := kv[1] if kv.size() > 1 else ""
		match k:
			"seed", "difficulty", "minutes", "cit", "top", "verify", "probe":
				opt[k] = int(v)
			"fixture":
				opt.fixture = v
			"seeds":
				opt.seeds = v
			"ascii":
				opt.ascii = true
			_:
				print("CITSIM unknown option %s" % s)

## One full run. quiet = the replay (no prints). Returns hash, ledger error, cpu numbers and end-state checks.
func _run(minutes: int, cpu200: bool, quiet: bool) -> Dictionary:
	var sd: int = opt.seed
	var diff: int = opt.difficulty
	var opts := {}
	if cpu200:
		opts = {"families": _cpu200_families(), "half": 64, "campfire": true}
	var host = HostStub.new(sd, diff, opts)
	var cit = Citizens.new()
	cit.setup(host, sd, diff)
	host.attach(cit)
	cit.form_landing(host.landing_groups())
	if cpu200:
		var nb := _cpu200_buildings(host, cit)
		print("CITSIM fixture households=%d people=%d buildings=%d" % [cit.household_ids().size(),
			host.cit_agent_ids().size(), nb])
	var ticks := minutes * TICKS_MIN
	var times := PackedInt64Array()
	times.resize(ticks)
	times.fill(0)
	var ledger := ""
	var ran := 0
	# CPU attribution (read outside the timed call): [ticks, sum us, worst us] for ticks that ran a review, a market
	# day step, a planner search, and the rest.
	var cat := PackedInt64Array()
	cat.resize(12)
	cat.fill(0)
	var tnote := PackedStringArray()      # lane cit-perf: what each tick did, for the worst-tick list
	tnote.resize(ticks)
	for t in ticks:
		host.step(t)
		var rv0: int = int(cit._stats.get("reviews", 0)) + int(cit._stats.get("event_reviews", 0))
		var mk0: int = int(cit._mk_state)
		var pl0: int = int(cit.planner.pending())
		var fc0: int = int(cit.planner.full_calls)
		var sp0: int = cit._siting.size()
		var t0 := Time.get_ticks_usec()
		cit.step(t)
		times[t] = Time.get_ticks_usec() - t0
		ran = t + 1
		var rv1: int = int(cit._stats.get("reviews", 0)) + int(cit._stats.get("event_reviews", 0))
		if not quiet:
			tnote[t] = "rv=%d full=%d mk=%d plan=%d siting=%d->%d cheap=%d" % [rv1 - rv0, int(cit.planner.full_calls) - fc0,
				mk0, pl0, sp0, cit._siting.size(), int(cit.planner.cheap_last)]
		var ci := 9
		if rv1 != rv0:
			ci = 0
		elif mk0 != 0:
			ci = 3
		elif pl0 > 0:
			ci = 6
		cat[ci] += 1
		cat[ci + 1] += times[t]
		cat[ci + 2] = maxi(cat[ci + 2], times[t])
		var e: String = cit.check_ledger()
		if e != "":
			ledger = "tick %d: %s" % [t, e]
			break
		if not quiet and not cpu200 and ran % (5 * TICKS_MIN) == 0:
			_status(host, cit, ran / TICKS_MIN)
	if ledger != "" and not quiet:
		print("CITSIM ledger BROKE %s" % ledger)
	# cpu
	var sum := 0
	var worst := 0
	for i in ran:
		sum += times[i]
		worst = maxi(worst, times[i])
	var sorted := times.slice(0, ran)
	sorted.sort()
	var p99: int = sorted[mini(ran - 1, ran * 99 / 100)] if ran > 0 else 0
	var avg_ms := float(sum) / float(maxi(1, ran)) / 1000.0
	var worst_ms := float(worst) / 1000.0
	var hash_text := JSON.stringify(cit.canonical()).sha256_text()
	# end state
	var rep: Dictionary = host.report()
	var food: int = cit.public_stock(Defs.Res.FOOD)
	var no_home: Array = []
	for hid in cit.household_ids():
		food += int(cit.held(hid, Defs.Res.FOOD))
		var card: Dictionary = cit.card(hid)
		var home: int = int(card.get("home", 0))
		var hb: Dictionary = host.cit_building(home) if home > 0 else {}
		if hb.is_empty() or not bool(hb.get("done", false)) or int(hb.get("own", -1)) != hid:
			no_home.append(hid)
	if not quiet:
		if not cpu200:
			print("CITSIM stats %s" % str(cit.stats()))
			for hid in cit.household_ids():
				var rs: Array = cit.reasons(hid)
				for j in range(maxi(0, rs.size() - 2), rs.size()):
					print("CITSIM reasons hid=%d: %s" % [hid, str(rs[j])])
			for line in cit.town_log(10):
				print("CITSIM log %s" % str(line))
			print("CITSIM shortage %s" % str(cit.shortage()))
			print("CITSIM report %s" % str(rep))
		print("CITSIM layout")
		var c: Vector2i = host.cit_center()
		print(host.ascii(c.x, c.y, 24))
		print("CITSIM cpu ticks=%d avg_ms=%.4f worst_ms=%.4f p99_ms=%.4f" % [ran, avg_ms, worst_ms, float(p99) / 1000.0])
		var names := ["review", "market", "planner", "other"]
		for k in 4:
			var n: int = cat[k * 3]
			print("CITSIM cpu %s ticks=%d avg_us=%d worst_us=%d share=%d%%" % [names[k], n, cat[k * 3 + 1] / maxi(1, n),
				cat[k * 3 + 2], cat[k * 3 + 1] * 100 / maxi(1, sum)])
		print("CITSIM hash %s" % hash_text)
		var order: Array = []
		for i in ran:
			order.append([times[i], i])
		order.sort_custom(func(a, b): return a[0] > b[0] or (a[0] == b[0] and a[1] < b[1]))
		for q in mini(int(opt.top), order.size()):
			print("CITSIM worst tick=%d us=%d %s" % [order[q][1], order[q][0], tnote[order[q][1]]])
		_breakdown(host, cit, ran)
	return {"hash": hash_text, "ledger": ledger, "avg_ms": avg_ms, "worst_ms": worst_ms, "hungry": int(rep.hungry_now),
		"food": food, "no_home": no_home}

## Post-run micro-benchmarks (after the hash and the end-state checks, so they cannot change the verdict): land.step,
## a whole home and farm search through planner.step, one review and one value snapshot per household.
func _breakdown(host, cit, from: int) -> void:
	var t := from
	var n := 3000
	var worst := 0
	var t0 := Time.get_ticks_usec()
	for i in n:
		var a := Time.get_ticks_usec()
		cit.land.step(t + i)
		worst = maxi(worst, Time.get_ticks_usec() - a)
	print("CITSIM bench land.step avg_us=%.1f worst_us=%d" % [float(Time.get_ticks_usec() - t0) / n, worst])
	t += n
	var ids: PackedInt32Array = cit.household_ids()
	if ids.is_empty():
		return
	var hid: int = ids[0]
	for kind in ["shelter", "farm"]:
		cit.planner.cancel(hid)
		cit.planner.request(hid, String(kind), host.cit_center(), t)
		var steps := 0
		var sum := 0
		worst = 0
		var res: Dictionary = {}
		while steps < 30000 and res.is_empty():
			var a2 := Time.get_ticks_usec()
			cit.planner.step(t)
			var d := Time.get_ticks_usec() - a2
			sum += d
			worst = maxi(worst, d)
			t += 1
			steps += 1
			res = cit.planner.result(hid)
		print("CITSIM bench planner %s steps=%d avg_us=%.1f worst_us=%d ok=%s" % [kind, steps, float(sum) / maxi(1, steps),
			worst, str(res.get("ok", "none"))])
	var sum2 := 0
	var worst2 := 0
	var sum3 := 0
	for h in ids:
		var a3 := Time.get_ticks_usec()
		cit.ch.value_snapshot(cit, h)
		sum3 += Time.get_ticks_usec() - a3
		a3 = Time.get_ticks_usec()
		cit._review(h, true)
		var d3 := Time.get_ticks_usec() - a3
		sum2 += d3
		worst2 = maxi(worst2, d3)
	print("CITSIM bench review households=%d avg_us=%d worst_us=%d snapshot_avg_us=%d" % [ids.size(), sum2 / ids.size(),
		worst2, sum3 / ids.size()])
	# lane cit-perf: the review's parts (after the verdict: _work_pass may move jobs), 20 rounds over the households
	var part := PackedInt64Array([0, 0, 0, 0, 0, 0])
	var rounds := 20
	for _r in rounds:
		for h in ids:
			var ch = cit.ch
			ch._c = cit
			var q0 := Time.get_ticks_usec()
			ch._snapshot(h)
			var q1 := Time.get_ticks_usec()
			ch._needs(-1)
			var q2 := Time.get_ticks_usec()
			ch._values()
			var q3 := Time.get_ticks_usec()
			ch._work_pass(t)
			var q4 := Time.get_ticks_usec()
			ch._c = null
			cit.gov.update_approval(cit, h)
			cit.gov.update_petition(cit, h)
			var q5 := Time.get_ticks_usec()
			cit._pair(h)
			cit._crew_trim(h)
			var q6 := Time.get_ticks_usec()
			part[0] += q1 - q0
			part[1] += q2 - q1
			part[2] += q3 - q2
			part[3] += q4 - q3
			part[4] += q5 - q4
			part[5] += q6 - q5
	var nn: int = rounds * ids.size()
	print("CITSIM bench review parts_us snapshot=%.1f needs=%.1f values=%.1f work_pass=%.1f gov=%.1f pair+crew=%.1f" % [
		float(part[0]) / nn, float(part[1]) / nn, float(part[2]) / nn, float(part[3]) / nn, float(part[4]) / nn,
		float(part[5]) / nn])

func _status(host, cit, minute: int) -> void:
	var rep: Dictionary = host.report()
	var jobs := [0, 0, 0, 0, 0]
	for aid in host.cit_agent_ids():
		var a: Dictionary = host.cit_agent(aid)
		var j: int = int(a.get("job", 0))
		if j >= 0 and j < jobs.size():
			jobs[j] = int(jobs[j]) + 1
	var fam_food := 0
	var hids: PackedInt32Array = cit.household_ids()
	for hid in hids:
		fam_food += int(cit.held(hid, Defs.Res.FOOD))
	print("CITSIM min=%d pop=%d homes=%d housed=%d homeless=%d hungry=%d food_public=%d food_families=%d sites=%d jobs=%d/%d/%d/%d/%d" % [
		minute, int(rep.pop), int(rep.homes), int(rep.housed), int(rep.homeless_now), int(rep.hungry_now),
		int(cit.public_stock(Defs.Res.FOOD)), fam_food, int(rep.sites), jobs[0], jobs[1], jobs[2], jobs[3], jobs[4]])
	if opt.ascii:
		var c: Vector2i = host.cit_center()
		print(host.ascii(c.x, c.y, 24))

## 60 families, 200 people: 25 x [2,1,0], 15 x [2,2,0], 15 x [2,1,1], 5 x [1,0,0], interleaved.
func _cpu200_families() -> Array:
	var out: Array = []
	var k := 0
	for i in 60:
		if i % 12 == 11:
			out.append([1, 0, 0])
			continue
		var m := k % 11
		k += 1
		if m < 5:
			out.append([2, 1, 0])
		elif m < 8:
			out.append([2, 2, 0])
		else:
			out.append([2, 1, 1])
	return out

## ~150 finished buildings round the centre: 5 public storages, one shelter per household (members moved in),
## then farms / foragers / woodcutters / quarries / sawmills owned by households in turn. Returns how many placed.
func _cpu200_buildings(host, cit) -> int:
	var c: Vector2i = host.cit_center()
	var placed := 0
	for i in 5:
		var p: Vector2i = host.free_spot("storage", c)
		if p.x >= 0 and host.place_done("storage", p.x, p.y, 0) > 0:
			placed += 1
	var hids: PackedInt32Array = cit.household_ids()
	var ids: PackedInt32Array = host.cit_agent_ids()
	for hid in hids:
		var p: Vector2i = host.free_spot("shelter", c)
		if p.x < 0:
			continue
		var bid: int = host.place_done("shelter", p.x, p.y, hid)
		if bid <= 0:
			continue
		placed += 1
		for aid in ids:
			var a: Dictionary = host.cit_agent(aid)
			if int(a.get("hh", 0)) == hid:
				host.cit_set_home(aid, bid)
	var kinds := ["farm", "farm", "forager", "woodcutter", "quarry", "sawmill", "farm"]
	for k in 85:
		if hids.is_empty():
			break
		var kind: String = kinds[k % kinds.size()]
		var p: Vector2i = host.free_spot(kind, c)
		if p.x < 0:
			continue
		if host.place_done(kind, p.x, p.y, hids[k % hids.size()]) > 0:
			placed += 1
	return placed

# --- real Sim profile (lane cit-perf) ------------------------------------------------------------------------------

const PCOLS := ["step", "cmds", "cre_ref", "hero", "clock", "creat", "col+cit", "rest", "cit", "think", "place", "col",
	"c_1s", "c_s3", "c_agents", "paths", "path_us", "orc_us", "th_room", "th_reach", "th_cands", "full", "f_encl",
	"f_cut", "f_gath", "f_field", "f_colpe", "land", "a_think", "a_worker", "n_worker", "a_idle", "n_idle", "a_carry",
	"a_arrive", "a_work", "a_go", "a_move", "a_child", "a_orders", "n_carry"]
const Pathfind = preload("res://sim/pathfind.gd")
const ColonyScript = preload("res://sim/colony.gd")

func _seed_list(v: String) -> Array:
	var out: Array = []
	for part in v.split(","):
		if part.contains("-"):
			var ab := part.split("-")
			for k in range(int(ab[0]), int(ab[1]) + 1):
				out.append(k)
		elif part != "":
			out.append(int(part))
	return out

## Per tick: [step total, Sim.prof 0..6, cit.step, think, cit_place, colony.step alone (= prof 5 - cit.step)] in usec,
## plus what the citizens did that tick (reviews, planner full checks, market state, sites placed, think calls).
func _real() -> void:
	var minutes: int = opt.minutes if opt.minutes > 0 else 30
	var on: bool = int(opt.cit) == 1
	var verify: bool = int(opt.verify) == 1      # Colony.reach_verify: every kept memo / patched list re-checked (slow)
	ColonyScript.reach_verify = verify
	var vf0: int = ColonyScript.reach_stats[3]
	SimScript.prof_on = not verify
	ColonyScript.prof_on = not verify
	HostColony.prof_on = not verify
	HostColony.probe_on = not verify and int(opt.probe) == 1
	HostColony.prof_clock = Callable(Time, "get_ticks_usec")
	for sd in _seed_list(String(opt.seeds)):
		SimScript.citizens_new_worlds = on
		var s = SimScript.new()
		s.new_game(int(sd))
		SimScript.citizens_new_worlds = false
		s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
		var end: int = minutes * TICKS_MIN
		var nc: int = PCOLS.size()
		var rows := PackedInt64Array()
		rows.resize(end * nc)
		rows.fill(0)
		var notes := PackedStringArray()
		notes.resize(end)
		var i := 0
		while s.tick < end and i < end:
			var cit = s.colony.cit
			var rv0 := 0
			var fc0 := 0
			var mk0 := 0
			var pl0 := 0
			var sp0 := 0
			if cit != null:
				rv0 = int(cit._stats.get("reviews", 0)) + int(cit._stats.get("event_reviews", 0))
				fc0 = int(cit.planner.full_calls)
				mk0 = int(cit._mk_state)
				pl0 = int(cit.planner.pending())
				sp0 = cit._siting.size()
			HostColony.prof.fill(0)
			ColonyScript.prof2.fill(0)
			var pc0: int = Pathfind.calls
			var pu0: int = Pathfind.usec_total
			var po0: int = Pathfind.oracle_usec
			var t0 := Time.get_ticks_usec()
			s.step()
			var dt := Time.get_ticks_usec() - t0
			var o := i * nc
			rows[o] = dt
			for k in 7:
				rows[o + 1 + k] = SimScript.prof[k]
			rows[o + 8] = HostColony.prof[0]
			rows[o + 9] = HostColony.prof[1]
			rows[o + 10] = HostColony.prof[2]
			rows[o + 11] = SimScript.prof[5] - HostColony.prof[0]
			rows[o + 12] = ColonyScript.prof[0]
			rows[o + 13] = ColonyScript.prof[1]
			rows[o + 14] = ColonyScript.prof[2]
			rows[o + 15] = Pathfind.calls - pc0
			rows[o + 16] = Pathfind.usec_total - pu0
			rows[o + 17] = Pathfind.oracle_usec - po0
			for k in 9:
				rows[o + 18 + k] = HostColony.prof[5 + k]
			rows[o + 27] = HostColony.prof[3]
			for k in 13:
				rows[o + 28 + k] = ColonyScript.prof2[k]
			cit = s.colony.cit
			if cit != null:
				var rv1: int = int(cit._stats.get("reviews", 0)) + int(cit._stats.get("event_reviews", 0))
				notes[i] = "rv=%d full=%d mk=%d plan=%d siting=%d think=%d land=%d" % [rv1 - rv0,
					int(cit.planner.full_calls) - fc0, mk0, pl0, sp0, HostColony.prof[4], HostColony.prof[3]]
			i += 1
		print("CITPROF seed=%d cit=%d ticks=%d hash=%s pop=%d" % [int(sd), 1 if on else 0, i, str(s.state_hash()),
			s.colony.agents.size()])
		if verify:
			print("CITPROF seed=%d verify_fails=%d" % [int(sd), ColonyScript.reach_stats[3] - vf0])
			continue
		for k in nc:
			var col := PackedInt64Array()
			col.resize(i)
			var sum := 0
			for j in i:
				col[j] = rows[j * nc + k]
				sum += col[j]
			col.sort()
			print("CITPROF seed=%d col=%-7s mean_us=%.1f p99_us=%d p999_us=%d worst_us=%d" % [int(sd), PCOLS[k],
				float(sum) / maxi(1, i), col[mini(i - 1, i * 99 / 100)], col[mini(i - 1, i * 999 / 1000)], col[i - 1]])
		for by in [0, 6, 8, 11]:          # step, col+cit, cit, col (column index)
			var order: Array = []
			for j in i:
				order.append([rows[j * nc + by], j])
			order.sort_custom(func(a, b): return a[0] > b[0] or (a[0] == b[0] and a[1] < b[1]))
			for q in mini(int(opt.top), order.size()):
				var j: int = order[q][1]
				var parts := PackedStringArray()
				for k in nc:
					if rows[j * nc + k] != 0:
						parts.append("%s=%d" % [PCOLS[k], rows[j * nc + k]])
				print("CITPROF seed=%d top_%s tick=%d %s %s" % [int(sd), PCOLS[by], j + 1, " ".join(parts), notes[j]])
	HostColony.prof_on = false
	HostColony.probe_on = false
	ColonyScript.prof_on = false
	ColonyScript.reach_verify = false
	SimScript.prof_on = false
