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
const Defs = preload("res://sim/defs.gd")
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

## --war=DAYS (lane war-l1): a player who signs and breaks an alliance with every civ within reach (three words broken on
## day 5, again on day 15 and 25 when not at war), and from day 40 on tries to buy peace. Real soldiers: the whole sim steps while a host
## is at the town. Every second seed keeps 12 swordsmen at home. The same days run once more without the broken words, to
## see which civs would have fallen anyway. A civ's own offer of peace is taken on any day (war-l3); every war says how it
## ended and after how many days, and a war within Diplo.TRUCE_DAYS of a peace is BAD.
func _war(days: int, seeds: Array) -> void:
	var bad: Array = []
	var ends := {}                          # how a war ended -> the days each lasted
	print("WAR seed | in reach | at war | hosts sent, arrived | soldiers out, lost | goods taken | peace signed | wars left | fallen (without war)")
	for k in seeds.size():
		var a := _war_run(days, int(seeds[k]), true, k % 2 == 1)
		var b := _war_run(days, int(seeds[k]), false, false)
		print("WAR %4d | %d | %d | %d, %d | %d, %d | %d | %d | %d | %s (%s)" % [seeds[k], a.reach, a.warred, a.sent, a.came, a.out,
			a.lost, a.took, a.signed, a.left, a.fallen, b.fallen])
		for l in a.log:
			print("    " + l)
		for h in a.ends:
			var ds: Array = a.ends[h]
			ends[h] = ends.get(h, []) + ds
		if a.wars != a.ended + a.left:
			bad.append("seed %d: %d wars, %d ended, %d left" % [seeds[k], a.wars, a.ended, a.left])
		if a.warred > 0 and a.sent == 0:
			bad.append("seed %d: war but no host" % seeds[k])
		if a.ends.has("no paper"):
			bad.append("seed %d: a war ended without a paper" % seeds[k])
		if a.left > 0:
			bad.append("seed %d: %d wars could not be ended" % [seeds[k], a.left])
		for cid in a.fallen:
			if not b.fallen.has(cid):
				bad.append("seed %d: civ %d fell only with the war" % [seeds[k], cid])
		if a.wrong != "":
			bad.append("seed %d: %s" % [seeds[k], a.wrong])
	var hs := ends.keys()
	hs.sort()
	for h in hs:
		print("WAR END %s: %d, after %s days" % [h, ends[h].size(), ends[h]])
	print("SOAK ok" if bad.is_empty() else "SOAK BAD: %s" % "; ".join(bad))
	quit(0 if bad.is_empty() else 1)

## How the war with this civ ended: who wrote the paper and who pays.
func _how(s, cid: int) -> String:
	if not s.civs.life.alive(cid):
		return "the civ fell"
	var ps: Array = s.diplo.papers_of(0, "", cid)
	for i in range(ps.size() - 1, -1, -1):
		var d: Dictionary = ps[i]
		if not String(d.state) in ["signed", "done"] or s.tick - int(d.start) > LC.DAY_TICKS:
			continue
		var peace := false
		var pays := "nobody pays"
		for q in d.terms:
			peace = peace or int(q[0]) == Diplo.PEACE
			if int(q[0]) == Diplo.TRIBUTE:
				pays = "you pay" if int(q[1]) == 0 else "they pay"
		if peace:
			return "%s, %s" % ["your offer" if int(d.by) == 0 else ("their counter" if int(d.prev) != 0 else "their offer or demand"), pays]
	return "no paper"

func _war_run(days: int, seed: int, angry: bool, guards: bool) -> Dictionary:
	var s = Sim.new()
	s.new_game(seed)
	s.diplo = Diplo.new()
	s.diplo.opened = 1
	var cw = s.civ_war
	var life = s.civs.life
	var col = s.colony
	s.raids.set_colony(0, col.home.x, col.home.y, 100, 0, 0, false)
	s.raids._next_event = 1 << 50      # no bandits: the civs' own soldiers are measured
	var reach: Array = []
	for cid in s.civs.civ_ids():
		s.players[0].trade.meet(s, cid, "soak")
		if cw._reachable(s, cid, 0):
			reach.append(cid)
	var out := {"reach": reach.size(), "warred": 0, "sent": 0, "came": 0, "out": 0, "lost": 0, "took": 0, "signed": 0,
		"left": 0, "fallen": [], "log": [], "wrong": "", "wars": 0, "ended": 0, "ends": {}}
	var since := {}                         # civ -> the tick its war began
	var peace_at := {}
	var was := {}
	var war := {}
	var lost := {}
	var end: int = days * LC.DAY_TICKS
	var day := -1
	while s.tick < end:
		if LC.day_of(s.tick) != day:
			day = LC.day_of(s.tick)
			for r in [0, 1, 2]:
				col.stock[r] = maxi(int(col.stock[r]), 200)
			if angry and day in [5, 15, 25]:
				for cid in reach:
					if life.alive(cid) and not s.diplo.war(0, 3 + cid):          # (an alliance would end the war)
						for i in 3:
							var d: Dictionary = s.diplo._write(cid, 0, 1, "offered", s.tick, s.tick + LC.DAY_TICKS, [[Diplo.ALLY, 0, 0, -1]], 0, 0, "", {})
							s.diplo.apply(s, 0, Commands.diplo_accept(s.tick, int(d.id)))
							s.diplo.apply(s, 0, Commands.diplo_break(s.tick, int(d.id)))
			if angry and day >= 40:
				for cid in reach:
					if not s.diplo.war(0, 3 + cid) or not life.alive(cid):
						continue
					var d: Dictionary = s.diplo.open_paper(cid, 0)
					if d.is_empty():
						var ts: Array = s.diplo.surrender_terms(s, cid, 0).map(func(q): return Diplo.term_dict(q))
						var c := Commands.diplo_offer(s.tick, cid, ts, Diplo.PEACE_DAYS, 0)
						if Diplo.offer_refusal(s, 0, c) == "":
							s.diplo.apply(s, 0, c)
					elif String(d.state) == "offered":
						s.diplo.apply(s, 0, Commands.diplo_accept(s.tick, int(d.id)))
		for cid in reach:
			var at_war: bool = s.diplo.war(0, 3 + cid)
			if at_war and not since.has(cid):
				since[cid] = s.tick
				out.wars += 1
				if peace_at.has(cid) and s.tick - int(peace_at[cid]) < Diplo.TRUCE_DAYS * LC.DAY_TICKS:
					out.wrong = "civ %d at war again %d ticks after a peace" % [cid, s.tick - int(peace_at[cid])]
			elif since.has(cid) and not (at_war and life.alive(cid)):
				var how := _how(s, cid)
				var n: int = (s.tick - int(since[cid])) / LC.DAY_TICKS
				out.ends[how] = out.ends.get(how, []) + [n]
				out.ended += 1
				out.signed += 1 if how.contains(",") else 0
				out.log.append("day %d civ %d war over after %d days: %s" % [day, cid, n, how])
				since.erase(cid)
				peace_at[cid] = s.tick
			if at_war:
				var d: Dictionary = s.diplo.open_paper(cid, 0)
				if not d.is_empty() and String(d.state) == "offered" and int(d.by) != 0 and int(d.prev) == 0 \
						and int(d.id) != int(cw.demand_of(s, cid, 0).get("id", 0)) and d.terms.any(func(q): return int(q[0]) == Diplo.PEACE):
					s.diplo.apply(s, 0, Commands.diplo_accept(s.tick, int(d.id)))
		var here := false
		for cid in cw.rows:
			here = here or int(cw.rows[cid].state) in [3, 4]
		if here:
			s.step()
		else:
			var nt: int = (s.tick / 30 + 1) * 30
			while s.diplo.next_due <= nt:
				s.tick = maxi(s.tick, s.diplo.next_due)
				s.diplo.step(s)
			s.tick = nt
			s.civs.advance_to(nt, col)
			if cw.due(s):
				cw.step(s)
		for cid in reach:
			if s.diplo.war(0, 3 + cid):
				war[cid] = true
			var i: Dictionary = cw.host_info(cid)
			var st: int = int(i.state) if not i.is_empty() else -1
			var c = life.civ[cid]
			if c.alive and c.away != (int(i.soldiers) if st >= 0 else 0) * 1000:
				out.wrong = "civ %d has %d away in state %d" % [cid, c.away, st]
			if st == int(was.get(cid, -1)):
				continue
			if st == 1:
				lost[cid] = 0
			elif st == 2:
				out.sent += 1
				out.out += int(i.soldiers)
				out.log.append("day %d civ %d sends %d %s" % [day, cid, i.soldiers, i.kinds])
			elif st == 3:
				out.came += 1
				if guards:
					var sq: int = s.army.squads.create(0)
					s.army.squads.stance[sq] = 2
					for n in 12:
						s.army.spawn("swordsman", 0, posmod(col.home.x + n % 4, Defs.WORLD_W) * 256 + 128, (col.home.y + n / 4) * 256 + 128, sq)
			elif st == 5 or st == 6:
				if int(was.get(cid, -1)) in [3, 4]:
					var took := 0
					for r in i.loot:
						took += int(i.loot[r])
					out.took += took
					out.lost += int(i.lost)
					out.log.append("day %d civ %d leaves: %d alive, %d lost, %d goods" % [day, cid, i.soldiers, i.lost, took])
			was[cid] = st
	out.warred = war.size()
	for cid in s.civs.civ_ids():
		if not life.alive(cid):
			out.fallen.append(cid)
		elif reach.has(cid) and s.diplo.war(0, 3 + cid):
			out.left += 1
	return out

func _init() -> void:
	var diplo_days := 0
	var war_days := 0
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
		elif a.begins_with("--war="):
			war_days = a.substr(6).to_int()
	if war_days > 0:
		_war(war_days, seeds)
		return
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
