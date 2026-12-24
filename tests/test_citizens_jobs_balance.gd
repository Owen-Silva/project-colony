extends RefCounted
## v0.2.1 jobs, lane v021-jobsbal (organic hiring): a jobs-on citizens town on the REAL Sim + host_colony runs DAYS
## game days with nobody steering it. Owners post openings on their own (jobs.owner_review), workers apply and get
## hired at the going wage (5 meals at landing), and a family keeps its hire (jobs.hold_value): hires taken by
## CHECK_DAY are still held at the end. Prints CITJOBSBAL (hires, openings, held, kept, housebuilder houses, the
## owner / seeker / housebuilder tallies and the citizens + market cost per tick). Auto-discovered.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Jobs = preload("res://sim/citizens/jobs.gd")

## Several towns, not one: about 1 town in 6 hires nobody in ten days, with the first woodcutter's reserve and without it
## (90 seeds each way, 34 to 123: 16 of 90 both ways), so one seed only shows which side of the coin it fell on. The old
## seed 12 and the seven after it; 12 stays, although it is a town that hires nobody. Of the 90 towns 57 passed every
## check below (63 of 100), so fewer than FLOOR good towns of 8 come by chance about once in 200 changes of the rules.
const SEEDS := [12, 13, 14, 15, 16, 17, 18, 19]
const FLOOR := 2
const DAYS := 10
const CHECK_DAY := 7

func _world(seed: int, jobs: bool):
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = jobs
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	return s

## aid -> employer bid of every hire now.
func _held(cit) -> Dictionary:
	var out := {}
	var j = cit.jobs
	if j == null:
		return out
	for aid in range(1, j.na):
		if j.emp[aid] > 0:
			out[aid] = j.emp[aid]
	return out

## One run: [stats Dictionary, summary String].
func _run(seed: int) -> Array:
	var s = _world(seed, true)
	var c = s.colony
	var was_on: bool = HostColony.prof_on
	var was_clk: Callable = HostColony.prof_clock
	HostColony.prof_on = true
	HostColony.prof_clock = Time.get_ticks_usec
	var n: int = DAYS * Defs.DAY_TICKS
	var at_check := {}
	var cit_us := 0
	var mk_us := 0
	var by_day := []                      # hires so far at the start of each day (when the first ones come)
	for i in n:
		if i == CHECK_DAY * Defs.DAY_TICKS:
			at_check = _held(c.cit)
		if i % Defs.DAY_TICKS == 0 and c.cit != null:
			by_day.append(int(c.cit.stats().get("hires", 0)))
		HostColony.prof[0] = 0
		if c.cit != null:
			c.cit.prof[6] = 0
		s.step()
		cit_us += int(HostColony.prof[0])
		if c.cit != null:
			mk_us += int(c.cit.prof[6])
	HostColony.prof_on = was_on
	HostColony.prof_clock = was_clk
	if c.cit != null:
		c.cit.prof_clock = Callable()
	var cit = c.cit
	var st: Dictionary = cit.stats()
	var now := _held(cit)
	var kept := 0
	for aid in at_check:
		if int(now.get(aid, 0)) == int(at_check[aid]):
			kept += 1
	# Businesses (done) by kind, resting adults, the best Building level.
	var biz := {}
	var staffing := []                    # per done business: kind workers/cap (family hands, hires)
	var hh = cit.hh
	for hid in hh.ids():
		for bid in cit.owned(hid):
			var b: Dictionary = cit.host.cit_building(bid)
			if not b.is_empty() and int(b.get("done", 0)) != 0:
				var k: String = str(b.get("kind", "?"))
				biz[k] = int(biz.get(k, 0)) + 1
				if DC.is_business(k):
					var fam := 0
					var jobs_s := ""             # owner family: job:jt per member (0 NONE)
					for m in hh.members[hid]:
						var a: Dictionary = cit.host.cit_agent(m)
						if not a.is_empty():
							jobs_s += " %d:%d" % [int(a.job), int(a.jt)]
						if not a.is_empty() and int(a.job) == DC.Job.BUILDING and int(a.jt) == bid:
							fam += 1
					var nh: int = cit.jobs.hires_of(bid).size() if cit.jobs != null else 0
					staffing.append("%s %d/%d lv %d up %d (fam %d, hired %d, owner members %d, jobs%s)" % [k, int(b.get("workers", 0)),
						int(b.get("cap", 0)), int(b.get("lv", 0)), int(b.get("up", 0)), fam, nh, hh.members[hid].size(), jobs_s])
	var rest := 0
	var adults := 0
	var hb_lvl := 0
	var bmax := 0
	for aid in cit.host.cit_agent_ids():
		var a: Dictionary = cit.host.cit_agent(aid)
		if a.is_empty() or int(a.hh) <= 0 or int(a.ls) != 0:
			continue
		adults += 1
		if int(a.job) == DC.Job.NONE:
			rest += 1
		var lv: int = cit.sk.level(aid, DC.SK_BUILD)
		bmax = maxi(bmax, lv)
		if lv >= 5:
			hb_lvl += 1
	var spec := 0
	if hh.housing != null:
		spec = int(hh.housing.n_spec)
	var j = cit.jobs
	var line := "CITJOBSBAL seed %d %d days: hires %d openings %d fired %d held %d (day %d: %d, kept %d) houses %d families %d adults %d resting %d going %s biz %s build_lvl max %d >=5 %d | hires by day %s | staffing %s | dbg %s | upgrades %d | citizens+market %d us/tick (market %d)" % [
		seed, DAYS, int(st.get("hires", 0)), int(st.get("openings", 0)),
		int(st.get("fired", 0)), now.size(), CHECK_DAY, at_check.size(), kept, spec, hh.count(), adults, rest,
		str(Array(j.going)) if j != null else "-", str(biz), bmax, hb_lvl, str(by_day), str(staffing), (str(Array(j.dbg)) + " pay " + str(Array(j.dbg_pay))) if j != null else "-",
		int(st.get("upgrades_started", 0)), cit_us / n, mk_us / n]
	print(line)
	return [{"hires": int(st.get("hires", 0)), "openings": int(st.get("openings", 0)), "held": now.size(),
		"check": at_check.size(), "kept": kept, "houses": spec, "us": cit_us / n}, line]

## Each of SEEDS, DAYS days, jobs on: organic openings and hires, and hires held from CHECK_DAY to the end. A town is good
## when it does all four; at least FLOOR towns are.
func test_jobs_balance_town_hires(t) -> void:
	var good := 0
	var rows := []
	for seed: int in SEEDS:
		var d: Dictionary = _run(seed)[0]
		var ok: bool = int(d.openings) > 0 and int(d.hires) > 0 and int(d.held) > 0 and int(d.kept) > 0
		good += 1 if ok else 0
		rows.append("seed %d: openings %d, hires %d, held at day %d %d, kept from day %d %d of %d" % [seed, int(d.openings),
			int(d.hires), DAYS, int(d.held), CHECK_DAY, int(d.kept), int(d.check)])
	print("CITJOBSBAL good %d of %d towns" % [good, SEEDS.size()])
	t.check(good >= FLOOR, "owners post openings, hire and keep their hires in %d of %d towns, wanted %d (%s)" % [good,
		SEEDS.size(), FLOOR, "; ".join(rows)])
