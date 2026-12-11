extends RefCounted
## Lane cit-herd (Owen: "every family won't have a farm", they buy from each other's businesses): before, every family
## reviewed the same market shortage, scored the same business the same, and planned it at once (nine "Family N plans
## a sawmill" on one screen), and every family built its own farm or forager to feed itself. Now a business opens only
## for a gap the town's pipeline (built, under construction, planned by another family) cannot cover, one open plan
## per kind, and food is a business like any other, with a starvation guard: food short and no food building at all,
## planned or built, starts one at once. Pure tests on the host stub (choices internals driven directly), plus a
## 15-minute lockstep pair that also checks the one-plan-per-kind invariant every second. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")

const FOOD := Defs.Res.FOOD
const PLANKS := Defs.Res.PLANKS
const STONE := Defs.Res.STONE

func _colony(seed: int = 1) -> Array:
	var host = HostStub.new(seed, 1, {})
	var cit = Citizens.new()
	cit.setup(host, seed, 1)
	host.attach(cit)
	cit.form_landing(host.landing_groups())
	for h in cit.hh.ids():
		if cit.hh.plan_state[h] != DC.Plan.NONE:
			cit._end_plan(h, "test reset")
	return [host, cit]

## Last market day's shortage rows, as Citizens._mk_finish leaves them: [good, wanted, offered].
func _market(cit, rows: Array, days: int) -> void:
	cit._short = rows
	cit.short_days.fill(0)
	for row in rows:
		cit.short_days[int(row[0])] = days

## Would household hid's next project choice open `kind` (making good `out`) under coordinated entry?
func _probe(cit, hid: int, kind: String, out: int) -> bool:
	var ch = cit.ch
	ch._c = cit
	ch.hid = hid
	ch._pipeline(0)           # tick 0: no family's siting failure is open
	var ok: bool = ch._entry_open(kind, out)
	ch._c = null
	return ok

func _cover_of(kind: String, n: int) -> int:
	return n * int(DC.UNITS_DAY[kind][1]) * DC.ENTRY_HANDS * DC.ENTRY_COVER_DAYS

func _place_done(host, kind: String, owner: int) -> int:
	var p: Vector2i = host.free_spot(kind, host.cit_center())
	if p.x < 0:
		return 0
	return host.place_done(kind, p.x, p.y, owner)

func _open_plans(cit, kind: String) -> int:
	var n := 0
	for h in cit.hh.ids():
		if cit.hh.plan_state[h] != DC.Plan.NONE and cit.hh.plan_kind[h] == kind:
			n += 1
	return n

func test_herd_entry_needs_gap_over_cover(t) -> void:
	var pair := _colony(1)
	var host = pair[0]
	var cit = pair[1]
	var ids: PackedInt32Array = cit.hh.ids()
	t.check(ids.size() >= 2, "landing has at least two households (%d)" % ids.size())
	if ids.size() < 2:
		return
	var h1: int = ids[0]
	t.check(cit.kind_count("sawmill") == 0, "no sawmill at landing")
	_market(cit, [[PLANKS, 500, 0]], DC.SHORT_DAYS_FOR_BUILD - 1)
	t.check(not _probe(cit, h1, "sawmill", PLANKS), "planks short one market day too few: no sawmill yet")
	_market(cit, [[PLANKS, 500, 0]], DC.SHORT_DAYS_FOR_BUILD)
	t.check(_probe(cit, h1, "sawmill", PLANKS), "planks short %d days, gap 500, nothing built: sawmill opens" % DC.SHORT_DAYS_FOR_BUILD)
	_market(cit, [], 0)
	t.check(not _probe(cit, h1, "sawmill", PLANKS), "no planks gap: no sawmill")
	# A public sawmill stocks the public store, not the market (households only trade there): it covers nothing.
	var pub := _place_done(host, "sawmill", 0)
	t.check(pub > 0 and cit.kind_count("sawmill") == 1 and cit.own_kind_count("sawmill") == 0,
		"a public sawmill is indexed but owned by no family (%d, own %d)" % [cit.kind_count("sawmill"), cit.own_kind_count("sawmill")])
	_market(cit, [[PLANKS, 500, 0]], DC.SHORT_DAYS_FOR_BUILD)
	t.check(_probe(cit, h1, "sawmill", PLANKS), "a public sawmill does not cover the market's planks gap: a family's opens")
	var saw := _place_done(host, "sawmill", ids[1])
	t.check(saw > 0 and cit.own_kind_count("sawmill") == 1, "a family's finished sawmill counts in the pipeline (%d)" % cit.own_kind_count("sawmill"))
	var cover := _cover_of("sawmill", 1)
	_market(cit, [[PLANKS, cover + 40, 40]], 3)
	t.check(not _probe(cit, h1, "sawmill", PLANKS), "gap %d = what one sawmill covers: no second sawmill" % cover)
	_market(cit, [[PLANKS, cover + 41, 40]], 3)
	t.check(_probe(cit, h1, "sawmill", PLANKS), "gap %d outgrows one sawmill: a second may open" % (cover + 1))

func test_herd_one_open_plan_per_kind(t) -> void:
	var pair := _colony(1)
	var cit = pair[1]
	var ids: PackedInt32Array = cit.hh.ids()
	if ids.size() < 3:
		t.check(false, "landing has at least three households (%d)" % ids.size())
		return
	var h1: int = ids[0]
	var h2: int = ids[1]
	_market(cit, [[STONE, 9000, 0], [PLANKS, 9000, 0]], 3)
	for st in [DC.Plan.SITING, DC.Plan.SUPPLYING, DC.Plan.BUILDING]:
		cit.hh.plan_kind[h2] = "sawmill"
		cit.hh.plan_state[h2] = st
		t.check(not _probe(cit, h1, "sawmill", PLANKS),
			"another family's sawmill plan (%s) is open: no second sawmill however big the gap" % DC.PLAN_NAMES[st])
		t.check(_probe(cit, h1, "quarry", STONE), "a different kind still opens (%s)" % DC.PLAN_NAMES[st])
		t.check(_probe(cit, h2, "sawmill", PLANKS), "the chooser never counts itself")
	cit.hh.plan_kind[h2] = ""
	cit.hh.plan_state[h2] = DC.Plan.NONE
	t.check(_probe(cit, h1, "sawmill", PLANKS), "plan gone: the sawmill is open again")
	# A forager being sited covers food for the farm check: same good, other kind.
	cit.hh.plan_kind[h2] = "forager"
	cit.hh.plan_state[h2] = DC.Plan.SITING
	var cover := _cover_of("forager", 1)
	_market(cit, [[FOOD, cover, 0]], 3)
	t.check(not _probe(cit, h1, "farm", FOOD), "a forager being sited covers a %d food gap: no farm" % cover)
	_market(cit, [[FOOD, cover + 1, 0]], 3)
	t.check(_probe(cit, h1, "farm", FOOD), "a food gap past the forager's %d: a farm may open" % cover)

## The starvation guard: food short, no farm or forager anywhere (built, being built or planned): the first family
## to choose opens one, ahead of the project limit; the next family does not open a second.
func test_herd_starvation_guard_starts_exactly_one(t) -> void:
	var pair := _colony(3)
	var cit = pair[1]
	var ids: PackedInt32Array = cit.hh.ids()
	t.check(cit.own_kind_count("farm") + cit.own_kind_count("forager") == 0, "no family food business at landing")
	_market(cit, [[FOOD, 30, 0]], 1)
	var ch = cit.ch
	var food_plans := 0
	var first_why := ""
	for h in ids:
		ch._c = cit
		ch._snapshot(h)
		ch._needs(-1)
		ch._values()
		ch.home_bid = maxi(ch.home_bid, 1)    # housed, so the home step is skipped: only food and businesses
		ch.beds = 99
		ch.want = 0
		var started: bool = ch._choose_project(0)
		ch._c = null
		if started and DC.FOOD_KINDS.has(cit.hh.plan_kind[h]):
			food_plans += 1
			if first_why == "":
				first_why = cit.hh.plan_reason[h]
	t.check(food_plans == 1, "food short with no food building: exactly one family opens one (%d)" % food_plans)
	t.check(first_why.begins_with("nobody farms"), "the reason says why: %s" % first_why)

## Food follows what the town eats (lane cit-herd, choices._food_entry_open): food short two market days running with a
## gap the pipeline covers, the forager the guard opened is not enough for the town's daily eating, so a farm opens
## (the forager's own plan is still open, so not a second forager), skipping the project limit, and then no third: one
## open plan per kind. With the town's need covered by finished farms, nothing more opens.
func test_herd_food_follows_town_eating(t) -> void:
	var pair := _colony(3)
	var host = pair[0]
	var cit = pair[1]
	var ids: PackedInt32Array = cit.hh.ids()
	_market(cit, [[FOOD, 10, 0]], DC.SHORT_DAYS_FOR_BUILD)
	var ch = cit.ch
	var kinds := []
	var whys := []
	for h in ids:
		ch._c = cit
		ch._snapshot(h)
		ch._needs(-1)
		ch._values()
		ch.home_bid = maxi(ch.home_bid, 1)
		ch.beds = 99
		ch.want = 0
		var started: bool = ch._choose_project(0)
		if started and DC.FOOD_KINDS.has(cit.hh.plan_kind[h]):
			kinds.append(cit.hh.plan_kind[h])
			whys.append(cit.hh.plan_reason[h])
		ch._c = null
	t.check(kinds == ["forager", "farm"], "the guard's forager, then one farm for the town's eating: %s" % [kinds])
	t.check(whys.size() == 2 and str(whys[1]).contains("the town eats"), "the farm says why: %s" % [whys])
	# Covered: every open plan ended, finished family farms enough for the town's need, and no food business opens.
	for h in ids:
		if cit.hh.plan_state[h] != DC.Plan.NONE:
			cit._end_plan(h, "test reset")
	ch._c = cit
	ch.hid = ids[0]
	var need: int = ch._town_need_day()
	ch._c = null
	var per: int = int(DC.UNITS_DAY["farm"][1]) * DC.ENTRY_HANDS
	var n := 0
	while n * per * 100 < need * DC.FOOD_ENTRY_PCT and n < ids.size():
		if _place_done(host, "farm", ids[ids.size() - 1 - n]) == 0:
			break
		n += 1
	t.check(n > 0 and n * per * 100 >= need * DC.FOOD_ENTRY_PCT, "%d family farms cover the town's %d meals a day" % [n, need])
	var more := 0
	for i in ids.size() - n:
		ch._c = cit
		ch._snapshot(ids[i])
		ch._needs(-1)
		ch._values()
		ch.home_bid = maxi(ch.home_bid, 1)
		ch.beds = 99
		ch.want = 0
		if ch._choose_project(0) and DC.FOOD_KINDS.has(cit.hh.plan_kind[ids[i]]):
			more += 1
		ch._c = null
	t.check(more == 0, "covered, no family opens another food business (%d)" % more)

## A family's own finished business keeps a day of its output for sale: the good holds its sale value up to that
## stock (not just SURPLUS_KEEP) while the market is short of it; a family without the business holding the same
## amount values it at nothing (it sells it all).
func test_herd_sell_cap_keeps_a_day_for_sale(t) -> void:
	var pair := _colony(1)
	var host = pair[0]
	var cit = pair[1]
	var ids: PackedInt32Array = cit.hh.ids()
	var h1: int = ids[0]
	var h2: int = ids[1]
	var saw := _place_done(host, "sawmill", h1)
	t.check(saw > 0, "sawmill placed for family %d" % h1)
	var cap: int = int(host.cit_building(saw).get("cap", 0))
	var day: int = int(DC.UNITS_DAY["sawmill"][1]) * cap
	var held := maxi(DC.SURPLUS_KEEP, day / 2)
	cit.hh.add_claim(h1, PLANKS, held)
	cit.hh.add_claim(h2, PLANKS, held)
	_market(cit, [[PLANKS, 500, 0]], 1)
	var ch = cit.ch
	ch.value_snapshot(cit, h1)
	t.check(ch.sell_cap[PLANKS] == day, "sale stock = a day of the sawmill (%d = %d)" % [ch.sell_cap[PLANKS], day])
	var v_owner: int = ch.v[PLANKS]
	ch.value_snapshot(cit, h2)
	t.check(ch.sell_cap[PLANKS] == 0, "no business, no sale stock")
	var v_other: int = ch.v[PLANKS]
	t.check(v_owner > 0 and v_other == 0, "%d planks: the sawmill family keeps them for sale (%d vp), the other sells (%d vp)" % [held, v_owner, v_other])

## Two runs of the same seed step in lockstep for 15 game minutes: never two open plans of one business kind, and the
## same canonical state and plan history on both.
func test_herd_lockstep_pair_no_herding(t) -> void:
	var a := _colony(7)
	var b := _colony(7)
	var ticks := 30 * 60 * 15
	var worst := 0
	var worst_kind := ""
	var food_seen := false
	var short_at := -1               # first sampled tick food was short at market (the starvation guard's trigger)
	var hist_a: Array = []
	var hist_b: Array = []
	for tk in ticks:
		a[0].step(tk)
		a[1].step(tk)
		b[0].step(tk)
		b[1].step(tk)
		if tk % 30 != 0:
			continue
		for kind in DC.BUSINESS_KINDS:
			var n := _open_plans(a[1], kind)
			if n > worst:
				worst = n
				worst_kind = kind
		if a[1].own_kind_count("farm") + a[1].own_kind_count("forager") + _open_plans(a[1], "farm") + _open_plans(a[1], "forager") > 0:
			food_seen = true
		if short_at < 0 and a[1].short_days[FOOD] > 0:
			short_at = tk
		if tk % 1800 == 0:
			for pr in [[a[1], hist_a], [b[1], hist_b]]:
				var row: Array = []
				for h in pr[0].hh.ids():
					row.append("%d:%s:%d" % [h, pr[0].hh.plan_kind[h], pr[0].hh.plan_state[h]])
				pr[1].append(str(row))
	t.check(worst <= 1, "never two open plans of one business kind (worst %d, %s)" % [worst, worst_kind])
	# Once food is short at market a family's food business follows (the guard, or entry): allow two minutes of reviews.
	t.check(food_seen or short_at < 0 or short_at > ticks - 3600,
		"food short at market from tick %d: a family's food business was planned or built (seen %s)" % [short_at, food_seen])
	t.check(hist_a.size() == 15 and str(hist_a) == str(hist_b), "same plan history on both machines (%d samples)" % hist_a.size())
	var ha: String = JSON.stringify(a[1].canonical()).sha256_text()
	var hb: String = JSON.stringify(b[1].canonical()).sha256_text()
	t.check(ha == hb, "same canonical state on both machines (%s)" % ha.substr(0, 12))
	var built := PackedStringArray()
	for kind in DC.BUSINESS_KINDS:
		built.append("%s=%d" % [kind, a[1].own_kind_count(kind)])
	print("CITHERD lockstep seed 7 15 min: %s worst=%d food_short_at=%d food_seen=%s own %s" % [ha.substr(0, 12), worst,
		short_at, food_seen, " ".join(built)])

## Food is a market good like any other: past the family's keep (need_2d), hand food is worth its surplus value only
## while food was short at the last market day, and only up to SURPLUS_KEEP meals past the keep (then it rests).
func test_herd_spare_food_sells_while_short(t) -> void:
	var pair := _colony(1)
	var cit = pair[1]
	var h: int = cit.hh.ids()[0]
	var ch = cit.ch
	_market(cit, [], 0)
	ch.value_snapshot(cit, h)
	var top: int = ch.need_2d + 5 - ch.held_meals
	if top > 0:
		cit.hh.add_claim(h, FOOD, top)
	ch.value_snapshot(cit, h)
	t.check(ch.held_meals >= ch.need_2d and ch.held_meals < ch.need_2d + DC.SURPLUS_KEEP and ch.sell_cap[FOOD] == 0,
		"no food business, %d meals held, keep %d" % [ch.held_meals, ch.need_2d])
	t.check(ch.v[FOOD] == 0, "food not short at market: food past the keep is worth nothing (%d vp)" % ch.v[FOOD])
	_market(cit, [[FOOD, 100, 0]], 1)
	ch.value_snapshot(cit, h)
	t.check(ch.v[FOOD] > 0, "food short at market: hand food past the keep sells (%d vp)" % ch.v[FOOD])
	cit.hh.add_claim(h, FOOD, DC.SURPLUS_KEEP)
	ch.value_snapshot(cit, h)
	t.check(ch.v[FOOD] == 0, "%d meals, %d past the keep: enough to sell, it rests (%d vp)" % [ch.held_meals,
		ch.held_meals - ch.need_2d, ch.v[FOOD]])
