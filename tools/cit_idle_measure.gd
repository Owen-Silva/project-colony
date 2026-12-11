extends SceneTree
## Lane cit-idle measure (2026-12-10): "half the population is just idle". One citizens-ON world played by the
## stage 3 brain (tests/test_stage3_pacing.gd S3Player, as tools/cit_herd_measure.gd) for --min game minutes, printing
## CITIDLE lines. READ-ONLY on the sim (agents, buildings, orders.idle_count, cit crew / short_days), so the same file
## runs unchanged on a base tree and a lane tree (tools/qa/cloud_cit_idle.sh copies it in). CPU-heavy: cloud only.
##   godot --headless --path . -s tools/cit_idle_measure.gd -- --seed=7 [--diff=1] [--min=360] [--crew=player|default]
## --crew=player: the brain manages the works crew as in the pacing test (raises places and pay). --crew=default:
## the brain never touches the crew (the slots stay at the new world's start), like a player who never opens the
## Government screen. Everything else the brain does (public buildings, research, orders) is the same.
##
## Every half game minute (7 of 10 samples a day are daytime), each able adult (Families.can_work, in a household):
##   night       sim day_time >= NIGHT_START: "asleep" (whatever their job)
##   biz         job BUILDING at a family building          site     job SITE (their family's project)
##   commons     job COMMONS (by hand for the family)        bounty   job BOUNTY
##   crew_at     job CREW at a public building (b != 0)      crew_free job CREW, no building
##   haul        job NONE carrying or hauling                 rest     job NONE, anything else (wander / waiting)
##   other       anything else
## hud = what the v0.1.9 HUD "(N idle)" shows (orders.idle_count). still = a daytime adult standing: no task, a wait,
## or a wander (what Owen sees on screen), any job. Each daytime rest / still adult gets one reason code (see _why).
## pub_open = places at finished public buildings that could work (Automation._can_work) and have no worker.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Families = preload("res://sim/families.gd")
const Automation = preload("res://sim/automation.gd")
const Host = preload("res://sim/citizens/host_colony.gd")
const S3 = preload("res://tests/test_stage3_pacing.gd")
const TPM := 1800
const STEP := 900
const STARVE_HUN := 5
const BUCKETS := ["asleep", "biz", "site", "commons", "bounty", "crew_at", "crew_free", "haul", "rest", "other"]
const BUSY_K := {"gather": 1, "farm": 1, "mill": 1, "craft": 1, "build": 1, "tend": 1, "herd": 1, "douse": 1,
	"area": 1, "free": 1}

class IdlePlayer extends S3.S3Player:
	var crew_auto := true

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	func _cit_crew() -> void:
		if crew_auto:
			super._cit_crew()

var p
var c

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var sd := _arg("seed", "7").to_int()
	var def_diff := {1: Defs.Difficulty.PEACEFUL, 7: Defs.Difficulty.CHILL, 11: Defs.Difficulty.HARD}
	var diff := _arg("diff", str(int(def_diff.get(sd, Defs.Difficulty.CHILL)))).to_int()
	var minutes := _arg("min", "360").to_int()
	var crew_mode := _arg("crew", "player")
	var t0 := Time.get_ticks_msec()
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	p = IdlePlayer.new(sd, diff)
	Sim.citizens_new_worlds = was
	p.crew_auto = crew_mode != "default"
	c = p.s.colony
	var mode := _arg("mode", "65535").to_int()
	if c.cit != null and "idle_mode" in c.cit:
		c.cit.idle_mode = mode
	var tag := "seed=%d diff=%d crew=%s" % [sd, diff, crew_mode]
	if mode != 15:
		tag += " mode=%d" % mode
	if c.cit == null:
		print("CITIDLE %s ERROR citizens are off in this world" % tag)
		quit(1)
		return
	var bsum := {}          # bucket -> sum over daytime samples (asleep: over night samples)
	var bmax := {}
	for k in BUCKETS:
		bsum[k] = 0
		bmax[k] = 0
	var why_sum := {}       # reason -> sum over daytime samples
	var still_job := {}     # bucket -> daytime "still" sum
	var nd := 0             # daytime samples
	var nn := 0             # night samples
	var adults_d := 0
	var hud_d := 0
	var hud_max := 0
	var hud_n := 0
	var hud_nmax := 0
	var rest_d := 0
	var rest_max := 0
	var rest_n := 0
	var work_d := 0         # round 3: daytime adults moving to or acting on a real job or tile (_working), both sides alike
	var work_max := 0
	var nojob_d := 0        # round 3: daytime adults with job NONE (the old no-job count, as a daytime mean)
	var still_d := 0
	var still_max := 0
	var pub_open_d := 0
	var pub_open_max := 0
	var pub_places_d := 0
	var slots_d := 0
	var hired_d := 0
	var hungry_sum := 0
	var hungry_max := 0
	var starve_sum := 0
	var starve_max := 0
	var ns := 0
	var first_tech := -1
	var first_tech_id := ""
	var samples := minutes * TPM / STEP
	# per-hour daytime rest and still means (6 hours of 360 min)
	var hour_rest := {}
	var hour_still := {}
	var hour_hud := {}
	var hour_nd := {}
	for i in samples:
		p.run(STEP, "")
		ns += 1
		_deaths_scan((i + 1) * STEP / TPM)
		if (i + 1) * STEP % (TPM * 30) == 0 and c.cit != null:
			_series(tag, (i + 1) * STEP / TPM)
		var night: bool = int(p.s.day_time) >= Defs.NIGHT_START
		var hu := 0
		var st := 0
		for a in c.agents:
			var h := int(a.get("hun", 0))
			hu += int(h > 0)
			st += int(h >= STARVE_HUN)
		hungry_sum += hu
		hungry_max = maxi(hungry_max, hu)
		starve_sum += st
		starve_max = maxi(starve_max, st)
		var hud: int = int(c.orders.idle_count(c)) if c.orders != null else int(c.idle_count())
		if first_tech < 0 and not c.tech.done.is_empty():
			first_tech = (i + 1) * STEP / TPM
			first_tech_id = str(c.tech.done.keys()[0])
		if night:
			nn += 1
			hud_n += hud
			hud_nmax = maxi(hud_nmax, hud)
			var asl := 0
			for a in c.agents:
				if int(a.get("hh", 0)) != 0 and Families.can_work(a):
					asl += 1
			bsum["asleep"] += asl
			bmax["asleep"] = maxi(bmax["asleep"], asl)
			var rn := 0
			for a in c.agents:
				if int(a.get("hh", 0)) != 0 and Families.can_work(a) and int(a.get("job", 0)) == DC.Job.NONE:
					rn += 1
			rest_n += rn
			continue
		nd += 1
		var hr := i * STEP / TPM / 60
		hour_nd[hr] = int(hour_nd.get(hr, 0)) + 1
		hud_d += hud
		hud_max = maxi(hud_max, hud)
		hour_hud[hr] = int(hour_hud.get(hr, 0)) + hud
		# the town this sample: open public places, families with a finished business
		var pub_open := 0
		var pub_places := 0
		for b in c.buildings:
			if not b.done or int(b.get("own", 0)) != 0:
				continue
			var cap := int(Defs.bdef(b.kind).get("cap", 0))
			if cap <= 0:
				continue
			pub_places += cap
			if int(b.workers) < cap and Automation._can_work(c, b):
				pub_open += cap - int(b.workers)
		pub_open_d += pub_open
		pub_open_max = maxi(pub_open_max, pub_open)
		pub_places_d += pub_places
		var biz := {}
		for b in c.buildings:
			var o := int(b.get("own", 0))
			if o != 0 and b.done and DC.UNITS_DAY.has(String(b.kind)) and not DC.is_home(String(b.kind)):
				biz[o] = true
		var ct = c.cit
		var slots := int(ct.gov.crew_slots)
		var hired: int = ct.crew_ids().size()
		slots_d += slots
		hired_d += hired
		var pf := 0
		for r in Defs.FOOD_EAT_ORDER:
			pf += int(ct.pub[r])
		var cnt := {}
		for k in BUCKETS:
			cnt[k] = 0
		var still := 0
		var rest := 0
		var ad := 0
		var wk := 0
		for a in c.agents:
			if int(a.get("hh", 0)) == 0 or not Families.can_work(a):
				continue
			ad += 1
			var bk := _bucket(a)
			cnt[bk] += 1
			wk += int(_working(a))
			nojob_d += int(int(a.get("job", 0)) == DC.Job.NONE)
			var k: String = String(a.task.get("k", ""))
			var is_still: bool = int(a.carry) < 0 and (k == "" or k == "wander")
			if bk == "rest":
				rest += 1
			if is_still:
				still += 1
				still_job[bk] = int(still_job.get(bk, 0)) + 1
			if bk == "rest" or is_still:
				var w := _why(a, bk, biz, slots, hired, pub_open, pf)
				why_sum[w] = int(why_sum.get(w, 0)) + 1
		adults_d += ad
		work_d += wk
		work_max = maxi(work_max, wk)
		for k in BUCKETS:
			bsum[k] += int(cnt[k])
			bmax[k] = maxi(int(bmax[k]), int(cnt[k]))
		rest_d += rest
		rest_max = maxi(rest_max, rest)
		still_d += still
		still_max = maxi(still_max, still)
		hour_rest[hr] = int(hour_rest.get(hr, 0)) + rest
		hour_still[hr] = int(hour_still.get(hr, 0)) + still
	var fd := float(maxi(1, nd))
	var fn := float(maxi(1, nn))
	var parts := PackedStringArray()
	for k in BUCKETS:
		var m: float = (bsum[k] / fn) if k == "asleep" else (bsum[k] / fd)
		parts.append("%s=%.2f/%d" % [k, m, int(bmax[k])])
	print("CITIDLE %s day buckets (mean/max per daytime sample; asleep per night sample) %s" % [tag, " ".join(parts)])
	print("CITIDLE %s day adults_mean=%.2f hud_mean=%.2f hud_max=%d rest_mean=%.2f rest_max=%d still_mean=%.2f still_max=%d" % [
		tag, adults_d / fd, hud_d / fd, hud_max, rest_d / fd, rest_max, still_d / fd, still_max])
	print("CITIDLE %s day work_mean=%.2f work_max=%d nojob_mean=%.2f (work = moving to or acting on a real job or tile)" % [
		tag, work_d / fd, work_max, nojob_d / fd])
	print("CITIDLE %s night hud_mean=%.2f hud_max=%d rest_mean=%.2f" % [tag, hud_n / fn, hud_nmax, rest_n / fn])
	var sj := PackedStringArray()
	for k in BUCKETS:
		if still_job.has(k):
			sj.append("%s=%.2f" % [k, int(still_job[k]) / fd])
	print("CITIDLE %s still_by_job %s" % [tag, " ".join(sj) if sj.size() > 0 else "-"])
	var wk := why_sum.keys()
	wk.sort()
	var wp := PackedStringArray()
	for k in wk:
		wp.append("%s=%.2f" % [k, int(why_sum[k]) / fd])
	print("CITIDLE %s why (rest or still, mean per daytime sample) %s" % [tag, " ".join(wp) if wp.size() > 0 else "-"])
	print("CITIDLE %s public open_mean=%.2f open_max=%d places_mean=%.2f crew_slots_mean=%.2f crew_hired_mean=%.2f" % [
		tag, pub_open_d / fd, pub_open_max, pub_places_d / fd, slots_d / fd, hired_d / fd])
	var hp := PackedStringArray()
	for hr in hour_nd.keys():
		var hn := float(maxi(1, int(hour_nd[hr])))
		hp.append("h%d:hud=%.1f,rest=%.1f,still=%.1f" % [hr, int(hour_hud.get(hr, 0)) / hn, int(hour_rest.get(hr, 0)) / hn,
			int(hour_still.get(hr, 0)) / hn])
	print("CITIDLE %s by_hour %s" % [tag, " ".join(hp)])
	var fs := float(maxi(1, ns))
	var stt: Dictionary = c.cit.stats()
	print("CITIDLE %s hunger hungry_mean=%.2f hungry_max=%d starving_mean=%.2f starving_max=%d" % [tag, hungry_sum / fs,
		hungry_max, starve_sum / fs, starve_max])
	print("CITIDLE %s tech first=%s first_id=%s done=%d" % [tag, str(first_tech) if first_tech >= 0 else "never",
		first_tech_id if first_tech_id != "" else "-", c.tech.done.size()])
	print("CITIDLE %s stats %s" % [tag, _kv(stt)])
	var dk := _death_why.keys()
	dk.sort()
	var dp := PackedStringArray()
	for k in dk:
		dp.append("%s=%d" % [k, int(_death_why[k])])
	print("CITIDLE %s deaths_by %s" % [tag, " ".join(dp) if dp.size() > 0 else "-"])
	# Lane cit-idle4: migrants accepted (families.migrants_total) and the crew places today (citizens.crew_places when
	# the tree has it), for the newcomer-bed gate and the banked-food crew places.
	var places: int = int(c.cit.crew_places()) if c.cit.has_method("crew_places") else int(c.cit.gov.crew_slots)
	print("CITIDLE %s arrivals migrants=%d crew_places=%d crew_hired=%d adults_in=%d adults_in_nobed=%d" % [tag,
		int(c.families.migrants_total) if c.families != null else -1, places, c.cit.crew_ids().size(), _arr_adult,
		_arr_nobed])
	print("CITIDLE END %s min=%d pop=%d hh=%d deaths=%d cpu=%ds hash=%d" % [tag, minutes, c.population(),
		c.cit.household_ids().size(), int(p.deaths), (Time.get_ticks_msec() - t0) / 1000, p.s.state_hash()])
	quit(0)

## Round 2 (read-only): each death this sample: the cause from the colony's event lines ("A colonist died (X)"),
## and who vanished: life stage, last job, whether their family had a home, night or day, and where they were from
## the family home (tiles). Totals by cause and last job go on the deaths_by line.
var _ev_prev: Array = []
var _last := {}          # aid -> [job, hh, x, y, age-stage text, task, cold, hp, inside, refuge kind, refuge dist]
var _death_why := {}
# Lane cit-idle4 round 4b: the bed balance before each sample (_beds) and the adults who came in (settlers, migrants)
# in all and while no newcomer bed waited (the balance at or below 0), both sides alike.
var _scanned := false
var _bal_prev := 0
var _arr_adult := 0
var _arr_nobed := 0

## [public beds (done, nobody's own), the bed balance (host_colony._bed_balance: public beds - members past each
## family's own home beds - people with no family), people whose family has no done home of its own (or no family)].
func _beds() -> Array:
	var free := 0
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) == 0:
			free += int(Defs.bdef(b.kind).get("beds", 0))
	var pub := free
	var n_of := {}
	var loose := 0
	for a in c.agents:
		var hid := int(a.get("hh", 0))
		if hid > 0:
			n_of[hid] = int(n_of.get(hid, 0)) + 1
		else:
			loose += 1
	var nohome := loose
	for hid in n_of:
		var n: int = int(n_of[hid])
		var own_beds := 0
		var bid: int = int(c.cit.hh.home[hid]) if c.cit.hh != null else 0
		var hb = c.building(bid) if bid > 0 else null
		if hb != null and hb.done and int(hb.get("own", 0)) == int(hid):
			own_beds = int(Defs.bdef(hb.kind).get("beds", 0))
		else:
			nohome += n
		free -= maxi(0, n - own_beds)
	free -= loose
	return [pub, free, nohome]

func _deaths_scan(m: int) -> void:
	var ev: Array = c.events
	var k := 0
	var best := 0
	for k0 in range(mini(ev.size(), _ev_prev.size()), 0, -1):
		var ok := true
		for j in k0:
			if str(ev[j]) != str(_ev_prev[_ev_prev.size() - k0 + j]):
				ok = false
				break
		if ok:
			best = k0
			break
	var causes: Array = []
	for j in range(best, ev.size()):
		var e := str(ev[j])
		if e.begins_with("A colonist died ("):
			causes.append(e.substr(17, e.find(")") - 17))
	_ev_prev = ev.duplicate()
	var seen := {}
	for a in c.agents:
		seen[int(a.id)] = true
	var night: bool = int(p.s.day_time) >= Defs.NIGHT_START
	var ci := 0
	for aid in _last.keys():
		if seen.has(aid):
			continue
		var l: Array = _last[aid]
		var cause: String = str(causes[ci]) if ci < causes.size() else "?"
		ci += 1
		if cause == "?" and int(l[6]) > 0:
			cause = "cold~"          # the event list (20 lines) rolled over: inferred from the last sample's cold count
		var hid: int = int(l[1])
		var home := 0
		var dist := -1
		if hid > 0 and c.cit.hh != null and c.cit.hh.is_alive(hid):
			home = int(c.cit.hh.home[hid])
			var hb = c.building(home) if home > 0 else null
			if hb != null:
				dist = absi(int(l[2]) / Defs.SUB - int(hb.x)) + absi(int(l[3]) / Defs.SUB - int(hb.y))
		var key := "%s/job%d" % [cause.replace(" ", "_"), int(l[0])]
		_death_why[key] = int(_death_why.get(key, 0)) + 1
		print("CITIDLE death m=%d aid=%d cause=%s stage=%s job=%d hh=%d home=%d dist=%d night=%s task=%s cold=%d hp=%d inside=%s ref=%s rdist=%d" % [
			m, aid, cause, l[4], int(l[0]), hid, home, dist, night, l[5], int(l[6]), int(l[7]), l[8], l[9], int(l[10])])
	# Round 4b: who came in this sample (new ids; children are births) and the bed balance they came to.
	var adults_in := 0
	var kids_in := 0
	if _scanned:
		for a in c.agents:
			if not _last.has(int(a.id)):
				if Families.can_work(a):
					adults_in += 1
				else:
					kids_in += 1
	if adults_in > 0:
		_arr_adult += adults_in
		if _bal_prev <= 0:
			_arr_nobed += adults_in
			print("CITIDLE arrive_nobed m=%d adults=+%d kids=+%d bal_before=%d pop=%d" % [m, adults_in, kids_in, _bal_prev,
				c.population()])
	_scanned = true
	_bal_prev = int(_beds()[1])
	_last.clear()
	for a in c.agents:
		var stg := "child" if not Families.can_work(a) else "adult"
		var rk := "-"
		var rd := -1
		if String(a.task.get("k", "")) == "shelter":
			var rb = c.building(int(a.task.get("dest", 0))) if int(a.task.get("dest", 0)) > 0 else null
			if rb != null:
				rk = String(rb.kind)
				rd = absi(int(a.x) / Defs.SUB - int(rb.x)) + absi(int(a.y) / Defs.SUB - int(rb.y))
			else:
				rk = "none"
		_last[int(a.id)] = [int(a.get("job", 0)), int(a.get("hh", 0)), int(a.x), int(a.y), stg,
			String(a.task.get("k", "")), int(a.get("cold", 0)), int(a.get("hp", 0)), bool(a.get("inside", false)), rk, rd]

## Every 30 game minutes: pop, hungry / starving now, the public food, the crew (members / places), job counts by
## DC.Job, the dry marks, job changes and reviews so far.
func _series(tag: String, m: int) -> void:
	var cit = c.cit
	var pf := 0
	for r in Defs.FOOD_EAT_ORDER:
		pf += cit.held(0, int(r))
	var hu := 0
	var st := 0
	var jobs := {}
	for a in c.agents:
		var h := int(a.get("hun", 0))
		hu += int(h > 0)
		st += int(h >= STARVE_HUN)
		if int(a.get("hh", 0)) != 0 and Families.can_work(a):
			var j := int(a.get("job", 0))
			jobs[j] = int(jobs.get(j, 0)) + 1
	var js := PackedStringArray()
	for j in 6:
		js.append(str(int(jobs.get(j, 0))))
	var gs := PackedStringArray()
	for r in c.stock.size():
		var n := int(c.stock[r])
		if n >= 5:
			gs.append("%s:%d(p%d)" % [Defs.RES_NAMES[r], n, int(cit.pub[r])])
	print("CITIDLE %s store m=%d cap=%d stock=%d free=%d food_room=%d food=%d incoming=%d goods=%s" % [tag, m,
		c.capacity(), c.stock_total(), c.storage_free(), c.food_room(), c.food_stored(), int(c.storage_incoming),
		",".join(gs)])
	# Lane cit-idle3: public food buildings, workers/cap by kind, and the public food income (herd has none: -1)
	var pfb := {}
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) == 0 and String(b.kind) in ["forager", "farm", "ranch"]:
			var e: Array = pfb.get(String(b.kind), [0, 0, 0])
			e[0] += 1
			e[1] += int(b.workers)
			e[2] += int(Defs.bdef(b.kind).get("cap", 0))
			pfb[String(b.kind)] = e
	var ps := PackedStringArray()
	for k in pfb:
		ps.append("%s:%d:%d/%d" % [k, pfb[k][0], pfb[k][1], pfb[k][2]])
	var inc := -1
	if "food_in" in cit.gov:
		inc = int(cit.gov.food_income())
	print("CITIDLE %s pfood m=%d pfb=%s inc=%d" % [tag, m, ",".join(ps), inc])
	var stt: Dictionary = cit.stats()
	var bd: Array = _beds()
	print("CITIDLE %s beds m=%d pub=%d bal=%d nohome=%d hh=%d migrants=%d adults_in=%d adults_in_nobed=%d" % [tag, m,
		int(bd[0]), int(bd[1]), int(bd[2]), cit.household_ids().size(),
		int(c.families.migrants_total) if c.families != null else -1, _arr_adult, _arr_nobed])
	print("CITIDLE %s series m=%d pop=%d hungry=%d starving=%d pubfood=%d crew=%d/%d jobs(n,b,c,s,cr,bo)=%s dry=%d jc=%d rv=%d ev=%d" % [
		tag, m, c.population(), hu, st, pf, cit.crew_ids().size(), int(cit.gov.crew_slots), ",".join(js),
		cit._dry.size() if "_dry" in cit else -1, int(stt.get("job_changes", 0)), int(stt.get("reviews", 0)),
		int(stt.get("event_reviews", 0))])

func _bucket(a: Dictionary) -> String:
	var job := int(a.get("job", 0))
	match job:
		DC.Job.BUILDING:
			return "biz"
		DC.Job.SITE:
			return "site"
		DC.Job.COMMONS:
			return "commons"
		DC.Job.BOUNTY:
			return "bounty"
		DC.Job.CREW:
			return "crew_at" if int(a.b) != 0 else "crew_free"
		DC.Job.NONE:
			var k: String = String(a.task.get("k", ""))
			if int(a.carry) >= 0 or k == "haul":
				return "haul"
			if int(a.b) != 0:
				return "other"
			return "rest"
	return "other"

## One reason code for a daytime adult resting (job NONE) or standing still.
func _why(a: Dictionary, bk: String, biz: Dictionary, slots: int, hired: int, pub_open: int, pf: int) -> String:
	var k: String = String(a.task.get("k", ""))
	var ws := "" if bk == "rest" else "still_"
	if String(a.task.get("k", "")) == "shelter":
		return ws + "sheltering"
	match bk:
		"commons", "crew_free", "bounty":
			var r := int(a.get("jt", 0))
			if bk == "crew_free":
				r = Defs.Res.LOGS
			if bk == "bounty":
				r = int(c.cit.gov.bounty_res(int(a.get("jt", 0))))
			var rn: String = str(Defs.RES_NAMES[r]).replace(" ", "_") if r >= 0 else "none"
			if r >= 0 and int(c.room_for(r)) <= 0:
				return ws + bk + "_storage_full_" + rn
			return ws + bk + "_" + rn + ("_tile" if _has_tile(a, r, hid0(a, bk)) else "_notile") + "_" + (k if k != "" else "none")
		"biz", "crew_at":
			var b = c.building(int(a.b))
			var st: String = str(c.building_status(b)).replace(" ", "_") if b != null else "nob"
			return ws + bk + "_wait_" + st.left(24)
		"site":
			return ws + "site_wait"
		"haul", "other":
			return ws + bk
	# job NONE
	var hid := int(a.get("hh", 0))
	var fam := "biz" if biz.has(hid) else "nobiz"
	var crew_open: bool = hired < slots
	if not crew_open and pub_open > 0:
		return ws + "crew_full_pub_open_" + fam + ("_slots0" if slots == 0 else "")
	if crew_open and pf / (hired + 1) <= 0:
		return ws + "crew_open_nopay_" + fam
	if crew_open:
		return ws + "crew_open_" + fam + ("_pub_open" if pub_open > 0 else "")
	return ws + "no_pub_work_" + fam + ("_wander" if k == "wander" else "")

## Round 3 (the lead's call: count both sides the same way): an adult is working only while moving to, or acting on,
## a real job or tile: carrying a load, or a task of a working kind (gather/build/tend/farm/herd/mill/craft/haul/douse/
## area). Standing still ("" or wander) never counts, whatever the job says (herd's value-0 hand gatherers at no-tile
## spots stand still with job COMMONS), nor shelter.
const WORK_K := {"gather": 1, "build": 1, "tend": 1, "farm": 1, "herd": 1, "mill": 1, "craft": 1, "haul": 1, "douse": 1,
	"area": 1}
static func _working(a: Dictionary) -> bool:
	return int(a.carry) >= 0 or WORK_K.has(String(a.task.get("k", "")))

func hid0(a: Dictionary, bk: String) -> int:
	return 0 if bk == "crew_free" else int(a.get("hh", 0))

## Read-only: would the host's commons search find a tile for this person now (their family's search spot and its
## skip list, as host_colony._commons_task builds it; a copy without an id, so no cache is touched)?
func _has_tile(a: Dictionary, r: int, hid: int) -> bool:
	var h = c.cit_host
	var kind: String = str(Host.COMMONS_KIND.get(r, ""))
	if kind == "":
		return false
	var anchor: Vector2i = c.home
	var hb = h.home_of(a) if hid > 0 else null
	if hb != null:
		anchor = Vector2i(int(hb.x), int(hb.y))
	var sz: Vector2i = Defs.bdef(kind).size
	var skip: Array = []
	var sb0 = h._commons.get(hid * 8 + r)
	if sb0 != null:
		skip = (sb0.skip as Array).duplicate(true)
	var sb := {"kind": kind, "x": anchor.x, "y": anchor.y, "w": sz.x, "h": sz.y, "skip": skip}
	return int(c._find_gather(sb, Defs.bdef(kind).gather, Host.COMMONS_RADIUS)) >= 0

static func _kv(d: Dictionary) -> String:
	var ks := d.keys()
	ks.sort()
	var out := PackedStringArray()
	for k in ks:
		out.append("%s=%s" % [str(k).replace(" ", "_"), str(d[k])])
	return " ".join(out) if out.size() > 0 else "-"
