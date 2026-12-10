extends SceneTree
## Lane cit-herd food probe (2026-12-10): a citizens-ON world with NO player (the tests/test_cit_grow.gd world: seed 2,
## Chill, Sim.new + new_game), so the families alone feed the town. READ-ONLY; runs unchanged on a base tree (no
## lane-only calls: buildings walked for owners, cit._short rows for the market gap). CPU-heavy: cloud only.
##   godot --headless --path . -s tools/qa/cit_food_probe.gd -- [--seed=2] [--min=60] [--every=150]
## Prints FOODPROBE lines: every --every game seconds the colony's food state, and each business plan as it starts
## (household, kind, reason).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const FOOD := Defs.Res.FOOD
const BIZ := ["farm", "forager", "woodcutter", "quarry", "sawmill", "mill", "bakery", "weaver", "mason"]

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var sd := _arg("seed", "2").to_int()
	var minutes := _arg("min", "60").to_int()
	var every := _arg("every", "150").to_int() * Defs.TICK_RATE
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(sd)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	s.step()
	var c = s.colony
	if c.cit == null:
		print("FOODPROBE ERROR citizens are off")
		quit(1)
		return
	var hh = c.cit.hh
	var prev := PackedStringArray()
	var end: int = minutes * 60 * Defs.TICK_RATE
	var t0 := Time.get_ticks_msec()
	while s.tick < end:
		s.step()
		var pk: PackedStringArray = hh.plan_kind
		if pk != prev:
			for i in pk.size():
				var k: String = pk[i]
				var was: String = prev[i] if i < prev.size() else ""
				if k != "" and k != was and BIZ.has(k):
					print("FOODPROBE plan t=%.1f hh=%d %s: %s" % [s.tick / 1800.0, i, k, str(hh.plan_reason[i]).left(160)])
			prev = pk.duplicate()
		if s.tick % every != 0:
			continue
		var hun := 0
		var jobs := [0, 0, 0, 0, 0, 0]
		for a in c.agents:
			hun += int(int(a.get("hun", 0)) > 0)
			if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0:
				var j: int = clampi(int(a.get("job", 0)), 0, 5)
				jobs[j] += 1
		var want := 0
		var off := 0
		for row in c.cit._short:
			if int(row[0]) == FOOD:
				want = int(row[1])
				off = int(row[2])
		var fam := {}
		var pub := {}
		for b in c.buildings:
			if not (b.kind == "farm" or b.kind == "forager"):
				continue
			var key: String = "%s%s" % [b.kind, "" if b.done else "~"]
			var into: Dictionary = fam if int(b.get("own", 0)) != 0 else pub
			into[key] = int(into.get(key, 0)) + 1
		var plans := {}
		for i in hh.plan_kind.size():
			if hh.plan_kind[i] != "":
				plans[hh.plan_kind[i]] = int(plans.get(hh.plan_kind[i], 0)) + 1
		var limit: int = (hh.count() + DC.PROJECTS_DIV - 1) / DC.PROJECTS_DIV
		print("FOODPROBE t=%.1f pop=%d hh=%d hunger=%d meals=%d hun=%d short_days=%d want=%d off=%d fam=%s pub=%s plans=%s active=%d/%d jobs=%s preg=%d" % [
			s.tick / 1800.0, c.agents.size(), hh.count(), int(c.hunger), c.food_meals(), hun, int(c.cit.short_days[FOOD]),
			want, off, _kv(fam), _kv(pub), _kv(plans), c.cit.active_projects(), limit, str(jobs), s.families.pregnant.size()])
		if s.tick % (every * 4) == 0:
			# per household: members, meals held, food satisfaction, plan, adults' jobs and the two newest reasons
			for h in hh.ids():
				var js := PackedStringArray()
				for aid in hh.members[h]:
					var a: Dictionary = c.cit.host.cit_agent(aid)
					if int(a.get("ls", 0)) != 1:
						js.append("%d/%d" % [int(a.get("job", 0)), int(a.get("jt", 0))])
				var q: PackedStringArray = hh.reasons[h]
				var last := PackedStringArray()
				for i in range(maxi(0, q.size() - 2), q.size()):
					last.append(q[i].left(150))
				print("FOODPROBE hh t=%.1f h=%d n=%d held=%d sat=%d plan=%s/%d jobs=%s | %s" % [s.tick / 1800.0, h,
					hh.members[h].size(), hh.claim(h, FOOD), hh.get_sat(h, 0), hh.plan_kind[h], hh.plan_state[h],
					",".join(js), " || ".join(last)])
	print("FOODPROBE END seed=%d min=%d pop=%d hunger=%d meals=%d births=%s ms=%d" % [sd, minutes, c.agents.size(),
		int(c.hunger), c.food_meals(), str(c.cit.stats().get("births", "?")), Time.get_ticks_msec() - t0])
	quit(0)

static func _kv(d: Dictionary) -> String:
	var keys: Array = d.keys()
	keys.sort()
	var out := PackedStringArray()
	for k in keys:
		out.append("%s:%d" % [k, int(d[k])])
	return ",".join(out) if out.size() > 0 else "-"
