extends SceneTree
## v0.2.1 jobs (lane v021-J6): a headless jobs-on (or off) citizens world run for N game days, one line a day.
##   godot --headless --path . -s tools/cit_jobs_measure.gd -- --seed=7 [--days=60] [--jobs=1] [--diff=1] [--time=1]
##        [--check=1] [--save-day=30 --save-to=user://j.json] [--load=user://j.json] [--expect-hires]
## Each day (DAY_TICKS steps) prints
##   CITJOBS DAY d=.. people working hired studying looking kids posts hires+ openings+ fired+ school=used/cap
##     uni=used/cap clinics saves save_pct listed sale rent rented sold let evicted spec era cm_ms(mean/p99/max)
##     hash=<state_hash>
## and, with --check=1, CITJOBS INV d=.. ok | CITJOBS INV d=.. FAIL <name>: <detail> (tools/qa/cit_jobs_check.gd).
## Ends with one greppable line:
##   CITJOBS SUMMARY seed= jobs= days= people= ... hires= cm_mean_ms= cm_p99_ms= cm_worst_ms= inv_fail= hash= verdict=
## cm = citizens + market (+ the hires' staff pass): HostColony.prof[0], usec a tick, budget 0.10 ms mean / 0.40 ms
## worst. --expect-hires makes 0 hires over the run a FAIL (organic hiring is still 0 until v021-jobsbal lands).
## --save-day writes the JSON save at the end of that day; --load continues a saved world (day numbers continue).
## --worst=N (default 10, 0 = off; lane v021-citperf) also prints the N worst citizens + market ticks, one line each:
##   CITJOBS WORST rank= day= tod=<tick of day> cm_ms= dom=<biggest part> <part>=usec ... reviews= mk=<market state
##   before> jroll= sroll=<jobs / schools day roll ran> hh=<households> plan=<planner slots usec>
## and CITJOBS OVER n=<ticks over 0.40 ms> dom=<part:count,...; a review part as review.s<its biggest cit.prof slot>> tod=<tick of day:count,... top 12> (recurrence).
## sub = cit.prof 11..24 (review: pair+grant+crew trim, jobs.credit, ch.review, gov; ch.review: snapshot, housing,
## work pass, project pick, owner review; work pass: jobs.seek, notes, set_job; 23 phased project work pass,
## 24 phased snapshot + needs + values).
## Parts: cit.prof deltas (pay, clock review, event reviews, planner, siting, land, market = slot 6 - jobs - schools,
## jobs, schools, staff = the host's _staff_step) and other = cm - those (landing, firm sync, call glue).
## Runs unchanged on a tree without jobs (the d6920264 jobs-off control): everything jobs-only is read dynamically.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const CHECK_PATH := "res://tools/qa/cit_jobs_check.gd"
const HostColony = preload("res://sim/citizens/host_colony.gd")   # prof_on / prof / prof_clock exist on both trees
const BUDGET_MEAN_MS := 0.10
const BUDGET_WORST_MS := 0.40
const JOB_NONE := 0
const JOB_STUDY := 7

var HC = null           # HostColony as a plain object: jobs_new_worlds is read / set dynamically (absent at d6920264)
var Check = null

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def

func _flag(name: String) -> bool:
	for a in OS.get_cmdline_user_args():
		if a == "--" + name or a == "--%s=1" % name:
			return true
	return false

func _new_world(sd: int, jobs: bool, diff: int):
	var was_c: bool = Sim.citizens_new_worlds
	var has_j: bool = HC.get("jobs_new_worlds") != null
	var was_j: bool = HC.get("jobs_new_worlds") == true
	Sim.citizens_new_worlds = true
	if has_j:
		HC.set("jobs_new_worlds", jobs)
	elif jobs:
		push_error("CITJOBS: this tree has no jobs setting (HostColony.jobs_new_worlds); --jobs=1 is impossible")
		quit(2)
		return null
	var s = Sim.new()
	s.new_game(sd)
	Sim.citizens_new_worlds = was_c
	if has_j:
		HC.set("jobs_new_worlds", was_j)
	s.enqueue({"type": "difficulty", "tick": 0, "value": diff})
	return s

func _stat(cit, k: String) -> int:
	return int(cit.stats().get(k, 0)) if cit != null else 0

## [used, cap] summed over the rows of kind k (Schools.K: 0 school, 1 university).
func _seats(sc, k: int) -> PackedInt32Array:
	var out := PackedInt32Array([0, 0])
	if sc == null:
		return out
	for i in sc.bids.size():
		if int(sc.bk[i]) == k:
			out[0] += int(sc.used[i])
			out[1] += int(sc._cap(i))
	return out

func _clinics(sc) -> int:
	if sc == null:
		return 0
	var n := 0
	for i in sc.bids.size():
		if int(sc.bk[i]) == 2 and int(sc.staff[i]) > 0:
			n += 1
	return n

func _p99(v: PackedInt32Array) -> int:
	if v.is_empty():
		return 0
	var w := v.duplicate()
	w.sort()
	return w[mini(w.size() - 1, (w.size() * 99) / 100)]

func _ms(us: float) -> String:
	return "%.4f" % (us / 1000.0)

## v021-offctl probe (CITJOBS_PARTS=1 only): "name=hash ..." for state_array() elements (sa<i>), every to_dict() key
## (d.<key>, sorted full-precision JSON) and the army dict's keys (a.<key>) when a battle is on.
func _offctl_parts(s) -> String:
	var bits: PackedStringArray = []
	var sa: Array = s.state_array()
	for i in sa.size():
		bits.append("sa%d=%d" % [i, hash(sa[i])])
	var d: Dictionary = s.to_dict()
	var keys := d.keys()
	keys.sort()
	for k in keys:
		bits.append("d.%s=%d" % [k, hash(JSON.stringify(d[k], "", true, true))])
	if d.get("army") is Dictionary:
		var ad: Dictionary = d["army"]
		var ak := ad.keys()
		ak.sort()
		for k in ak:
			bits.append("a.%s=%d" % [k, hash(JSON.stringify(ad[k], "", true, true))])
	return " ".join(bits)

const PART_NAMES := ["pay", "review", "evrev", "planner", "siting", "land", "market", "jobs", "schools", "staff", "other"]

## Per-tick parts (usec) from cit.prof before / after one step and the tick's cm total.
func _parts(p0: PackedInt64Array, p1: PackedInt64Array, cm: int) -> PackedInt64Array:
	var d := PackedInt64Array()
	d.resize(PART_NAMES.size())
	var n: int = mini(p0.size(), p1.size())
	var g := func(k: int) -> int: return int(p1[k]) - int(p0[k]) if k < n else 0
	for k in 6:
		d[k] = g.call(k)
	var j: int = g.call(9)
	var sc: int = g.call(10)
	d[6] = g.call(6) - j - sc
	d[7] = j
	d[8] = sc
	d[9] = g.call(8)
	var sum := 0
	for k in 10:
		sum += d[k]
	d[10] = cm - sum
	return d

func _dom(d: PackedInt64Array) -> int:
	var b := 0
	for k in d.size():
		if d[k] > d[b]:
			b = k
	return b

func _initialize() -> void:
	HC = HostColony
	Check = load(CHECK_PATH)
	var sd := _arg("seed", "7").to_int()
	var days := _arg("days", "60").to_int()
	var jobs := _arg("jobs", "1").to_int() != 0
	var diff := _arg("diff", str(int(Defs.Difficulty.CHILL))).to_int()
	var timing := _arg("time", "1").to_int() != 0
	var checking := _arg("check", "1").to_int() != 0
	var save_day := _arg("save-day", "0").to_int()
	var save_to := _arg("save-to", "")
	var load_from := _arg("load", "")
	var expect_hires := _flag("expect-hires")
	var worst_n := _arg("worst", "10").to_int()
	var t_start := Time.get_ticks_msec()

	var s = null
	if load_from != "":
		var txt := FileAccess.get_file_as_string(load_from)
		var d = JSON.parse_string(txt)
		if typeof(d) != TYPE_DICTIONARY:
			print("CITJOBS SUMMARY seed=%d verdict=FAIL load=%s unreadable" % [sd, load_from])
			quit(1)
			return
		s = Sim.new()
		s.from_dict(d)
	else:
		s = _new_world(sd, jobs, diff)
		if s == null:
			return
	var day0: int = int(s.tick) / Defs.DAY_TICKS
	var c = s.colony
	print("CITJOBS START seed=%d jobs=%d diff=%d days=%d from_day=%d load=%s save_day=%d hash=%d" % [sd, int(jobs), diff,
		days, day0, load_from, save_day, s.state_hash()])

	if timing:
		HostColony.prof_on = true
		HostColony.prof_clock = Time.get_ticks_usec
	var all := PackedInt32Array()          # citizens + market usec, every tick
	var step_sum := 0
	var cm_sum := 0
	var cm_worst := 0
	var inv_fail := 0
	var inv_days := 0
	var fail_names := {}
	var prev := {"hires": 0, "openings": 0, "fired": 0, "graduates": 0, "clinic_saves": 0}
	if c.cit != null:
		for k in prev:
			prev[k] = _stat(c.cit, k)
	var hires_run := 0
	var openings_run := 0
	var era_day := {}
	var last := ""
	var worst: Array = []          # dictionaries, cm descending, at most worst_n
	var over_n := 0
	var over_dom := {}
	var over_tod := {}
	for day in range(day0 + 1, days + 1):
		var day_cm := PackedInt32Array()
		day_cm.resize(Defs.DAY_TICKS)
		for i in Defs.DAY_TICKS:
			if timing:
				HostColony.prof[0] = 0
				var wc = s.colony.cit if worst_n > 0 else null
				var p0: PackedInt64Array = wc.prof.duplicate() if wc != null else PackedInt64Array()
				var pl0: PackedInt64Array = wc.planner.prof.duplicate() if wc != null else PackedInt64Array()
				var tod: int = int(s.tick) % Defs.DAY_TICKS
				var mk0: int = int(wc.get("_mk_state")) if wc != null else 0
				var wj = wc.get("jobs") if wc != null else null
				var ws = wc.get("schools") if wc != null else null
				var jd0: int = int(wj.last_day) if wj != null else 0
				var sd0: int = int(ws.last_day) if ws != null else 0
				var t0 := Time.get_ticks_usec()
				s.step()
				step_sum += Time.get_ticks_usec() - t0
				var cm: int = int(HostColony.prof[0])
				day_cm[i] = cm
				cm_sum += cm
				cm_worst = maxi(cm_worst, cm)
				if wc != null and s.colony.cit == wc:
					var big: bool = cm > int(BUDGET_WORST_MS * 1000.0)
					if big or worst.size() < worst_n or cm > int(worst[worst.size() - 1]["cm"]):
						var d := _parts(p0, wc.prof, cm)
						var dk: int = _dom(d)
						if big:
							over_n += 1
							var ok_name: String = PART_NAMES[dk]
							if dk == 1 or dk == 2:          # a review tick: name its biggest cit.prof sub-slot (11..)
								var sk := -1
								var sv := -1
								for k in range(11, mini(p0.size(), wc.prof.size())):
									var dv: int = int(wc.prof[k]) - int(p0[k])
									if dv > sv:
										sv = dv
										sk = k
								if sk >= 0:
									ok_name = "%s.s%d" % [ok_name, sk]
							over_dom[ok_name] = int(over_dom.get(ok_name, 0)) + 1
							over_tod[tod] = int(over_tod.get(tod, 0)) + 1
						if worst.size() < worst_n or cm > int(worst[worst.size() - 1]["cm"]):
							var pl := PackedStringArray()
							for k in mini(pl0.size(), wc.planner.prof.size()):
								pl.append(str(int(wc.planner.prof[k]) - int(pl0[k])))
							var sub := PackedStringArray()      # cit.prof 11..22: review / ch.review / work pass parts
							for k in range(11, mini(p0.size(), wc.prof.size())):
								sub.append(str(int(wc.prof[k]) - int(p0[k])))
							var parts := PackedStringArray()
							for k in d.size():
								parts.append("%s=%d" % [PART_NAMES[k], int(d[k])])
							worst.append({"cm": cm, "line": ("day=%d tod=%d cm_ms=%s dom=%s %s reviews=%d mk=%d jroll=%d sroll=%d hh=%d plan=%s sub=%s") % [
								day, tod, _ms(cm), PART_NAMES[dk], " ".join(parts),
								int(wc.prof[7]) - int(p0[7]) if p0.size() > 7 else 0, mk0,
								int(wj != null and int(wj.last_day) != jd0), int(ws != null and int(ws.last_day) != sd0),
								int(wc.hh.count()), ",".join(pl), ",".join(sub) if not sub.is_empty() else "-"]})
							worst.sort_custom(func(a, b): return int(a["cm"]) > int(b["cm"]))
							if worst.size() > worst_n:
								worst.resize(worst_n)
			else:
				s.step()
		if timing:
			all.append_array(day_cm)
		c = s.colony
		var cit = c.cit
		var people: int = c.agents.size()
		var working := 0
		var looking := 0
		var kids := 0
		for a in c.agents:
			var ls: int = int(a.get("ls", 0))
			var job: int = int(a.get("job", 0))
			if ls == 1:
				kids += 1
			elif ls == 0:
				if job == JOB_NONE:
					looking += 1
				elif job != JOB_STUDY:
					working += 1
		var jb = cit.get("jobs") if cit != null else null
		var sc = cit.get("schools") if cit != null else null
		var hired := 0
		var posts := 0
		if jb != null:
			for aid in range(1, int(jb.na)):
				if int(jb.emp[aid]) > 0:
					hired += 1
			posts = jb.op_bid.size()
		var studying := 0
		if sc != null:
			for n in sc.enrolled_counts():
				studying += int(n)
		var cur := {}
		for k in prev:
			cur[k] = _stat(cit, k)
		var d_hires: int = int(cur["hires"]) - int(prev["hires"])
		var d_open: int = int(cur["openings"]) - int(prev["openings"])
		hires_run += d_hires
		openings_run += d_open
		var sch := _seats(sc, 0)
		var uni := _seats(sc, 1)
		var hs = cit.hh.get("housing") if cit != null else null
		var houses := 0
		var listed := 0
		var sale := 0
		var rent := 0
		var rented := 0
		var sold := 0
		var lets := 0
		var evicted := 0
		var spec := 0
		if hs != null:
			for b in hs.houses():
				houses += 1
				var fs: bool = hs.for_sale(b)
				var fr: bool = hs.for_rent(b)
				if fs:
					sale += 1
				if fr:
					rent += 1
				if fs or fr:
					listed += 1
				if int(hs.tenant_of(b)) != 0:
					rented += 1
			sold = int(hs.n_sold)
			lets = int(hs.n_let)
			evicted = int(hs.n_evicted)
			spec = int(hs.n_spec)
		var era: int = int(c.tech.era()) if c.get("tech") != null else 0
		if not era_day.has(era):
			era_day[era] = day
		var dmean := 0.0
		var dworst := 0
		var dp99 := 0
		if timing:
			var dsum := 0
			for v in day_cm:
				dsum += v
				dworst = maxi(dworst, v)
			dmean = float(dsum) / float(Defs.DAY_TICKS)
			dp99 = _p99(day_cm)
		var h: int = s.state_hash()
		last = ("people=%d working=%d hired=%d studying=%d looking=%d kids=%d posts=%d hires+=%d openings+=%d fired+=%d grads+=%d school=%d/%d uni=%d/%d clinics=%d saves+=%d save_pct=%d houses=%d listed=%d sale=%d rent=%d rented=%d sold=%d let=%d evicted=%d spec=%d era=%d") % [
			people, working, hired, studying, looking, kids, posts, d_hires, d_open, int(cur["fired"]) - int(prev["fired"]),
			int(cur["graduates"]) - int(prev["graduates"]), sch[0], sch[1], uni[0], uni[1], _clinics(sc),
			int(cur["clinic_saves"]) - int(prev["clinic_saves"]), int(sc.clinic_save_pct()) if sc != null else 0,
			houses, listed, sale, rent, rented, sold, lets, evicted, spec, era]
		print("CITJOBS DAY d=%d %s cm_ms=%s/%s/%s hash=%d" % [day, last, _ms(dmean), _ms(dp99), _ms(dworst), h])
		if OS.get_environment("CITJOBS_PARTS") == "1":   # v021-offctl probe: per-part hashes (tools/qa/offctl_bisect.sh)
			print("CITJOBS PARTS d=%d %s" % [day, _offctl_parts(s)])
		prev = cur
		if checking:
			var fails: PackedStringArray = Check.check(s)
			inv_days += 1
			if fails.is_empty():
				print("CITJOBS INV d=%d ok" % day)
			else:
				inv_fail += 1
				for line in fails:
					print("CITJOBS INV d=%d FAIL %s" % [day, line])
				for n in Check.names_of(fails):
					fail_names[n] = int(fail_names.get(n, 0)) + 1
		if save_day > 0 and day == save_day and save_to != "":
			var f := FileAccess.open(save_to, FileAccess.WRITE)
			f.store_string(JSON.stringify(s.to_dict()))
			f.close()
			print("CITJOBS SAVED d=%d to=%s hash=%d" % [day, save_to, h])
	if timing:
		HostColony.prof_on = false
		HostColony.prof_clock = Callable()
		if c.cit != null:
			c.cit.prof_clock = Callable()
	for r in worst.size():
		print("CITJOBS WORST rank=%d %s" % [r + 1, worst[r]["line"]])
	if worst_n > 0 and timing and s.colony.cit != null:
		var tot := PackedStringArray()
		for v in s.colony.cit.prof:
			tot.append(str(int(v)))
		var ptot := PackedStringArray()
		for v in s.colony.cit.planner.prof:
			ptot.append(str(int(v)))
		print("CITJOBS PROF cit.prof=%s planner.prof=%s" % [",".join(tot), ",".join(ptot)])
	if worst_n > 0 and timing:
		var dl := PackedStringArray()
		for k in over_dom:
			dl.append("%s:%d" % [k, int(over_dom[k])])
		var tk: Array = over_tod.keys()
		tk.sort_custom(func(a, b): return int(over_tod[a]) > int(over_tod[b]) or (int(over_tod[a]) == int(over_tod[b]) and int(a) < int(b)))
		var tl := PackedStringArray()
		for k in tk.slice(0, 12):
			tl.append("%d:%d" % [int(k), int(over_tod[k])])
		print("CITJOBS OVER n=%d dom=%s tod=%s" % [over_n, ",".join(dl) if not dl.is_empty() else "-",
			",".join(tl) if not tl.is_empty() else "-"])
	var ticks: int = all.size()
	var cm_mean: float = float(cm_sum) / float(maxi(1, ticks))
	var cm_p99: int = _p99(all)
	var verdict := "OK"
	var why := PackedStringArray()
	if inv_fail > 0:
		why.append("inv_fail")
	if expect_hires and hires_run <= 0:
		why.append("no_hires")
	if not why.is_empty():
		verdict = "FAIL(%s)" % ",".join(why)
	var eras := PackedStringArray()
	for e in era_day:
		eras.append("%d@%d" % [int(e), int(era_day[e])])
	var fnames := PackedStringArray()
	for n in fail_names:
		fnames.append("%s:%d" % [n, int(fail_names[n])])
	print(("CITJOBS SUMMARY seed=%d jobs=%d days=%d from_day=%d %s hires=%d openings=%d era_days=%s cm_mean_ms=%s cm_p99_ms=%s cm_worst_ms=%s step_mean_ms=%s budget_mean=%.2f budget_worst=%.2f over_budget=%s inv_days=%d inv_fail=%d inv_names=%s expect_hires=%d wall_s=%d hash=%d verdict=%s") % [
		sd, int(jobs), days, day0, last, hires_run, openings_run, ",".join(eras), _ms(cm_mean), _ms(cm_p99), _ms(cm_worst),
		_ms(float(step_sum) / float(maxi(1, ticks))), BUDGET_MEAN_MS, BUDGET_WORST_MS,
		"yes" if timing and (cm_mean / 1000.0 > BUDGET_MEAN_MS or cm_worst / 1000.0 > BUDGET_WORST_MS) else "no",
		inv_days, inv_fail, ",".join(fnames) if not fnames.is_empty() else "-", int(expect_hires),
		(Time.get_ticks_msec() - t_start) / 1000, s.state_hash(), verdict])
	quit(0 if verdict == "OK" else 1)
