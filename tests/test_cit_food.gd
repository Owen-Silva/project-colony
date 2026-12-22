extends RefCounted
## Lane cit-food: late citizens games ran the public food to ~0 (diag seed 7 Chill: public food 7, crew 1/3 at pay 13)
## because the crew auto fill (host_colony._staff_step) put free crew at the emptiest public job, food or not. Now,
## while the public food is under FOOD_DAYS days of the crew's pay (food_low), food jobs fill first, one crew member a
## step moves from another public job to an open food job, a site never takes anyone back from a food job, and free
## crew with no site to serve gather food by hand. Pure tests on the real Sim with citizens on, plus a lockstep pair.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Families = preload("res://sim/families.gd")

const SEED := 41
var _keep: Array = []

func _world(seed := SEED):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	_keep.append(s)
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	for i in 3:
		s.step()
	return s

func _host(s):
	return s.colony.cit_host

## Exactly n crew (the landing's volunteers first, then adults by ascending id), the landing's public jobs emptied and
## held at 0, every public site finished (no site open: staff_keep 0) unless keep_sites.
func _crew(s, n: int, keep_sites := false) -> Array:
	var c = s.colony
	var cit = c.cit
	if not keep_sites:
		for b in c.buildings:
			if not b.done and int(b.get("own", 0)) == 0:
				c.debug_complete(int(b.id))
	for b in c.buildings:          # the landing's public jobs held at 0 (Owen's count): only the test's own fill
		if b.done and int(b.get("own", 0)) == 0:
			c.cit_host.held[int(b.id)] = 0
			if int(b.workers) > 0:
				c.set_workers(int(b.id), 0)
	var out: Array = []
	for aid in cit.crew_ids():
		out.append(int(aid))
	var adults: Array = []
	for a in c.agents:
		if int(a.get("hh", 0)) != 0 and Families.can_work(a) and int(a.b) == 0 and int(a.get("gov", 0)) == 0:
			adults.append(int(a.id))
	adults.sort()
	cit.gov.crew_slots = maxi(int(cit.gov.crew_slots), n)
	for aid in adults:
		if out.size() >= n:
			break
		cit.set_job(aid, DC.Job.CREW, 0)
		out.append(aid)
	cit.gov.crew_slots = n         # trimming below: no free place offered round (Citizens._crew_call)
	while out.size() > n:
		cit.set_job(int(out.pop_back()), DC.Job.NONE, 0)
	out.sort()
	return out

## A public building of `kind` near the landing; finished unless `site`.
func _build(s, kind: String, site := false) -> int:
	var h: Vector2i = s.colony.home
	for r in range(4, 30):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.colony.placement_error(kind, p.x, p.y) == "":
					var id: int = s.colony.place(kind, p.x, p.y)
					if id > 0:
						if not site:
							s.colony.debug_complete(id)
						return id
	return 0

## Public food set to `food` units of berries (no meat, no bread).
func _pub_food(s, food: int) -> void:
	var cit = s.colony.cit
	for r in Defs.FOOD_EAT_ORDER:
		cit.pub[int(r)] = 0
	cit.pub[Defs.Res.FOOD] = food

## Lane cit-idle3: the public food's income (gov.food_income: the last two whole days), so "food fine" is fine by the
## income too (a fresh world has none, and idle_mode bit 64 reads no income as public food short).
func _income(s, per_day: int) -> void:
	s.colony.cit.gov.food_in = PackedInt32Array([0, per_day, per_day])

func _workers(s, bid: int) -> int:
	return int(s.colony.building(bid).workers)

func _step(s) -> void:
	var h = _host(s)
	h._staff_step(h.STAFF_TICKS - 1)

func test_food_low_threshold(t) -> void:
	var s = _world()
	var h = _host(s)
	var crew := _crew(s, 3)
	s.colony.cit.gov.crew_pay = 5
	var bill: int = crew.size() * 5 * h.FOOD_DAYS
	_pub_food(s, bill - 1)
	t.check(h.food_low(), "public food one under %d days of pay (%d): low" % [h.FOOD_DAYS, bill])
	_pub_food(s, bill)
	t.check(not h.food_low(), "public food at %d days of pay: not low" % h.FOOD_DAYS)
	_pub_food(s, 0)
	s.colony.cit.pub[Defs.Res.BREAD] = bill
	t.check(not h.food_low(), "bread counts as public food (every edible good, in units)")
	s.colony.cit.gov.crew_pay = 0
	_pub_food(s, 0)
	t.check(not h.food_low(), "no pay: never low")

func test_food_jobs_fill_first_when_low(t) -> void:
	for low in [false, true]:
		var s = _world()
		var crew := _crew(s, 3)
		var saw := _build(s, "sawmill")
		var farm := _build(s, "farm")
		if crew.size() < 3 or saw == 0 or farm == 0:
			t.check(false, "setup: crew %d, sawmill %d, farm %d" % [crew.size(), saw, farm])
			return
		s.colony.cit.gov.crew_pay = 5
		_pub_food(s, 0 if low else 1000)
		_income(s, 0 if low else 1000)
		t.check(_host(s).food_low() == low, "food_low %s as set" % low)
		_step(s)
		if low:
			t.check(_workers(s, farm) == 2 and _workers(s, saw) == 1,
				"low food: the farm fills first (farm %d, sawmill %d)" % [_workers(s, farm), _workers(s, saw)])
		else:
			t.check(_workers(s, saw) == 2 and _workers(s, farm) == 1,
				"food fine: fewest workers then older, as before (sawmill %d, farm %d)" % [_workers(s, saw), _workers(s, farm)])

## Lane cit-idle3 (idle_mode bit 64): the public food above food_low's line but unable to pay one more crew place (no
## income here): free crew go to the public food jobs that pay for themselves first; nobody is moved for it. Bit 64
## off: the old fill (fewest workers, then the older building).
func test_food_short_fills_paying_food_jobs_first(t) -> void:
	for on in [true, false]:
		var s = _world()
		var crew := _crew(s, 3)
		var saw := _build(s, "sawmill")
		var farm := _build(s, "farm")
		if crew.size() < 3 or saw == 0 or farm == 0:
			t.check(false, "setup: crew %d, sawmill %d, farm %d" % [crew.size(), saw, farm])
			return
		var h = _host(s)
		if not on:
			s.colony.cit.idle_mode &= ~64
		s.colony.cit.gov.crew_pay = 5
		_pub_food(s, 1000)
		_income(s, 0)
		t.check(not h.food_low() and h.pub_food_short(), "reserve fine, no income: short, not low")
		t.check(h._food_pays(s.colony.building(farm)), "a farm pays for its worker at pay 5")
		_step(s)
		if on:
			t.check(_workers(s, farm) == 2 and _workers(s, saw) == 1,
				"short: the paying farm fills first (farm %d, sawmill %d)" % [_workers(s, farm), _workers(s, saw)])
		else:
			t.check(_workers(s, saw) == 2 and _workers(s, farm) == 1,
				"bit 64 off: the old fill (sawmill %d, farm %d)" % [_workers(s, saw), _workers(s, farm)])

func test_one_moves_to_food_a_step_and_pins_stay(t) -> void:
	var s = _world(SEED + 1)
	var c = s.colony
	var crew := _crew(s, 3)
	var saw := _build(s, "sawmill")
	var quarry := _build(s, "woodcutter")
	var farm := _build(s, "farm")
	if crew.size() < 3 or saw == 0 or quarry == 0 or farm == 0:
		t.check(false, "setup: crew %d, sawmill %d, woodcutter %d, farm %d" % [crew.size(), saw, quarry, farm])
		return
	c.cit.gov.crew_pay = 5
	c.set_workers(saw, 2)
	c.set_workers(quarry, 1)
	t.check(_workers(s, saw) == 2 and _workers(s, quarry) == 1, "setup: everyone at a job")
	_pub_food(s, 0)
	_step(s)
	t.check(_workers(s, farm) == 1 and _workers(s, saw) == 1 and _workers(s, quarry) == 1,
		"low food, none free: one moves from the busiest other job to the farm (farm %d, sawmill %d, woodcutter %d)"
		% [_workers(s, farm), _workers(s, saw), _workers(s, quarry)])
	_step(s)
	t.check(_workers(s, farm) == 2, "the next step moves one more (farm %d)" % _workers(s, farm))
	_step(s)
	t.check(_workers(s, farm) == 2 and _workers(s, saw) + _workers(s, quarry) == 1,
		"farm full: nobody else moves (sawmill %d, woodcutter %d)" % [_workers(s, saw), _workers(s, quarry)])
	# a pinned crew member (Owen's cit_post) is never the one moved
	var s2 = _world(SEED + 1)
	var c2 = s2.colony
	var crew2 := _crew(s2, 2)
	var saw2 := _build(s2, "sawmill")
	var farm2 := _build(s2, "farm")
	if crew2.size() < 2 or saw2 == 0 or farm2 == 0:
		t.check(false, "setup 2")
		return
	c2.cit.gov.crew_pay = 5
	for aid in crew2:
		t.check(String(c2.cit.apply_command({"type": "cit_post", "tick": s2.tick, "aid": aid, "bid": saw2})) == "",
			"crew %d posted to the sawmill" % aid)
	_pub_food(s2, 0)
	_step(s2)
	t.check(_workers(s2, saw2) == 2 and _workers(s2, farm2) == 0, "pinned crew stay at their post even when food is low")

func test_site_never_takes_from_food_when_low(t) -> void:
	for low in [true, false]:
		var s = _world(SEED + 2)
		var crew := _crew(s, 2)
		var farm := _build(s, "farm")
		if crew.size() < 2 or farm == 0:
			t.check(false, "setup: crew %d, farm %d" % [crew.size(), farm])
			return
		s.colony.cit.gov.crew_pay = 5
		s.colony.set_workers(farm, 2)
		var site := _build(s, "quarry", true)
		t.check(site > 0 and _host(s).staff_keep() >= 1, "a public site is open")
		_pub_food(s, 0 if low else 1000)
		_income(s, 0 if low else 1000)
		_step(s)
		if low:
			t.check(_workers(s, farm) == 2, "low food: the farm keeps both (farm %d)" % _workers(s, farm))
		else:
			t.check(_workers(s, farm) == 1, "food fine: the farm gives one back for the site, as before (farm %d)"
				% _workers(s, farm))

func test_free_crew_gather_food_when_low(t) -> void:
	var s = _world(SEED + 3)
	var h = _host(s)
	var crew := _crew(s, 2)
	if crew.size() < 2 or h._public_site_open():
		t.check(false, "setup: crew %d, site open %s" % [crew.size(), h._public_site_open()])
		return
	s.colony.cit.gov.crew_pay = 5
	_pub_food(s, 1000)
	t.check(h._crew_gather() != Defs.Res.FOOD, "food fine, no site: not berries (got %d)" % h._crew_gather())
	_pub_food(s, 0)
	t.check(h._crew_gather() == Defs.Res.FOOD, "food low, no site: free crew pick berries for the public")

## Lane econ-levels: hired against a food shortage, the free crew all searched round the crate and shared its one dry
## mark, so they stood still once those berries were picked. After the charter they go on near their own home, at the
## crew's pace; before the charter (food by the home is the family's) and with the home's berries gone too, they do not.
func test_crew_picks_by_home_when_the_crate_is_dry(t) -> void:
	var s = _world(SEED + 3)
	var h = _host(s)
	var cit = s.colony.cit
	var crew := _crew(s, 2)
	var a = s.colony.agent(int(crew[0])) if crew.size() > 0 else null
	var bid := _build(s, "shelter")
	if a == null or bid <= 0:
		t.check(false, "setup: crew %d, shelter %d" % [crew.size(), bid])
		return
	var hid := int(a.hh)
	s.colony.building(bid)["own"] = hid
	cit.hh.home[hid] = bid
	a.task = {}
	cit.mark_dry(0, Defs.Res.FOOD, Defs.DAY_TICKS, false)
	t.check(not h._crew_food_home(a) and a.task.is_empty(), "before the charter: not the family's berries")
	cit.chartered = true
	t.check(h._crew_hand(a, Defs.Res.FOOD), "the crate is dry: the crew member still finds work")
	var tk := int(a.task.get("t", -1))
	t.check(tk >= 0 and s.world.tile(tk % Defs.WORLD_W, tk / Defs.WORLD_W) == Defs.Terrain.BUSH, "and it is berries, got %s" % str(a.task))
	t.check(not a.task.has("cm"), "at the crew's pace, as round the crate")
	if tk < 0:
		return
	var c = s.colony
	c._arrive(a)
	a.work = 0
	c._work(a)
	t.check(a.carry == Defs.Res.FOOD and a.co == 0, "the crew carries public berries")
	c._end(a)
	var bed: Dictionary = c._new_building("nitre_bed", c.home.x + 30, c.home.y)
	bed.done = true
	bed.workers = 1
	c._add_building(bed)
	var incoming: int = c.storage_incoming
	c.storage_incoming += c.storage_free()
	c._think_carrying(a)
	t.check(a.task.get("to", -1) == bed.id, "with full stores the public nitre bed takes the berries")
	c._abort(a)
	c.storage_incoming = incoming
	cit.mark_dry(hid, Defs.Res.FOOD, Defs.DAY_TICKS, false)
	t.check(not h._crew_food_home(a) and a.task.is_empty(), "none by the home either: no berries")

## Lockstep: two machines, the same setup, the same steps: the same people at the same jobs, the same canonical state.
func test_food_first_lockstep_pair(t) -> void:
	var picks: Array = []
	var canon: Array = []
	for m in 2:
		var s = _world(SEED + 4)
		var crew := _crew(s, 4)
		var saw := _build(s, "sawmill")
		var farm := _build(s, "farm")
		var forager := _build(s, "forager")
		s.colony.cit.gov.crew_pay = 7
		s.colony.set_workers(saw, 2)
		_pub_food(s, 3)
		for k in 4:
			_step(s)
		var row: Array = []
		for aid in crew:
			row.append([aid, int(s.colony.agent(aid).b)])
		row.append([saw, farm, forager])
		picks.append(row)
		canon.append(var_to_str(_host(s).canonical()))
	t.check(str(picks[0]) == str(picks[1]), "same picks on both machines: %s" % str(picks[0]))
	t.check(canon[0] == canon[1], "same canonical state on both machines")
