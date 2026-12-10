extends SceneTree
## CIT-BAL diagnostic (lane cit-bal): one hands-off citizens run (like tools/cit_harness.gd) that dumps, every
## --every game minutes, each household's plan, site, food and newest decision lines, plus the citizens stats.
## For finding why a harness run fails, not a gate. CPU-heavy: run on cloud.
##   godot --headless --path . -s tools/cit_diag.gd -- --seed=10 --diff=0 [--minutes=60] [--every=5]

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const TICKS_MIN := 1800

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def

func _init() -> void:
	var seed := _arg("seed", "10").to_int()
	var diff := _arg("diff", "0").to_int()
	var minutes := _arg("minutes", "60").to_int()
	var every := _arg("every", "5").to_int()
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = was
	s.enqueue({"type": "difficulty", "tick": 0, "value": diff})
	while s.tick < minutes * TICKS_MIN:
		s.step()
		if s.tick % (every * TICKS_MIN) == 0:
			_dump(s)
	quit()

func _dump(s) -> void:
	var c = s.colony
	var cit = c.cit
	var hh = cit.hh
	var m: int = s.tick / TICKS_MIN
	var kinds := {}
	for b in c.buildings:
		var k := "%s%s" % [b.kind, "" if b.done else "*"]
		kinds[k] = int(kinds.get(k, 0)) + 1
	print("DIAG m%d pop=%d pub_food=%d hunger=%d stats=%s bld=%s" % [m, c.agents.size(), cit.pub[Defs.Res.FOOD],
		c.hunger, JSON.stringify(cit._stats), JSON.stringify(kinds)])
	for h in hh.ids():
		var mem := 0
		var wk := 0
		var hun := 0
		for a in c.agents:
			if cit.household_of(int(a.id)) == h:
				mem += 1
				hun += int(a.get("hun", 0))
				if int(a.get("ls", 1)) != 0:
					wk += 1
		var site := ""
		if hh.plan_site[h] > 0:
			var sb: Dictionary = c.cit_host.cit_building(hh.plan_site[h])
			site = " site=%d@%d,%d need=%s left=%d" % [hh.plan_site[h], int(sb.get("x", 0)), int(sb.get("y", 0)),
				str(sb.get("need_res", [])), int(sb.get("left", 0))]
		var own := []
		for b in c.buildings:
			if int(b.get("own", 0)) == h:
				own.append("%s%s/w%d" % [b.kind, "" if b.done else "*", int(b.workers)])
		var q: PackedStringArray = hh.reasons[h]
		var last := []
		for j in range(maxi(0, q.size() - 2), q.size()):
			last.append(q[j])
		print("DIAG m%d h%d mem=%d adult+=%d hun=%d home=%d plan=%s:%s%s fail=%s@%d sat_food=%d food=%d own=%s | %s" % [
			m, h, mem, wk, hun, hh.home[h], hh.plan_kind[h], DC.PLAN_NAMES[hh.plan_state[h]], site, hh.fail_kind[h],
			hh.fail_until[h] / TICKS_MIN, hh.get_sat(h, DC.Tier.FOOD), hh.claim(h, Defs.Res.FOOD), str(own),
			" / ".join(last)])
