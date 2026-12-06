extends SceneTree
## Lane civlife: the civs' side of migration to the player, civs only (fast; no colony sim). A stub families with a
## FIXED pull P (and room for everyone) stands in for the colony; per seed and P: migrant groups that set off for the
## player per game year, and "pressure": civ-days in the player's range where people wanted to leave (emig_acc >=
## MIN_GROUP) but no destination qualified, with the pull the player would have needed (max(MIN_PULL, home + MARGIN)).
## godot --headless --path . -s tools/civlife_pull_sweep.gd -- [--years=6] [--seeds=1,2,3] [--pulls=0,45,60,70,80,90,100]
## Rows: "SWEEP seed= pull= years= groups_y= people_y= launched_y= pressure_days_y= need_avg= reasons={...}".

const Sim = preload("res://sim/sim.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")

class Fam extends RefCounted:
	var pull := 90
	var groups := 0
	var got := 0
	func pull_score() -> int:
		return pull
	func accept_migrants(g: Dictionary) -> int:
		groups += 1
		var n: int = int(g.adults) + int(g.children) + int(g.elders)
		got += n
		return n

class Colony extends RefCounted:
	var home := Vector2i.ZERO
	var families = null

func _init() -> void:
	var years := 6
	var seeds: Array = [1, 2, 3]
	var pulls: Array = [0, 45, 60, 70, 80, 90, 100]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--years="):
			years = a.substr(8).to_int()
		elif a.begins_with("--seeds="):
			seeds = Array(a.substr(8).split(",")).map(func(v): return int(v))
		elif a.begins_with("--pulls="):
			pulls = Array(a.substr(8).split(",")).map(func(v): return int(v))
	for sd in seeds:
		for p in pulls:
			_run(sd, p, years)
	quit(0)

func _run(sd: int, pull: int, years: int) -> void:
	var s = Sim.new()
	s.new_game(sd)
	var col := Colony.new()
	col.home = s.colony.home
	var fam := Fam.new()
	fam.pull = pull
	col.families = fam
	var life = s.civs.life
	var in_range: Array = []
	for id in s.civs.civ_ids():
		var c = life.civ[id]
		if life.dist(c.x, c.y, col.home.x, col.home.y) <= CD.PLAYER_MIGRATION_RANGE:
			in_range.append(id)
	var verbose := pull == 0
	var stats := {}
	for id in in_range:
		stats[id] = [0, 100, 0, 0, 0, 0, 0, 100, 0]
	var pressure := 0
	var need_sum := 0
	var reasons := {}
	var to_player := {}
	for d in years * LC.YEAR_DAYS:
		var t: int = (d + 1) * LC.DAY_TICKS
		while life.next_due <= t:
			s.civs.advance_to(life.next_due, col)
			for g in life.groups:
				if int(g.to) == -1 and not bool(g.home):
					to_player[int(g.gid)] = true
		s.civs.advance_to(t, col)
		for id in in_range:
			var c = life.civ[id]
			if verbose and c.alive:
				var st: Array = stats[id]
				var pl: int = life.pull_of(c)
				var cr: int = life._pop(c) / maxi(1, life._room(c) * 10)
				var rb := 0
				for e in life._mig[id]:
					if life.civ[int(e[0])].alive:
						rb = maxi(rb, life.pull_of(life.civ[int(e[0])]))
				st[0] += pl
				st[1] = mini(st[1], pl)
				st[2] = maxi(st[2], pl)
				st[3] += cr
				st[4] = maxi(st[4], cr)
				st[5] += 1 if int(c.short) > 0 else 0
				st[6] += 1
				st[7] = mini(st[7], int(c.stab))
				st[8] += rb
			if c.alive and int(c.emig_acc) >= CD.MIN_GROUP * 1000:
				pressure += 1
				need_sum += maxi(CD.MIN_PULL, life.pull_of(c) + CD.PULL_MARGIN)
				reasons[String(c.emig_reason)] = int(reasons.get(String(c.emig_reason), 0)) + 1
	if verbose:
		for id in in_range:
			var st: Array = stats[id]
			var c = life.civ[id]
			print("  CIV seed=%d civ=%d dist=%d alive=%s pop=%d room=%d pull avg %d min %d max %d | crowd%% avg %d max %d | short_days %d stab_min %d | rivals best avg %d" % [
				sd, id, life.dist(c.x, c.y, col.home.x, col.home.y), c.alive, life._pop(c) / 1000, life._room(c), st[0] / maxi(1, st[6]),
				st[1], st[2], st[3] / maxi(1, st[6]), st[4], st[5], st[7], st[8] / maxi(1, st[6])])
	print("SWEEP seed=%d pull=%d years=%d in_range=%d groups_y=%.2f set_off_y=%.2f people_y=%.1f launched_y=%.2f pressure_days_y=%.1f need_avg=%d reasons=%s" % [
		sd, pull, years, in_range.size(), float(fam.groups) / years, float(to_player.size()) / years, float(fam.got) / years,
		float(life._gid) / years, float(pressure) / years, need_sum / maxi(1, pressure), reasons])
