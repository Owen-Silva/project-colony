extends RefCounted
## Lane hh-index: who belongs to which family, for people who are out of colony.agents when the world is saved
## (soldiers in c.mil, letter carriers). The family's saved member list is the truth: a loaded world must know them,
## and whoever comes home must carry the family he belongs to. h = the world that kept running, l = the loaded one.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const CA = preload("res://sim/colony_army.gd")
const Lockstep = preload("res://net/lockstep.gd")
const FT = preload("res://tests/test_first_turn.gd")
const TL = preload("res://tests/test_letters.gd")
const Walk = preload("res://tests/mirror_walk.gd")

const FOOD := Defs.Res.FOOD
const LARDER := 40           # food each test family has at home

var _bar := 0                # the barracks of the last _town

# --- setting up ---------------------------------------------------------------------------------------------

## A town of families (FT._families) with a barracks and food in the public store.
func _town(t, start := ""):
	var s = FT._load(FT._families(start))
	_bar = FT._built(s.colony, "barracks")
	t.check(_bar > 0, "set-up: a barracks stands")
	_give(s.colony, 0, 200)
	return s

## n food for family hid (0 = the public store).
static func _give(c, hid: int, n: int) -> void:
	if hid > 0:
		c.cit.hh.add_claim(hid, FOOD, n)
	else:
		c.cit.pub[FOOD] += n
	c.stock[FOOD] += n

## A grown-up steps off a ship: in the family of `kin`, or 0 = one of his own. Returns his id.
static func _comer(c, kin := 0) -> int:
	var a: Dictionary = c._new_agent(c.home)
	c.agents.append(a)
	c.cit_host.added(a, kin, true)
	return int(a.id)

static func _agent(c, aid: int) -> Dictionary:
	var a = c.agent(aid)
	return a if a != null else {}

## Drafts exactly this person as militia (recruit takes the first idle one). Returns the unit id, -1 = refused.
func _draft(t, s, aid: int) -> int:
	var c = s.colony
	var a := _agent(c, aid)
	c.agents.erase(a)
	c.agents.insert(0, a)
	var why: String = CA.recruit(c, s.army, 0, _bar, "militia", 1, s.tick)
	for u in CA.soldiers(c):
		if int(c.mil.sol[u][CA.R_AGENT].id) == aid:
			return u
	t.check(false, "set-up: #%d is drafted (%s)" % [aid, why])
	return -1

## The same world after a save and a load.
static func _loaded(h):
	var l = FT._load(SaveSystem.to_json(h, 1))
	Walk.seat(l)
	return l

# --- asking -------------------------------------------------------------------------------------------------

## "" = every member of every family is known as one of it, and carries it if he is at home.
static func _index_ok(c) -> String:
	for h in c.cit.hh.ids():
		for aid in c.cit.hh.members[h]:
			if c.cit.household_of(aid) != h:
				return "#%d of family %d counts as one of %d" % [aid, h, c.cit.household_of(aid)]
			var a := _agent(c, aid)
			if not a.is_empty() and int(a.get("hh", 0)) != h:
				return "#%d of family %d carries %d" % [aid, h, int(a.get("hh", 0))]
	return ""

static func _larder(c, hid: int) -> int:
	var n := 0
	for r in Defs.FOOD_EAT_ORDER:
		n += c.cit.hh.claim(hid, r)
	return n

## One meal for this person, now: [taken from his family, taken from the public store].
static func _meal(c, aid: int, hid: int) -> Array:
	var fam := _larder(c, hid)
	var pub := 0
	for r in Defs.FOOD_EAT_ORDER:
		pub += c.cit.pub[r]
	_agent(c, aid)["mc"] = 0
	c.cit_host.eat_id = aid - 1
	c.cit_host.eat()
	for r in Defs.FOOD_EAT_ORDER:
		pub -= c.cit.pub[r]
	return [fam - _larder(c, hid), pub]

## He is home in both worlds: he carries his family, eats its food, and a day later the worlds are still one.
func _home_and_a_day(t, what: String, h, l, aid: int, hid: int) -> void:
	for s in [h, l]:
		var who := "%s, %s" % [what, "the running world" if s == h else "the loaded world"]
		t.check(not _agent(s.colony, aid).is_empty(), "%s: he is home" % who)
		if _agent(s.colony, aid).is_empty():
			return
		t.check(_index_ok(s.colony) == "", "%s: %s" % [who, _index_ok(s.colony)])
		var m := _meal(s.colony, aid, hid)
		t.check(m == [1, 0], "%s: a meal takes 1 from his family and 0 from the public store, not %s" % [who, m])
		t.check(s.colony.cit.check_ledger() == "", "%s: ledger: %s" % [who, s.colony.cit.check_ledger()])
	var d := FT._apart(h, l)
	t.check(d == "", "%s: apart after the meal: %s" % [what, d])
	if d != "":
		return
	for i in Defs.DAY_TICKS:
		h.step()
		l.step()
		if i % 600 == 599 and Lockstep.state_hash(h) != Lockstep.state_hash(l):
			t.check(false, "%s: apart %d ticks later: %s" % [what, i + 1, FT._apart(h, l)])
			return
	d = FT._apart(h, l)
	t.check(d == "", "%s: apart a day later: %s" % [what, d])

# --- the cases ----------------------------------------------------------------------------------------------

func _soldier_home(t, start: String) -> void:
	var what := "HH INDEX soldier (%s)" % ("landing" if start == "" else start)
	var h = _town(t, start)
	var aid := _comer(h.colony)
	var kin := _comer(h.colony, aid)
	var fam: int = h.colony.cit.household_of(aid)
	t.check(fam > 0 and h.colony.cit.household_of(kin) == fam, "%s: set-up: two people in family %d" % [what, fam])
	_give(h.colony, fam, LARDER)
	var u := _draft(t, h, aid)
	if u < 0:
		return
	for i in 7:
		h.step()
	var l = _loaded(h)
	t.check(_index_ok(l.colony) == "", "%s: right after the load: %s" % [what, _index_ok(l.colony)])
	for s in [h, l]:
		t.check(CA.discharge(s.colony, s.army, [u]) == "", "%s: discharged" % what)
	_home_and_a_day(t, what, h, l, aid, fam)

func test_hh_index_soldier_comes_home(t) -> void:
	_soldier_home(t, "")

func test_hh_index_soldier_comes_home_charter(t) -> void:
	_soldier_home(t, Sandbox.START_TOWN)

func test_hh_index_carrier_comes_home(t) -> void:
	var what := "HH INDEX carrier"
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var h = TL._duo(t, 525)
	Sim.citizens_new_worlds = was
	if h == null:
		return
	for i in 30:                 # the landing parties arrive on the first steps
		h.step()
	var c = h.colony
	for hid in c.cit.hh.ids():
		_give(c, hid, LARDER)
	_give(c, 0, 200)
	TL._send(h, 0, 1, "Save me on the road")
	t.check(h.letters.couriers.size() == 1, "%s: set-up: the letter is on its way" % what)
	if h.letters.couriers.is_empty():
		return
	var cr: Dictionary = h.letters.couriers[0]
	var aid := int(cr.agent.id)
	var fam: int = c.cit.household_of(aid)
	t.check(fam > 0, "%s: set-up: #%d has a family" % [what, aid])
	var back: int = int(cr.t0) + 2 * TL._leg_ticks(h, cr) + 30
	for i in 60:
		h.step()
	var l = _loaded(h)
	t.check(_index_ok(l.colony) == "", "%s: right after the load: %s" % [what, _index_ok(l.colony)])
	TL._advance(h, back)
	TL._advance(l, back)
	_home_and_a_day(t, what, h, l, aid, fam)
	for s in [h, l]:             # lane crew-fix: the daily crew hiring takes him, loaded or not
		s.colony.cit.set_job(aid, DC.Job.NONE, 0)
		s.colony.cit._crew_hire(99)
		t.check(s.colony.cit.crew_ids().has(aid), "%s: hired in the %s world" % [what, "running" if s == h else "loaded"])
	t.check(h.colony.cit.crew_ids() == l.colony.cit.crew_ids(), "%s: the same crew with and without a load" % what)

func test_hh_index_soldier_dies_after_a_load(t) -> void:
	var h = _town(t)
	var c = h.colony
	var one := _comer(c)
	var kin := _comer(c, one)
	var last := _comer(c)
	var fam: int = c.cit.household_of(one)
	var alone: int = c.cit.household_of(last)
	var units := [_draft(t, h, one), _draft(t, h, last)]
	if units.has(-1):
		return
	var l = _loaded(h)
	for s in [h, l]:
		var who := "HH INDEX death, %s" % ("the running world" if s == h else "the loaded world")
		var hh = s.colony.cit.hh
		t.check(hh.members[fam] == PackedInt32Array([one, kin]) and hh.members[alone] == PackedInt32Array([last]),
			"%s: set-up: families of 2 and 1" % who)
		for u in units:
			s.army.kill(u)
		s.step()
		t.check(hh.members[fam] == PackedInt32Array([kin]), "%s: his family is %s, not only #%d" % [who, hh.members[fam], kin])
		t.check(not hh.is_alive(alone), "%s: the family of the last one is dissolved" % who)
	t.check(FT._apart(h, l) == "", "HH INDEX death: apart: %s" % FT._apart(h, l))

## His family (he is all of it) joins another while he is away: he comes home to the new one, saved in between or not.
func test_hh_index_wedding_while_away(t) -> void:
	var what := "HH INDEX wedding"
	var h = _town(t)
	var cit = h.colony.cit
	_comer(h.colony)                     # somebody single, so that a match is sure
	var aid := _comer(h.colony)
	var old: int = cit.household_of(aid)
	var u := _draft(t, h, aid)
	if u < 0:
		return
	cit._pair(old)
	var fam := 0
	for x in cit.hh.ids():
		if cit.hh.members[x].has(aid):
			fam = x
	t.check(fam > 0 and fam != old and not cit.hh.is_alive(old), "%s: set-up: family %d is gone, he is of %d" % [what, old, fam])
	_give(h.colony, fam, LARDER)
	var l = _loaded(h)
	for s in [h, l]:
		t.check(CA.discharge(s.colony, s.army, [u]) == "", "%s: discharged" % what)
	_home_and_a_day(t, what, h, l, aid, fam)

## A save from before the repair: somebody at home carries another number than his family's. The member list wins.
func test_hh_index_old_save(t) -> void:
	var h = _town(t)
	var c = h.colony
	var aid := _comer(c)
	var fam: int = c.cit.household_of(aid)
	for wrong in [0, 1]:
		_agent(c, aid)["hh"] = wrong
		var l = _loaded(h)
		t.check(_index_ok(l.colony) == "", "HH INDEX old save, carried %d: %s" % [wrong, _index_ok(l.colony)])
		t.check(l.colony.cit.household_of(aid) == fam, "HH INDEX old save, carried %d: he is of family %d" % [wrong, fam])
