extends SceneTree
## Lane civs2 soak: every civ's macro life for N game years on a few seeds, headless.
## `<console exe> --headless --path . -s tools/civ_soak.gd -- [--years=5] [--seeds=77,4242,9001] [--families=1]`
## Per seed: per-civ population at each year end (children/adults/elders at the end), totals (born, died,
## starved, emigrated, immigrated), events by kind with a few cause lines, trades, migrant groups (to civs,
## to the player), falls. --families=1 gives the colony a stub families object (--pull=90: a colony doing
## well; takes everyone);
## 0 = none (main before lane families). Ends with "SOAK ok" or "SOAK BAD: <why>" (explosion: a civ over
## 5x its start, or mass extinction: half the civs fallen).
## --diplo=60 [--seeds=...] (civs-c1): instead, that many days of offers to every civ (each made kind in turn, one open
## paper per civ), the civs' life and diplomacy only, the colony standing still. Prints what they signed, declined and
## countered and why. The player trades with every other civ (one caravan's worth on paper each 3 days), accepts every
## second counter and every idea of theirs, and on day 40 breaks all it signed with two civs.

const Sim = preload("res://sim/sim.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Commands = preload("res://sim/commands.gd")

class Fam extends RefCounted:
	var got := 0
	var groups := 0
	var pull := 90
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

const OFFERS := [
	["trade both 10%", [{"k": "trade", "s": 1, "n": 10}, {"k": "trade", "s": 0, "n": 10}], 20],
	["trade theirs 20%", [{"k": "trade", "s": 1, "n": 20}], 20],
	["no duty both", [{"k": "tariff", "s": 1, "n": 0}, {"k": "tariff", "s": 0, "n": 0}], 30],
	["map swap", [{"k": "map", "s": 0, "n": 0}, {"k": "map", "s": 1, "n": 0}], 0],
	["maps ongoing", [{"k": "map", "s": 0, "n": 1}, {"k": "map", "s": 1, "n": 1}], 30],
	["peace", [{"k": "peace"}], 60],
	["alliance", [{"k": "ally"}], 0],
	["you pay 10 food", [{"k": "tribute", "s": 0, "n": 10, "res": "food"}, {"k": "trade", "s": 1, "n": 10}], 10],
	["they pay 5 food", [{"k": "tribute", "s": 1, "n": 5, "res": "food"}], 10],
	["they embargo", [{"k": "embargo", "s": 1, "n": -1}], 20],
	["you embargo", [{"k": "embargo", "s": 0, "n": -1}, {"k": "trade", "s": 1, "n": 5}], 20],
]

func _diplo(days: int, seeds: Array) -> void:
	var all := {}
	var why := {}
	var bad: Array = []
	for seed in seeds:
		var s = Sim.new()
		s.new_game(seed)
		s.diplo = Diplo.new()
		var ids: Array = s.civs.civ_ids()
		var tr = s.players[0].trade
		for cid in ids:
			tr.meet(s, cid, "soak")
		var kind := {}                      # paper id -> offer name
		var seen := {}                      # paper id -> state already counted
		var turn := 0
		var counters := 0
		var signed := 0
		var no := 0
		var broke := [ids[0], ids[ids.size() - 1]]
		var log: Array = []
		var end: int = s.tick + days * LC.DAY_TICKS
		var next_day: int = s.tick
		while s.tick < end:
			if s.tick >= next_day:
				next_day += LC.DAY_TICKS
				var day: int = LC.day_of(s.tick)
				s.colony.stock[2] = maxi(int(s.colony.stock[2]), 200)
				for i in ids.size():
					var cid: int = ids[i]
					if i % 2 == 0 and day % 3 == 0:
						tr.deals.append({"tick": s.tick, "civ": cid, "got": {2: 20}, "gave": {0: 60}, "prices": {2: 60, 0: 20}})
					if s.diplo.open_paper(cid, 0).is_empty() and s.civs.life.alive(cid):
						var o: Array = OFFERS[turn % OFFERS.size()]
						turn += 1
						var ts: Array = (o[1] as Array).duplicate(true)
						for q in ts:
							if q.k == "embargo":
								q.n = ids[(i + 1) % ids.size()]
						var c := Commands.diplo_offer(s.tick, cid, ts, o[2], 1 if o[2] > 0 else 0)
						if Diplo.offer_refusal(s, 0, c) == "":
							kind[s.diplo.next_id] = o[0]
							s.diplo.apply(s, 0, c)
				if day == 40:
					for cid in broke:
						for d in s.diplo.papers_of(0, "signed", cid):
							log.append("day 40 breaks with civ %d: -%d (%s)" % [cid, s.diplo.break_cost(s, d), s.diplo.terms_text(s, d)])
							s.diplo.apply(s, 0, Commands.diplo_break(s.tick, int(d.id)))
			s.tick = mini(next_day, s.diplo.next_due)
			if s.tick >= end:
				break
			s.civs.advance_to(s.tick, s.colony)
			if s.tick >= s.diplo.next_due:
				s.diplo.step(s)
			for d in s.diplo.papers.duplicate():
				var st := String(d.state)
				if int(d.by) == 0 and st != "waiting" and not seen.has(int(d.id)):
					seen[int(d.id)] = true
					var row: Array = all.get(kind.get(int(d.id), "?"), [0, 0, 0])
					row[0 if st == "signed" or st == "done" else (2 if st == "countered" else 1)] += 1
					all[kind.get(int(d.id), "?")] = row
					var code := String(d.why) if st != "countered" else String(s.diplo.paper(int(d.next)).get("why", "?"))
					why["%s: %s" % [st, code]] = int(why.get("%s: %s" % [st, code], 0)) + 1
					signed += 1 if st == "signed" or st == "done" else 0
					no += 0 if st == "signed" or st == "done" else 1
				elif st == "offered" and not seen.has(int(d.id)):
					seen[int(d.id)] = true
					counters += 1
					var yes: bool = int(d.prev) == 0 or counters % 2 == 0
					s.diplo.apply(s, 0, Commands.diplo_accept(s.tick, int(d.id)) if yes else Commands.diplo_decline(s.tick, int(d.id)))
		var st_line: Array = []
		for cid in ids:
			var m: Dictionary = s.diplo.summary(s, cid, 0)
			st_line.append("%d:%d%s%s%s" % [cid, m.standing, " duty%d" % m.duty if m.duty > 0 else "", " EMB" if m.embargo else "", " WAR" if m.war else ""])
			if m.war and not broke.has(cid):
				bad.append("seed %d civ %d at war without a broken word" % [seed, cid])
		print("DIPLO seed %d: %d days, your offers signed %d, not signed %d | standing %s" % [seed, days, signed, no, ", ".join(st_line)])
		for l in log:
			print("  " + l)
		for e in tr.news.slice(-6):
			print("  news: " + String(e.text))
		if signed == 0 or no == 0:
			bad.append("seed %d: signed %d, not signed %d" % [seed, signed, no])
	print("DIPLO TABLE offer | signed | declined | countered")
	for o in OFFERS:
		var r: Array = all.get(o[0], [0, 0, 0])
		print("DIPLO TABLE %s | %d | %d | %d" % [o[0], r[0], r[1], r[2]])
	var ks := why.keys()
	ks.sort()
	for k in ks:
		print("DIPLO WHY %s = %d" % [k, why[k]])
	print("SOAK ok" if bad.is_empty() else "SOAK BAD: %s" % "; ".join(bad))
	quit(0 if bad.is_empty() else 1)

func _init() -> void:
	var diplo_days := 0
	var years := 5
	var seeds: Array = [77, 4242, 9001]
	var fam_on := true
	var pull := 90
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--years="):
			years = a.substr(8).to_int()
		elif a.begins_with("--seeds="):
			seeds = Array(a.substr(8).split(",")).map(func(v): return int(v))
		elif a.begins_with("--families="):
			fam_on = a.substr(11) != "0"
		elif a.begins_with("--pull="):
			pull = a.substr(7).to_int()
		elif a.begins_with("--diplo="):
			diplo_days = a.substr(8).to_int()
	if diplo_days > 0:
		_diplo(diplo_days, seeds)
		return
	var bad: Array = []
	for seed in seeds:
		var t0 := Time.get_ticks_usec()
		var s = Sim.new()
		s.new_game(seed)
		var col := Colony.new()
		col.home = s.colony.home
		var fam := Fam.new()
		fam.pull = pull
		if fam_on:
			col.families = fam
		var life = s.civs.life
		var ids: Array = s.civs.civ_ids()
		var curves := {}
		var start := {}
		for id in ids:
			start[id] = life.pop_of(id)
			curves[id] = [life.pop_of(id)]
		var usec := 0
		for y in years:
			var a := Time.get_ticks_usec()
			s.civs.advance_to((y + 1) * LC.YEAR_TICKS, col)
			usec += Time.get_ticks_usec() - a
			for id in ids:
				curves[id].append(life.pop_of(id))
		print("SOAK seed %d: %d civs, %d game years, %d civ-days in %.1f ms (%.1f us a civ-day), setup+run %.0f ms" % [
			seed, ids.size(), years, life.steps, usec / 1000.0, float(usec) / maxi(1, life.steps), (Time.get_ticks_usec() - t0) / 1000.0])
		var fallen := 0
		for id in ids:
			var sm: Dictionary = s.civs.summary(id)
			var c = life.civ[id]
			if not sm.alive:
				fallen += 1
			print("  civ %d %-14s tech %d land %d/%d room %4d pop by year %s | now %d ch %d ad %d el %d | born %d died %d starved %d emig %d immig %d | %s" % [
				id, sm.name, sm.tech, c.fert, c.mat, sm.room, curves[id], sm.pop, sm.children, sm.adults, sm.elders,
				sm.born, sm.died, sm.starved, sm.emigrated, sm.immigrated, sm.cause])
			if int(sm.pop) > 5 * maxi(10, int(start[id])):
				bad.append("seed %d civ %d exploded (%d -> %d)" % [seed, id, start[id], sm.pop])
		var examples := {}
		for id in ids:
			for e in life.civ[id].events:
				examples[e[1]] = e[2]
		for e in life.news:
			examples[e[2]] = e[3]
		print("  events %s" % [life.event_counts])
		for k in examples:
			print("    %-10s e.g. %s" % [k, examples[k]])
		print("  trades %d, migrant groups %d, player families took %d people in %d groups, on the road now %d, fallen %d" % [
			life.trades, life._gid, fam.got, fam.groups, life.groups.size(), fallen])
		if fallen * 2 >= ids.size():
			bad.append("seed %d: mass extinction (%d of %d fallen)" % [seed, fallen, ids.size()])
	print("SOAK ok" if bad.is_empty() else "SOAK BAD: %s" % "; ".join(bad))
	quit(0 if bad.is_empty() else 1)
