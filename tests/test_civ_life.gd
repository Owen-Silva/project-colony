extends RefCounted
## Lane civs2 (2026-12-05): every civilization lives by the player's rules on a daily macro step
## (sim/civs/civ_life.gd): births, ageing, deaths, harvests from season/land/tech/rain, famine with a
## cause, trade between civs, migration (to civs and to the player's families), collapse into ruins,
## save/load mid-travel, and the cost budget with 50 civs.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const CivLife = preload("res://sim/civs/civ_life.gd")

const DAY := LC.DAY_TICKS
const YEAR := LC.YEAR_TICKS

## The player's colony as the macro sim sees it: a home tile and (lane families) a families object.
class Colony extends RefCounted:
	var home := Vector2i.ZERO
	var families = null

## A colony with no `families` property at all (main before lane families).
class BareColony extends RefCounted:
	var home := Vector2i.ZERO

## Stub of lane families' side of the contract: pull_score() and accept_migrants(group) -> accepted.
class Fam extends RefCounted:
	var pull := 90
	var take := -1               # people accepted per group (-1 = everyone)
	var got: Array = []          # groups offered, as received
	func pull_score() -> int:
		return pull
	func accept_migrants(group: Dictionary) -> int:
		got.append(group.duplicate())
		var n: int = int(group.adults) + int(group.children) + int(group.elders)
		return n if take < 0 else mini(take, n)

static func _info(name: String, x: int, tech: int, room: int, pop: int, fert: int = 100, mat: int = 100) -> Dictionary:
	return {"name": name, "x": x, "y": 5000, "tech0": tech, "tech_steps": [], "room": room, "pop": pop, "fert": fert, "mat": mat}

static func _life(infos: Array, order: Array = []) -> CivLife:
	var l := CivLife.new()
	var idx: Array = order if not order.is_empty() else range(infos.size())
	for i in idx:
		l.add_civ(i, infos[i])
	l.finish(1234, 0)
	return l

static func _state(l: CivLife) -> String:
	return JSON.stringify(l.to_save())

# --- Determinism ------------------------------------------------------------------------------

## Same seed, two runs: identical daily states; ticking every tick == advance_to (same steps, same order).
func test_civ_life_deterministic_daily_states(t) -> void:
	var a = Sim.new()
	a.new_game(4242)
	var b = Sim.new()
	b.new_game(4242)
	var same := true
	for d in range(1, 31):
		a.civs.advance_to(d * DAY)
		b.civs.advance_to(d * DAY)
		same = same and _state(a.civs.life) == _state(b.civs.life)
	t.check(same, "30 daily states identical across two runs")
	t.check(a.civs.life.steps >= 30 * a.civs.civ_ids().size() - a.civs.civ_ids().size(), "every civ stepped once a day (%d steps)" % a.civs.life.steps)
	var p := _life([_info("A", 1000, 1, 60, 30), _info("B", 1800, 2, 200, 120, 70), _info("C", 2600, 0, 40, 20, 120)])
	var q := _life([_info("A", 1000, 1, 60, 30), _info("B", 1800, 2, 200, 120, 70), _info("C", 2600, 0, 40, 20, 120)])
	var col := Colony.new()
	var most := 0
	for tick in 3 * DAY:
		if tick >= p.next_due:
			var s0 := p.steps
			p.step(tick, col)
			most = maxi(most, p.steps - s0)
	q.advance_to(3 * DAY - 1, col)
	t.check(_state(p) == _state(q), "per-tick stepping == advance_to")
	t.check(most == 1, "no tick runs two civs' days (most in one tick: %d)" % most)

# --- Births, ageing, deaths -------------------------------------------------------------------

func test_civ_life_births_ageing_deaths_on_one_clock(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	s.civs.life.rain_override = 100
	var pop0 := {}
	for id in s.civs.civ_ids():
		pop0[id] = s.civs.life.pop_of(id)
	s.civs.advance_to(2 * YEAR)
	for id in s.civs.civ_ids():
		var c = s.civs.life.civ[id]
		t.check(int(c.born) > 0 and int(c.died) > 0, "civ %d: births %d, deaths %d (milli-people)" % [id, c.born, c.died])
		t.check(s.civs.life.pop_of(id) >= int(pop0[id]), "civ %d grows in good years: %d -> %d" % [id, pop0[id], s.civs.life.pop_of(id)])
	# children grow up in CHILD_YEARS; elders die of old age over ELDER_YEARS (same clock as the player)
	var l := _life([_info("Kids", 1000, 1, 400, 200), _info("Old", 9000, 1, 400, 150)])
	l.rain_override = 100
	l.civ[0].ch = 100000
	l.civ[0].ad = 100000
	l.civ[0].el = 0
	l.civ[1].ch = 0
	l.civ[1].ad = 50000
	l.civ[1].el = 100000
	var days := LC.ADULT_AGE_DAYS
	l.advance_to(days * DAY, Colony.new())
	var grown := int(l.civ[0].grown) / 1000
	t.check(grown >= 60 and grown <= 100, "most of 100 children grew up within %d days (%d, newborns included)" % [days, grown])
	# elders die at elders / elder_mean_days a day (the shared hazard's mean, OLD_AGE_HAZARD); 50 adults turn old too
	var m := LC.elder_mean_days()
	var want := 100.0 * (1.0 - pow(1.0 - 1.0 / m, days))
	var od := int(l.civ[1].old_deaths) / 1000
	t.check(m >= 20 and m <= 30, "mean elder span from the hazard: %d days (typical lifespan ~%d days)" % [m, LC.ELDER_AGE_DAYS + m])
	t.check(absf(od - want) <= 8.0, "elders die of old age on the shared clock: %d of 100 in %d days (want ~%.0f)" % [od, days, want])
	t.check(int(l.civ[0].born) > 0 and int(l.civ[1].aged) > 0, "births, and adults growing old")

# --- Famine with a cause -> decline -> emigrants ----------------------------------------------

func test_civ_life_famine_has_cause_and_sends_emigrants(t) -> void:
	var l := _life([_info("Dry", 1000, 1, 300, 150, 70)])
	l.rain_civ[0] = 15
	l.frontier = false                         # lane civlife: crisis migration only (frontier: test_civlife)
	var col := Colony.new()
	col.home = Vector2i(2400, 5000)            # 1400 tiles away: within PLAYER_MIGRATION_RANGE
	var fam := Fam.new()
	col.families = fam
	var pop0 := l.pop_of(0)
	l.advance_to(YEAR, col)
	var kinds := {}
	var famine_text := ""
	var harvest_text := ""
	for e in l.news:
		kinds[e[2]] = true
		if e[2] == "famine" and famine_text == "":
			famine_text = e[3]
		if e[2] == "harvest" and harvest_text == "":
			harvest_text = e[3]
	t.check(harvest_text.contains("rains failed"), "bad harvest says why: '%s'" % harvest_text)
	t.check(famine_text.begins_with("Famine in Dry:") and famine_text.contains("harvest failed"), "famine says why: '%s'" % famine_text)
	t.check(l.pop_of(0) < pop0 * 3 / 4, "famine year: population fell %d -> %d" % [pop0, l.pop_of(0)])
	t.check(int(l.civ[0].starved) > 0 and kinds.has("emigrants"), "people starved and emigrants left")
	t.check(not fam.got.is_empty() and String(fam.got[0].reason) == "famine", "a famine group reached the player's families (%d groups)" % fam.got.size())
	var s := l.summary(0, YEAR)
	t.check(String(s.cause) != "" and s.shortage.has("food"), "summary: cause line '%s', shortage %s" % [s.cause, s.shortage])

# --- Collapse -> ruins ------------------------------------------------------------------------

func test_civ_life_collapse_leaves_ruins(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var id: int = s.civs.civ_ids()[0]
	var c = s.civs.life.civ[id]
	var sid: int = s.civs.civs[id].capital
	var before: Dictionary = s.civs.layout(sid)
	s.civs.life.rain_civ[id] = 0
	c.ch = 1000
	c.ad = 5000
	c.el = 1500
	c.food = 0
	c.peak = 20000
	s.civs.advance_to(10 * DAY)
	t.check(not s.civs.life.alive(id), "a starving camp of 7 fell (pop %d)" % s.civs.life.pop_of(id))
	var lay: Dictionary = s.civs.layout(sid)
	var st: Dictionary = s.civs.settlement(sid)
	t.check(bool(lay.ruins) and int(lay.occupied) == 0 and lay.fields.is_empty() and lay.buildings.size() > 0, "layout: ruins, nothing lived in, buildings still stand (%d)" % lay.buildings.size())
	t.check(int(lay.key) != int(before.key), "ruins change the layout key")
	t.check(String(st.size_name) == "ruins" and String(st.line).contains("Ruins"), "settlement line: '%s'" % st.line)
	var fell := false
	for e in s.civs.news(48):
		fell = fell or (int(e.civ) == id and e.kind == "collapse" and String(e.text).contains("has fallen ("))
	t.check(fell, "collapse news with a cause")
	var p0: int = s.civs.life.civ[id].peak
	s.civs.advance_to(40 * DAY)
	t.check(int(s.civs.life.civ[id].peak) < p0 and s.civs.life.pop_of(id) == 0, "ruins crumble (peak %d -> %d), nobody comes back to life" % [p0, s.civs.life.civ[id].peak])

# --- Trade ------------------------------------------------------------------------------------

func test_civ_life_trade_moves_surplus_to_shortage_order_independent(t) -> void:
	for tech in [0, 2]:              # barter (stone age), coin (iron age)
		var infos := [_info("Hungry", 1000, tech, 300, 150, 60, 140), _info("Granary", 1600, tech, 300, 150, 130, 60), _info("Far", 9000, tech, 300, 150)]
		var runs: Array = []
		for order in [[0, 1, 2], [2, 1, 0]]:
			var l := _life(infos, order)
			l.rain_override = 100
			l.civ[0].food = 0
			l.civ[0].goods = 600000
			l.civ[1].food = 1500000
			l.civ[2].food = 1500000
			var f1 := int(l.civ[1].food)
			l.advance_to(DAY, Colony.new())
			runs.append([_state(l), int(l.civ[0].food), f1 - int(l.civ[1].food), l.trades, int(l.civ[0].partner)])
		var r: Array = runs[0]
		t.check(int(r[3]) > 0 and int(r[4]) == 1, "tech %d: Hungry traded with its neighbour Granary (trades %d, partner %d)" % [tech, r[3], r[4]])
		t.check(int(r[2]) > 0 and int(r[1]) > 0, "tech %d: food moved from surplus (-%d) to shortage (%d)" % [tech, r[2], r[1]])
		t.check(String(runs[0][0]) == String(runs[1][0]), "tech %d: same result whatever order the civs were added" % tech)

# --- Migration --------------------------------------------------------------------------------

## A famine group walks (distance-based time) to the player's families; accept_migrants' return value
## is honoured: the rest go to the next best destination or home.
func test_civ_life_migrants_travel_and_families_return_value_honoured(t) -> void:
	var l := _life([_info("Dry", 1000, 1, 300, 200, 70), _info("Roomy", 1500, 1, 900, 100)])
	l.rain_civ[0] = 10
	l.frontier = false                         # lane civlife: crisis migration only (frontier: test_civlife)
	var col := Colony.new()
	col.home = Vector2i(2800, 5000)
	var fam := Fam.new()
	fam.take = 3
	col.families = fam
	var launched := -1
	var arrive := -1
	var to_player: Dictionary = {}
	var tick := 0
	while tick < YEAR and fam.got.is_empty():
		tick = l.next_due
		l.step(tick, col)
		if launched < 0:
			for g in l.groups:
				if int(g.to) == CivLife.PLAYER:
					launched = tick
					arrive = int(g.arrive)
					to_player = g.duplicate(true)
	t.check(launched >= 0, "a group set off for the player")
	var walk := 1800 * DAY / CD.MIGRANT_TILES_PER_DAY
	t.check(arrive - launched == walk, "walk time from distance: %d ticks (want %d)" % [arrive - launched, walk])
	t.check(tick == arrive and not fam.got.is_empty(), "offered on arrival (tick %d, arrive %d)" % [tick, arrive])
	var g0: Dictionary = fam.got[0]
	var keys := g0.keys()
	keys.sort()
	t.check(keys == ["adults", "children", "elders", "from", "reason"], "group keys exactly the contract: %s" % [keys])
	t.check(int(g0.from) == 0 and String(g0.reason) == "famine", "from civ 0, reason famine")
	t.check(l.player_received == 3, "families took 3, life counted 3 (%d)" % l.player_received)
	var n := int(to_player.adults) + int(to_player.children) + int(to_player.elders)
	var rest := 0
	for g in l.groups:
		if int(g.gid) == int(to_player.gid):
			rest = int(g.adults) + int(g.children) + int(g.elders)
			t.check(int(g.to) == 1 or bool(g.home), "the refused walk on to Roomy or home (to %d, home %s)" % [g.to, g.home])
	t.check(rest == n - 3, "the other %d are still on the road (%d)" % [n - 3, rest])

func test_civ_life_no_families_no_player_migrants(t) -> void:
	for col in [BareColony.new(), Colony.new(), null]:
		var l := _life([_info("Dry", 1000, 1, 300, 200, 70)])
		l.rain_civ[0] = 10
		if col != null:
			col.home = Vector2i(1500, 5000)
		var to_player := 0
		var tick := 0
		while tick < YEAR:
			tick = l.next_due
			l.step(tick, col)
			for g in l.groups:
				if int(g.to) == CivLife.PLAYER:
					to_player += 1
		t.check(to_player == 0 and l.player_received == 0, "%s: no group heads to the player" % ("no colony" if col == null else ("no families property" if col is BareColony else "families = null")))
		t.check(int(l.civ[0].starved) > 0, "the famine still happened")

# --- Save / load mid-travel -------------------------------------------------------------------

func test_civ_life_save_load_mid_travel(t) -> void:
	var infos := [_info("Dry", 1000, 1, 300, 200, 70), _info("Roomy", 3500, 2, 900, 100)]
	var a := _life(infos)
	a.rain_civ[0] = 10
	var col := Colony.new()
	col.home = Vector2i(3000, 5000)
	col.families = Fam.new()
	while a.groups.is_empty():
		a.step(a.next_due, col)
	var at := a.next_due - 1
	var saved = JSON.parse_string(JSON.stringify(a.to_save()))
	var b := _life(infos)
	b.rain_civ[0] = 10
	t.check(b.from_save(saved), "life save loads")
	t.check(_state(a) == _state(b), "state identical after the JSON round trip (%d groups on the road)" % b.groups.size())
	var col_b := Colony.new()
	col_b.home = col.home
	col_b.families = Fam.new()
	a.advance_to(at + 20 * DAY, col)
	b.advance_to(at + 20 * DAY, col_b)
	t.check(_state(a) == _state(b), "20 days later: identical (saved mid-travel)")
	t.check(JSON.stringify(col.families.got) == JSON.stringify(col_b.families.got), "the same groups reached the player (%d)" % col.families.got.size())
	# through the sim's own save (key "civs", life inside; no version bump)
	var s = Sim.new()
	s.new_game(77)
	s.civs.advance_to(6 * DAY)
	s.tick = 6 * DAY + 1
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(_state(s.civs.life) == _state(s2.civs.life) and s2.civs.next_due == s.civs.next_due, "sim save/load keeps every civ's life")

# --- The sim calls it -------------------------------------------------------------------------

func test_civ_life_sim_step_runs_due_days(t) -> void:
	var s = Sim.new()
	s.new_game(77)
	var due: int = s.civs.next_due
	t.check(due > 0 and due < DAY, "first civ day is due within the first game day (%d)" % due)
	s.tick = due - 1
	var st0: int = s.civs.life.steps
	s.step()
	t.check(s.civs.life.steps == st0, "nothing before it is due")
	s.step()
	t.check(s.civs.life.steps == st0 + 1 and s.civs.next_due > due, "sim.step ran exactly one civ day")
	var sm: Dictionary = s.civs.summary(s.civs.civ_ids()[0])
	for k in ["pop", "children", "adults", "elders", "food", "goods", "surplus", "shortage", "wealth", "stability", "mood", "cause", "prices", "events"]:
		t.check(sm.has(k), "summary has %s" % k)
	var pr: Dictionary = s.civs.prices(s.civs.civ_ids()[0])
	t.check(int(pr.food) > 0 and int(pr.goods) > 0, "prices: %s" % [pr])

# --- Cost with 50 civs ------------------------------------------------------------------------

## Budget (lane brief): ~30 us per tick averaged, no single tick over 1 ms from civs, with 50 civs.
func test_civ_life_50_civs_within_budget(t) -> void:
	# Two identical (deterministic) runs; a tick's cost = the cheaper of its two runs, so one OS hiccup on a
	# busy machine does not count as the sim's cost. Both runs' raw worst ticks are printed too.
	var r1 := _run_50()
	var r2 := _run_50()
	var a1: Array = r1.times
	var a2: Array = r2.times
	var worst := 0
	var times: Array = []
	for i in a1.size():
		var dt := mini(int(a1[i]), int(a2[i]))
		worst = maxi(worst, dt)
		times.append(dt)
	times.sort()
	var avg := minf(float(r1.total), float(r2.total)) / float(r1.ticks)
	print("  [civ_life] 50 civs, %d ticks: avg %.2f us/tick, worst tick %d us (raw worst %d / %d), step p50 %d p90 %d p99 %d, %d civ-days, %d trades, %d groups" % [
		r1.ticks, avg, worst, r1.worst, r2.worst, times[times.size() / 2], times[times.size() * 9 / 10], times[times.size() * 99 / 100], r1.steps, r1.trades, r1.groups])
	t.check(int(r1.state_hash) == int(r2.state_hash), "the two runs are identical")
	t.check(int(r1.steps) >= 50 * 4 - 50, "every civ stepped daily (%d)" % r1.steps)
	t.check(avg <= 30.0, "average %.2f us per tick (budget 30)" % avg)
	t.check(worst <= 1000, "worst tick %d us (budget 1000)" % worst)

func _run_50() -> Dictionary:
	var l := CivLife.new()
	for i in 50:
		l.add_civ(i, {"name": "C%d" % i, "x": 1000 + (i % 10) * 1400, "y": 2000 + (i / 10) * 1400, "tech0": i % 5,
			"tech_steps": [], "room": 100 + (i * 37) % 900, "pop": 40 + (i * 53) % 500, "fert": 60 + (i * 7) % 70, "mat": 50 + (i * 11) % 90})
	l.finish(99, 0)
	for i in range(0, 50, 3):
		l.rain_civ[i] = 20                     # a third in drought: famine, trade, migration all run
	var col := Colony.new()
	col.home = Vector2i(5000, 3000)
	col.families = Fam.new()
	var ticks := 4 * DAY
	var worst := 0
	var times: Array = []
	var t0 := Time.get_ticks_usec()
	for tick in ticks:
		if tick >= l.next_due:
			var a := Time.get_ticks_usec()
			l.step(tick, col)
			var dt := Time.get_ticks_usec() - a
			worst = maxi(worst, dt)
			times.append(dt)
	var total := Time.get_ticks_usec() - t0
	return {"times": times, "total": total, "ticks": ticks, "worst": worst, "steps": l.steps, "trades": l.trades,
		"groups": l._gid, "state_hash": _state(l).hash()}
