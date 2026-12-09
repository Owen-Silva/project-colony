extends SceneTree
## Lane cit-bal: the long proof that old-save adoption (self-running citizens, sim/citizens/host_colony.gd adopt) is
## safe on real mid-game towns. Per seed x difficulty:
##   1. build: the balance player (tests/test_balance.gd Player: the scripted human-paced player + hero) builds a town
##      for --build game minutes (default 30) with citizens OFF (Sim.citizens_new_worlds = false);
##   2. save: Sim.to_dict through JSON with the "citizens" key erased = a save written by main (an old save);
##   3. load it twice: side=adopted (HostColony.adopt_old_saves = true: the town becomes a citizens world) and
##      side=control (adoption off: the same save loads as the old colony);
##   4. each side runs --minutes game minutes (default 30) hands-off: no commands at all, the hero idle.
## One "ADOPT ..." line per run and side, then one "ADOPT SUMMARY ..." line per run:
##   deaths     every "A colonist died (...)" event after the load (cause:count in deaths_by);
##   missed     missed meals after the load: every step Colony.hunger (colony-wide missed meals, kept by both the old
##              colony and the citizens ledger) rose. The colony has no starvation death; this is the stand-in
##              tools/cit_harness.gd judges R1 on. hunger_max = the most missed meals outstanding at once;
##   hungry_max the most people hungry at once (a.hun > 0, sampled every second, as cit_harness). Citizens only: the
##              old colony has no per-person hunger (n/a on the control side);
##   miss_cit   (adopted only) cit_harness's own per-person missed-meal count, for comparison with its CITH lines;
##   staffed    at the end, buildings that stood at the load only (families' later buildings are not public slots;
##              staffed_all = every building): people working in finished work buildings (a.b, capped at each building's cap) / the job
##              slots of those buildings (Defs cap > 0, homes excluded); staffed0 the same right after the load;
##   idle       at the end: Colony.idle_count() (can work, no job building: citizens gathering or building count here
##              too); cit_jobs = the citizens' own job split (a.job) at the end, adopted side only; pop start->end.
## godot --headless --path . -s tools/cit_adopt_proof.gd -- [--seeds=1-3] [--diffs=1] [--build=30] [--minutes=30]
## --pop=N: ADOPTP rows (pop, beds, growth, hunger, meals, pregnancies) at every pop change and every N s.
## --crew=N (lane cit-crew3): ADOPTX at every job / work building / crew change (adopted: with the family's newest
## note), ADOPTL town log lines, ADOPTS public staffing + crew + plans every N s. All probes are read-only.
## --diffs: 0 = Peaceful, 1 = Chill, 2 = Hard. CPU-heavy: run through cloudtest (tools/cloud_cit_adopt_proof.sh).

const TB = preload("res://tests/test_balance.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")

const TICKS_MIN := Defs.TICK_RATE * 60
const SAMPLE := 30
const WIN_MIN := 10                 # windowed staffed share: the mean over the last WIN_MIN game minutes...
const WIN_EVERY := 600              # ...sampled every WIN_EVERY ticks (20 s), the end tick included
const DNAME := ["Peaceful", "Chill", "Hard"]

var opt := {"seeds": "1-3", "diffs": "1", "build": 30, "minutes": 30}

func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--") and arg.contains("="):
			var k := arg.substr(2, arg.find("=") - 2)
			var v := arg.substr(arg.find("=") + 1)
			opt[k] = int(v) if v.is_valid_int() and k != "seeds" and k != "diffs" else v
	for d in String(opt.diffs).split(","):
		for seed in _seeds(String(opt.seeds)):
			_one(seed, int(d))
	quit(0)

static func _seeds(spec: String) -> Array:
	var out: Array = []
	for part in spec.split(","):
		if part.contains("-"):
			for s in range(int(part.get_slice("-", 0)), int(part.get_slice("-", 1)) + 1):
				out.append(s)
		elif part != "":
			out.append(int(part))
	return out

func _one(seed: int, diff: int) -> void:
	var save := _build(seed, diff, int(opt.build) * TICKS_MIN)
	var tag := "%s s%d" % [DNAME[diff], seed]
	print("ADOPT_BUILD %s minutes=%d pop=%d buildings=%d done=%d chartered=%s sandbox=%s" % [tag, int(opt.build),
		int(save.pop), int(save.nb), int(save.done), save.chartered, save.sandbox])
	var res := {}
	for side in ["adopted", "control"]:
		var r := _hands_off(save.d, side == "adopted", int(opt.minutes) * TICKS_MIN)
		res[side] = r
		print("ADOPT %s side=%s cit=%d deaths=%d missed=%d hunger_max=%d hungry_max=%s staffed=%d/%d staffed_w=%s staffed_all=%s staffed0=%d/%d idle=%d idle0=%d pop=%d->%d pub=%s fam=%s cit_jobs=%s miss_cit=%s deaths_by=%s hash=%d" % [
			tag, side, r.cit, r.deaths, r.missed, r.hunger_max, str(r.hungry_max) if r.cit == 1 else "n/a",
			r.staffed, r.slots, "%.2f/%d" % [r.w_mean, r.w_slots], r.all, r.staffed0, r.slots0, r.idle, r.idle0, r.pop0, r.pop1, r.pub, r.fam, r.cit_jobs,
			str(r.miss_cit) if r.cit == 1 else "n/a", _dict_s(r.deaths_by), r.hash])
	var a: Dictionary = res.adopted
	var c: Dictionary = res.control
	var worse: Array = []
	if a.cit != 1:
		worse.append("not_adopted")
	if a.deaths > c.deaths:
		worse.append("deaths")
	if a.missed > c.missed:
		worse.append("missed")
	if a.hunger_max > c.hunger_max:
		worse.append("hunger_max")
	# Lead (cit-adopt2): staffed share is judged over the last WIN_MIN minutes (sum of filled slots over the samples
	# vs sum of slots), the same window on both sides; the one-tick end figure is noted beside it (onetick_staffed).
	if a.w_slots_sum > 0 and c.w_slots_sum > 0 and a.w_filled * c.w_slots_sum < c.w_filled * a.w_slots_sum:
		worse.append("staffed_share")
	var one_worse: bool = a.slots > 0 and c.slots > 0 and a.staffed * c.slots < c.staffed * a.slots
	var gap_w := 0.0                 # control minus adopted, mean workers over the window (control's share x adopted's slots)
	if c.w_slots_sum > 0:
		gap_w = (float(c.w_filled) * float(a.w_slots_sum) / float(c.w_slots_sum) - float(a.w_filled)) / float(maxi(1, a.w_n))
	if a.idle > c.idle:
		worse.append("idle")
	if a.pop1 < c.pop1:
		worse.append("pop_end")
	print("ADOPT SUMMARY %s adopted_worse_on=%s staffed_gap_w=%.2f onetick_staffed=%s" % [tag,
		",".join(worse) if not worse.is_empty() else "none", gap_w, "worse" if one_worse else "ok"])

## The balance player builds for `ticks` with citizens off (perf5_bench's loop); returns the old-style save.
func _build(seed: int, diff: int, ticks: int) -> Dictionary:
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = false
	var p = TB.Player.new(seed, diff)
	Sim.citizens_new_worlds = was
	var s = p.s
	for i in ticks:
		if i % TB.THINK_TICKS == 0:
			p._think()
		p._hero()
		s.step()
		if s.tick % 64 == 0:
			s.events.clear()
		p._note()
	Colony.prof_on = false
	Sim.prof_on = false
	var c = s.colony
	var done := 0
	for b in c.buildings:
		if b.done:
			done += 1
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.erase("citizens")              # a save written by main: no "citizens" key at all
	return {"d": d, "pop": c.agents.size(), "nb": c.buildings.size(), "done": done,
		"chartered": c.econ != null and c.econ.chartered(), "sandbox": bool(c.sandbox)}

## Load the old save (adopt on or off for this load only), then `ticks` with no input at all.
func _hands_off(d: Dictionary, adopt: bool, ticks: int) -> Dictionary:
	HostColony.adopt_old_saves = adopt
	var s = Sim.new()
	s.from_dict(d.duplicate(true))
	HostColony.adopt_old_saves = false
	s.events.clear()
	var c = s.colony
	var r := {"cit": 1 if c.cit != null else 0, "pop0": c.agents.size(), "idle0": c.idle_count()}
	if adopt and int(opt.get("conc", 0)) > 0:    # --conc=1 also prints the adoption's households (ADOPTH, lane cit-adopt2)
		var sl: Array = []
		for a in d["colony"]["agents"]:
			sl.append("%d@%d%s" % [int(a.id), int(a.get("sh", 0)), "c" if int(a.get("ls", 0)) == 1 else ""])
		var hs: Array = []
		for b in c.buildings:
			if b.done and DC.is_home(String(b.kind)):
				hs.append("%d:%s/%d" % [int(b.id), b.kind, int(Defs.bdef(b.kind).get("beds", 0))])
		print("ADOPTH homes %s | slept %s" % [" ".join(hs), " ".join(sl)])
		if c.cit != null:
			for hid in c.cit.household_ids():
				print("ADOPTH hh=%d home=%d members=%s" % [hid, int(c.cit.card(hid).home), str(c.cit.hh.members[hid])])
	# Lead (cit-bal 5): the staffed gate counts only the buildings that stood at the load (adoption); work buildings
	# the families built afterwards are their own and are not empty public slots. staffed_all keeps the whole count.
	var ids0 := {}
	for b in c.buildings:
		ids0[int(b.id)] = true
	var st0 := _staffing(c, ids0)
	r.staffed0 = st0[0]
	r.slots0 = st0[1]
	var deaths_by := {}
	var deaths := 0
	var missed := 0
	var hunger_max: int = int(c.hunger)
	var prev: int = int(c.hunger)
	var hun := {}
	for a in c.agents:
		hun[int(a.id)] = int(a.get("hun", 0))
	var miss_cit := 0
	var hungry_max := 0
	var end: int = s.tick + ticks
	var w0: int = end - mini(ticks, WIN_MIN * TICKS_MIN)
	var w_filled := 0
	var w_slots := 0
	var w_n := 0
	var popt := int(opt.get("pop", 0))   # --pop=N: population trace (every pop change + a state row every N s)
	var side := "adopted" if adopt else "control"
	var npop: int = c.agents.size()
	var conc := int(opt.get("conc", 0))  # --conc=1: every daily conception check (families._try_conceive's gates)
	var crewp := int(opt.get("crew", 0)) # --crew=N (lane cit-crew3): every job / work building / crew change (ADOPTX)
	var jprev := {}                      # with the family's newest note, a state row every N s (ADOPTS); read-only
	var logp := [""]
	if crewp > 0:
		for a in c.agents:
			jprev[int(a.id)] = _jkey(c, a)
		_crew_state(s, c, side, ids0)
	while s.tick < end:
		var cur0: int = s.families._cur
		var acc0: int = s.families._acc
		s.step()
		if crewp > 0:
			_crew_rows(s, c, side, jprev, logp)
			if s.tick % (crewp * Defs.TICK_RATE) == 0:
				_crew_state(s, c, side, ids0)
		if conc > 0 and c.tick % 30 == 0 and not c.agents.is_empty():
			var nd: int = (acc0 + c.agents.size() * 30 - int(s.families._acc)) / Defs.DAY_TICKS
			for k in nd:
				_conc_row(s, c, c.agents[(cur0 + k) % c.agents.size()], side)
		if popt > 0:
			if c.agents.size() != npop or s.tick % (popt * Defs.TICK_RATE) == 0:
				var evs: Array = []
				for e in s.events:
					var es0 := String(e)
					if es0.contains("arriv") or es0.contains("born") or es0.contains("baby") or es0.contains("died") or es0.contains("settler"):
						evs.append(es0)
				print("ADOPTP %s t=%d pop=%d beds=%d growth=%d rate=%d hunger=%d meals=%d preg=%d %s" % [side, s.tick,
					c.agents.size(), c.housing_capacity(), int(c.growth), c.growth_rate(), int(c.hunger), c.food_meals(),
					s.families.pregnant.size() if s.get("families") != null else -1, " / ".join(evs)])
				npop = c.agents.size()
		for e in s.events:
			var es := String(e)
			if es.begins_with("A colonist died ("):
				var cause := es.get_slice("(", 1).get_slice(")", 0)
				deaths_by[cause] = int(deaths_by.get(cause, 0)) + 1
				deaths += 1
		s.events.clear()
		if s.tick >= w0 and (end - s.tick) % WIN_EVERY == 0:
			var stw := _staffing(c, ids0)
			w_filled += stw[0]
			w_slots += stw[1]
			w_n += 1
		if int(opt.get("trace", 0)) > 0 and c.cit != null and s.tick % (int(opt.trace) * Defs.TICK_RATE) == 0:
			var rows: Array = []   # --trace=N: who works where every N s (id job:jt b@kind/own task)
			for a in c.agents:
				var wb = c.building(int(a.b))
				rows.append("%d %d:%d b%d@%s/%d %s" % [int(a.id), int(a.get("job", 0)), int(a.get("jt", 0)), int(a.b),
					String(wb.kind) if wb != null else "-", int(wb.get("own", 0)) if wb != null else -1,
					String(a.task.get("k", ""))])
			print("ADOPTT t=%d %s" % [s.tick, " | ".join(rows)])
		var h: int = int(c.hunger)
		if h > prev:
			missed += h - prev
		prev = h
		hunger_max = maxi(hunger_max, h)
		if s.tick % SAMPLE != 0 or c.cit == null:
			continue
		var hn := 0
		for a in c.agents:
			var ah := int(a.get("hun", 0))
			var pa := int(hun.get(int(a.id), 0))
			if ah > pa:
				miss_cit += ah - pa
			hun[int(a.id)] = ah
			if ah > 0:
				hn += 1
		hungry_max = maxi(hungry_max, hn)
	var st := _staffing(c, ids0)
	var st_all := _staffing(c)
	var jobs := [0, 0, 0, 0, 0]
	if c.cit != null:
		for a in c.agents:
			jobs[clampi(int(a.get("job", 0)), 0, 4)] += 1
	r.merge({"pub": "%d/%d" % [st[2], st[3]], "fam": "%d/%d" % [st[0] - st[2], st[1] - st[3]],
		"cit_jobs": ("idle:%d,work:%d,gather:%d,build:%d,crew:%d" % jobs) if c.cit != null else "n/a",
		"deaths": deaths, "deaths_by": deaths_by, "missed": missed, "hunger_max": hunger_max,
		"hungry_max": hungry_max, "miss_cit": miss_cit, "staffed": st[0], "slots": st[1], "idle": c.idle_count(),
		"pop1": c.agents.size(), "hash": s.state_hash(), "all": "%d/%d" % [st_all[0], st_all[1]],
		"w_filled": w_filled, "w_slots_sum": w_slots, "w_n": w_n,
		"w_mean": float(w_filled) / float(maxi(1, w_n)), "w_slots": w_slots / maxi(1, w_n)})
	return r

## [people working in finished work buildings (capped per building), job slots of those buildings, the same two for
## public buildings only (own == 0)]. pub= / fam= on the ADOPT line split them (family-owned = own > 0).
static func _staffing(c, only := {}) -> Array:
	var at := {}
	for a in c.agents:
		var bid := int(a.get("b", 0))
		if bid != 0:
			at[bid] = int(at.get(bid, 0)) + 1
	var filled := 0
	var slots := 0
	var pf := 0
	var ps := 0
	for b in c.buildings:
		if not b.done or DC.is_home(String(b.kind)) or (not only.is_empty() and not only.has(int(b.id))):
			continue
		var cap := int(Colony.def(String(b.kind)).get("cap", 0))
		if cap <= 0:
			continue
		slots += cap
		var f := mini(cap, int(at.get(int(b.id), 0)))
		filled += f
		if int(b.get("own", 0)) == 0:
			pf += f
			ps += cap
	return [filled, slots, pf, ps]

## One daily conception check as families._try_conceive sees it (after the step: a conception is in pregnant).
static func _conc_row(s, c, a: Dictionary, side: String) -> void:
	const F = preload("res://sim/families.gd")
	if int(a.get("ls", F.ADULT)) != F.ADULT:
		return
	var fam = s.families
	var hid := int(a.get("sh", 0))
	var home = c.building(hid) if hid != 0 else null
	var beds := int(c.def(home.kind).get("beds", 0)) if home != null else 0
	var pend := 0
	var mine := false
	for p in fam.pregnant:
		if int(p[1]) == hid:
			pend += 1
		if int(p[2]) == int(a.id) and int(p[0]) == int(c.tick) + F.PREGNANCY_DAYS * Defs.DAY_TICKS:
			mine = true
	var fertile := 0
	for o in c.agents:
		if hid != 0 and int(o.get("sh", 0)) == hid and int(o.get("ls", F.ADULT)) == F.ADULT and not o.down:
			fertile += 1
	var pop: int = c.population()
	var meals: int = c.food_meals()
	var per := meals / maxi(1, pop)
	var wb := 50 + 50 * mini(per - F.BIRTH_MEALS_PER_HEAD, F.BIRTH_MEALS_FULL - F.BIRTH_MEALS_PER_HEAD) / (F.BIRTH_MEALS_FULL - F.BIRTH_MEALS_PER_HEAD)
	if int(a.hp) * 2 < Defs.COLONIST_HP or int(a.cold) > 0:
		wb /= 2
	var roll: int = fam._roll(F.SALT_BIRTH, int(a.id), int(c.tick))
	var gate := "conceived" if mine else ""
	if gate == "":
		if hid == 0 or home == null:
			gate = "no_home"
		elif a.down or c.hunger != 0:
			gate = "down_or_hunger"
		elif pop + fam.pregnant.size() >= mini(Defs.POP_MAX, int(c.housing_capacity())):
			gate = "colony_beds"
		elif c.cit_host != null and c._slots_used(hid) + pend >= beds:
			gate = "own_home_full"
		elif meals < (pop + fam.pregnant.size()) * F.BIRTH_MEALS_PER_HEAD:
			gate = "food"
		elif fertile / 2 <= pend:
			gate = "no_couple(fertile=%d)" % fertile
		elif roll >= F.BIRTH_CHANCE * wb / 100:
			gate = "roll"
		else:
			gate = "WOULD_CONCEIVE?"
	var hh := -1
	if c.cit != null:
		hh = c.cit.household_of(int(a.id))
	print("ADOPTC %s t=%d id=%d hh=%d sh=%d %s beds=%d used=%d pend=%d fertile=%d roll=%d need<%d gate=%s" % [side, c.tick,
		int(a.id), hh, hid, String(home.kind) if home != null else "-", beds, c._slots_used(hid) if hid != 0 else 0, pend,
		fertile, roll, F.BIRTH_CHANCE * wb / 100, gate])

## --crew (lane cit-crew3): one agent's job, job target, work building (kind / owner) and crew flag.
static func _jkey(c, a: Dictionary) -> String:
	var wb = c.building(int(a.b))
	return "j%d:%d b%d@%s/o%d g%d" % [int(a.get("job", 0)), int(a.get("jt", 0)), int(a.b),
		String(wb.kind) if wb != null else "-", int(wb.get("own", 0)) if wb != null else -1, int(a.get("gov", 0))]

## --crew: ADOPTX = one agent whose _jkey changed this step (adopted: with its family's newest note; control: its
## task); ADOPTL = a new town log line. Read-only.
static func _crew_rows(s, c, side: String, jprev: Dictionary, logp: Array) -> void:
	for a in c.agents:
		var aid := int(a.id)
		var k := _jkey(c, a)
		var was := String(jprev.get(aid, "new"))
		if k == was:
			continue
		jprev[aid] = k
		var why := "task=%s hun=%d" % [String(a.task.get("k", "")), int(a.get("hun", 0))]
		var hid := -1
		if c.cit != null:
			hid = c.cit.household_of(aid)
			if hid > 0 and c.cit.hh.is_alive(hid):
				var q: PackedStringArray = c.cit.hh.reasons[hid]
				why = q[q.size() - 1] if q.size() > 0 else "-"
		print("ADOPTX %s t=%d id=%d hh=%d ls=%d %s -> %s | %s" % [side, s.tick, aid, hid, int(a.get("ls", 0)), was, k, why])
	if c.cit != null and not c.cit._log.is_empty() and c.cit._log[c.cit._log.size() - 1] != logp[0]:
		logp[0] = c.cit._log[c.cit._log.size() - 1]
		print("ADOPTL %s t=%d %s" % [side, s.tick, logp[0]])

## --crew: ADOPTS = public staffing of the load's buildings, crew size / places / free / kept back, open public
## sites, posts, public food, pay, and each family's plan. Read-only.
static func _crew_state(s, c, side: String, ids0: Dictionary) -> void:
	var st := _staffing(c, ids0)
	var idle := 0
	for a in c.agents:
		if int(a.b) == 0 and int(a.get("ls", 0)) != 1:
			idle += 1
	if c.cit == null:
		print("ADOPTS %s t=%d pubw=%d/%d nob=%d pop=%d" % [side, s.tick, st[2], st[3], idle, c.agents.size()])
		return
	var h = c.cit_host
	var free := 0
	for aid in c.cit.crew_ids():
		var a = c.agent(int(aid))
		if a != null and h._free_crew(a):
			free += 1
	var pf := 0
	for r in Defs.FOOD_EAT_ORDER:
		pf += int(c.cit.pub[r])
	var plans: Array = []
	for hid in c.cit.household_ids():
		var hh = c.cit.hh
		var n_crew := 0
		for aid in hh.members[hid]:
			if c.cit.crew_ids().has(int(aid)):
				n_crew += 1
		plans.append("%d:%s/%s/%d[%dm,%dc,f%d]" % [hid, hh.plan_kind[hid] if hh.plan_kind[hid] != "" else "-",
			DC.PLAN_NAMES[hh.plan_state[hid]], int(hh.plan_site[hid]), hh.members[hid].size(), n_crew,
			hh.get_sat(hid, DC.Tier.FOOD) / 100])
	print("ADOPTS %s t=%d pubw=%d/%d nob=%d pop=%d crew=%d/%d free=%d keep=%d site_open=%s posts=%s held=%s pubfood=%d pay=%d plans=%s" % [
		side, s.tick, st[2], st[3], idle, c.agents.size(), c.cit.crew_ids().size(), int(c.cit.gov.crew_slots), free,
		h.staff_keep(), h._public_site_open(), str(h.posts), str(h.held), pf, int(c.cit.gov.crew_pay), " ".join(plans)])

static func _dict_s(v: Dictionary) -> String:
	var ds: Array = []
	for k in v:
		ds.append("%s:%d" % [String(k).replace(" ", "_"), int(v[k])])
	return ",".join(ds) if not ds.is_empty() else "none"
