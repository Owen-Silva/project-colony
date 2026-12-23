extends SceneTree
## Lane rel-fix probe: the upgrades families start by themselves before the charter (Choices._upgrade_pass): how many
## finish, how long they take, and what the unfinished ones wait for. Headless, prints only.
##   godot --headless --path . -s tools/fam_up_probe.gd -- --seed=1 --days=12 --tech=1   (tech 1 = stages 1-3 researched)

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Levels = preload("res://sim/levels.gd")

func _init() -> void:
	var opt := {"seed": 1, "days": 12, "tech": 0}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=")
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = int(kv[1])
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(int(opt.seed))
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	s.enqueue({"type": "cit_crew", "tick": 1800, "slots": 3, "pay": DC.CREW_PAY_DEFAULT})
	if int(opt.tech) == 1:
		for n in s.colony.tech.nodes():
			if s.colony.tech.node_stage(String(n.id)) <= 3:
				s.colony.tech.unlock(String(n.id))
	var open := {}      # id -> record
	var closed: Array = []
	var end: int = int(opt.days) * Defs.DAY_TICKS
	while s.tick < end:
		s.step()
		if s.tick % 30 != 0:
			continue
		var c = s.colony
		for id in c._upg:
			var b = c.building(int(id))
			if b == null or int(b.get("up_by", 0)) <= 0:
				continue
			if not open.has(int(id)):
				open[int(id)] = {"id": int(id), "t0": s.tick, "kind": b.kind, "from": Levels.lv(b), "to": int(b.up), "hh": int(b.up_by), "own": int(b.get("own", 0)),
					"need": Levels.step_cost(String(b.kind), int(b.up)), "free": 0, "n": 0, "full": -1}
			var r: Dictionary = open[int(id)]
			r.n += 1
			r.dl = b.up_dl.duplicate()
			r.prog = b.get("up_prog", 0)
			if int(r.full) < 0 and Levels.up_supplied(b):
				r.full = s.tick
			for a in c.agents:
				if int(a.get("hh", 0)) == int(r.hh) and int(a.b) == 0 and int(a.get("job", 0)) in [DC.Job.NONE, DC.Job.SITE]:
					r.free += 1      # a member whose think can reach Levels.think_upgrade
		for id in open.keys():
			var b = c.building(int(id))
			if b == null or not b.has("up"):
				var r: Dictionary = open[id]
				r.t1 = s.tick
				r.how = "gone" if b == null else ("done" if Levels.lv(b) >= int(r.to) else "stopped")
				closed.append(r)
				open.erase(id)
	var fin = s.colony
	for r in closed:
		print("PROBE %s after %.2f days: %s" % [r.how, float(int(r.t1) - int(r.t0)) / Defs.DAY_TICKS, _row(r)])
	for id in open:
		var r: Dictionary = open[id]
		var b = fin.building(int(id))
		var miss := []
		for q in r.need.size():
			if int(r.need[q]) > int(r.dl[q]):
				miss.append("%s %d/%d claim %d avail %d coming %d" % [Defs.RES_NAMES[q], int(r.dl[q]), int(r.need[q]), fin.cit.held(int(r.hh), q), fin.cit_host.avail_up(b, q), int(b.up_inc[q])])
		var jobs := []
		for a in fin.agents:
			if int(a.get("hh", 0)) == int(r.hh):
				jobs.append("%s/%s b%d %s" % [DC.JOB_NAMES[int(a.get("job", 0))], a.get("jt", 0), int(a.b), a.task.get("k", "-")])
		print("PROBE OPEN for %.2f days: %s | missing %s | skip %s | family %s" % [float(s.tick - int(r.t0)) / Defs.DAY_TICKS, _row(r), miss, fin._skip_unreachable(b), jobs])
	print("PROBE seed %d tech %d days %d: started %d (stat %s), done %d, stopped %d, gone %d, still open %d, people %d" % [opt.seed, opt.tech, opt.days, closed.size() + open.size(),
		fin.cit.stats().get("upgrades_started", 0), closed.filter(func(r): return r.how == "done").size(), closed.filter(func(r): return r.how == "stopped").size(),
		closed.filter(func(r): return r.how == "gone").size(), open.size(), fin.agents.size()])
	quit()

func _row(r: Dictionary) -> String:
	return "#%d %s %d>%d family %d, from day %.2f, supplied %s, prog %s, free hands %.2f" % [r.id, r.kind, r.from, r.to, r.hh, float(r.t0) / Defs.DAY_TICKS,
		"no" if int(r.full) < 0 else "after %.2f days" % (float(int(r.full) - int(r.t0)) / Defs.DAY_TICKS), r.prog, float(r.free) / maxi(1, int(r.n))]
