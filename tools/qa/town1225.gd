extends SceneTree
## Lane play-1225: does a town get stuck after its charter? An ordinary town of bricks_town.gd's scripted player (no gifts,
## home_check.gd's counts), who after the charter also researches Reinforced concrete and High-rise and orders a cement works
## and a glassworks as soon as they are open, as a player who follows the research tree does. Electronics is asked for once:
## Tech.STAGE_OPEN_MAX keeps it shut outside a sandbox, and the row says with which words. Every day after the charter:
##   E  = store/reserve/kept back of each building good, electronics made so far, homes grown, people, treasury
##   OPEN = the town's own building sites older than 3 days, what each still misses
##   CO = the companies' sites: started, finished, given up, open; the open ones older than 5 days
## --save=FILE writes the world at the end (and FILE.mid at --mid=N days after the charter). Runs on v0.3.2 too.
##   godot --headless --path . -s tools/qa/town1225.gd -- --seed=5 --days=40 --tag=x

const HC = preload("res://tools/qa/home_check.gd")

class Town25 extends HC.Town:
	const Commands = preload("res://sim/commands.gd")   # the names of a parent's file do not reach a child here
	const R = preload("res://sim/defs.gd").Res
	const MIN := 1800
	const DAY := 18000
	const G := [R.LOGS, R.STONE, R.PLANKS, R.CUT_STONE, R.IRON, R.PARTS, R.BRICKS, R.STEEL, R.CONCRETE, R.GLASS, R.ELECTRONICS]
	var made := 0                # electronics the public plant made
	var market := 0              # electronics that reached the market
	var was_p := 0
	var was_m := 0
	var first_e := -1.0
	var asked25 := false
	var next_day := 0
	var since_site := {}         # id -> tick first seen
	var save := ""
	var mid := -1
	var plant_at := -1

	func _tech4() -> void:
		super()
		var t = s.colony.tech
		if not HC.Charter.chartered(s.colony):
			return
		if not asked25:
			asked25 = true
			print("E25 %s ASK electronics: '%s'" % [w.tag, t._refuse("electronics")])
		if t.unlocked("glassmaking"):
			for id in ["machining", "reinforced_concrete", "high_rise"]:
				if not t.unlocked(id) and t.current != id and not t.queue.has(id) and _may("tech " + id, MIN):
					s.enqueue(Commands.research_queue(s.tick, id, "add"))

	func _build4() -> void:
		for a in [["cement", "cement_works"], ["glassmaking", "glassworks"]]:
			if s.colony.tech.unlocked(a[0]) and _count4(a[1]) == 0 and _may("p25 " + a[1], MIN):
				var p := _place_for(a[1], a[1])
				print("E25 %s ORDER %s at %s day %.2f" % [w.tag, a[1], p, float(s.tick) / DAY])
				if p.x >= 0:
					if plant_at < 0:
						plant_at = int(s.tick)
					s.enqueue(Commands.place(s.tick, a[1], p.x, p.y))
					return
		super()

	func _hear() -> void:
		super()
		if w.signed < 0:
			return
		var c = s.colony
		if int(s.tick) % 25 == 0:
			var p: int = int(c.produced[R.ELECTRONICS])
			var m: int = int(c.econ.market.added_d[HC.DE.good_of_res(R.ELECTRONICS)])
			made += p - was_p if p >= was_p else p
			market += m - was_m if m >= was_m else m
			was_p = p
			was_m = m
			if first_e < 0.0 and made + market > 0:
				first_e = float(int(s.tick) - w.signed) / DAY
		var d: int = (int(s.tick) - w.signed) / DAY
		if d >= next_day:
			next_day = d + 1
			_day25(d)
			if d == mid and save != "":
				_save(save + ".mid")

	func _save(path: String) -> void:
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(load("res://sim/save_system.gd").to_json(s, 1))
		f.close()
		print("E25 %s SAVED day %.2f buildings=%d" % [w.tag, float(s.tick) / DAY, s.colony.buildings.size()])

	func _day25(d: int) -> void:
		var c = s.colony
		var gov = c.econ.gov
		var st := []
		for r in G:
			var kept: int = int(gov.reserve_kept(c.econ, c.cit_host, r)) if gov.has_method("reserve_kept") else int(gov.reserve[r])
			st.append("%s=%d/%d/%d" % [HC.Defs.RES_IDS[r], int(c.cit.pub[r]), int(gov.reserve[r]), kept])
		print("E25 %s E d=%d %s | electronics public=%d market=%d first=%.1f plant=%s | grown=%d people=%d treasury=%d buildings=%d tech=%s" % [w.tag, d, " ".join(st),
			made, market, first_e, _plant(), int(c.cit._stats.get("homes_grown", 0)), c.population(), int(c.econ.ledger.bal(HC.DE.ACC_GOV)),
			c.buildings.size(), c.tech.current])
		var old := []
		var here := {}
		for b in c.buildings:
			if b.done or int(b.get("own", 0)) != 0 or b.has("eo"):
				continue
			here[int(b.id)] = true
			if not since_site.has(int(b.id)):
				since_site[int(b.id)] = int(s.tick)
			var age := float(int(s.tick) - int(since_site[int(b.id)])) / DAY
			if age < 3.0:
				continue
			old.append("%s#%d %.0fd misses %s" % [b.kind, b.id, age, _miss(b)])
		for id in since_site.keys():
			if not here.has(id):
				since_site.erase(id)
		if not old.is_empty():
			print("E25 %s OPEN d=%d %s" % [w.tag, d, "; ".join(old)])
		var late := []
		for p in c.econ.construction.projects:
			if int(p.owner) < HC.DE.ACC_FIRM or not String(p.state) in ["queued", "active"]:
				continue
			var age: int = (int(c.econ.h) - int(p.h0)) / HC.DE.HOURS_PER_DAY
			if age < 5:
				continue
			var ms := []
			for x in p.mats:
				if int(x[2]) < int(x[1]):
					ms.append("%s %d/%d" % [HC.DE.GOOD_IDS[int(x[0])], int(x[2]), int(x[1])])
			late.append("%s %dd %s" % [p.kind, age, ",".join(ms) if not ms.is_empty() else "all in"])
		print("E25 %s CO d=%d firms=%d %s old=%d %s" % [w.tag, d, c.econ.firms.count(), str(w.company()).replace(" ", ""), late.size(), "; ".join(late.slice(0, 6))])

	func _plant() -> String:
		var a := []
		for b in s.colony.buildings:
			if b.kind in ["cement_works", "glassworks"]:
				a.append("%s:%s,workers=%d,owner=%s" % [b.kind, "done" if b.done else "site(" + _miss(b) + ")", int(b.get("workers", 0)), "company" if b.has("eo") else "town"])
		return ";".join(a) if not a.is_empty() else "none"

	func _miss(b) -> String:
		var cost: Array = HC.Defs.cost_of(b)
		var ms := []
		for r in mini(cost.size(), HC.Defs.RES_COUNT):
			if int(b.delivered[r]) < int(cost[r]):
				ms.append("%s %d/%d" % [HC.Defs.RES_IDS[r], int(b.delivered[r]), int(cost[r])])
		return ",".join(ms) if not ms.is_empty() else "nothing"

var _errs := HC.Errs.new()

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	OS.add_logger(_errs)
	HC.Colony.prof_on = false
	HC.Sim.prof_on = false
	var w := HC.Watch.new()
	w.tag = _arg("tag", "run")
	w.keep_floor = _arg("keep", "state") == "floor"
	var p := Town25.new(int(_arg("seed", "5")), HC.Defs.Difficulty.CHILL)
	p.w = w
	p.after_days = int(_arg("days", "40"))
	p.raising = 3
	p.stuck_min = 40
	p.trace_min = 1440
	p.births_days = 1
	p.save = _arg("save", "")
	p.mid = int(_arg("mid", "-1"))
	var end: String = p.play_chain(200.0, int(_arg("wall", "4000")))
	if p.save != "":
		p._save(p.save)
	w.end(p.s, "done" if end == "log" else end, _errs.count)
	var st: Dictionary = p.s.colony.cit._stats if p.s.colony.cit != null else {}
	print("E25 %s SUMMARY end=%s signed_day=%.2f days=%d electronics public=%d market=%d first=%.1f plant_ordered=%.1f homes_grown=%d people=%d errors=%d" % [w.tag, end,
		float(w.signed) / HC.DAY, w.days, p.made, p.market, p.first_e, float(p.plant_at - w.signed) / HC.DAY if p.plant_at >= 0 else -1.0,
		int(st.get("homes_grown", 0)), p.s.colony.population(), _errs.count])
	quit()
