extends RefCounted
## After the charter with wage jobs off (the game's default) the works crew is paid in meals and no family weighs its
## work again, so nobody took the place of a crew member who died: in a 100 day town the crew went from 50 to 7 with 58
## people idle. Once a day, after the pay, idle grown-ups take the open places (citizens._crew_refill).

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Levels = preload("res://sim/levels.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const CrewSimT = preload("res://tests/test_crew_sim.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")
const FT = preload("res://tests/test_first_turn.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const PAY := 3

func test_crew_refill_each_day(t) -> void:
	var s = PayT._town_signed()
	var cit = s.colony.cit
	var n0: int = cit.crew_ids().size()
	t.check(not cit.jobs_on and cit.chartered and _idle(s) >= 2, "a signed town with wage jobs off and %d idle" % _idle(s))
	_places(cit, n0 + 2, PAY)
	s.step()
	t.check(cit.crew_ids().size() == n0, "nobody is hired in the middle of a day (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_food(s, 0)
	_sunrise(s)
	t.check(cit.crew_ids().size() == n0, "no public food: nobody new is hired (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_food(s, _need(n0 + 1))
	_sunrise(s)
	t.check(cit.crew_ids().size() == n0 + 1, "food for one more: one is hired (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_food(s, _need(n0 + 2))
	_sunrise(s)
	t.check(cit.crew_ids().size() == n0 + 2, "food for two: the last open place is taken (crew %d, was %d)" % [cit.crew_ids().size(), n0])
	_food(s, _need(n0 + 3))
	_sunrise(s)
	t.check(cit.crew_ids().size() == n0 + 2, "every place taken: nobody more (crew %d of %d)" % [cit.crew_ids().size(), n0 + 2])

## The player set the works crew to 0 places: nobody is hired, with food and idle people there.
func test_crew_refill_no_places(t) -> void:
	var s = PayT._town_signed()
	var cit = s.colony.cit
	var why: String = CitT._send_why(s, {"type": "cit_crew", "slots": 0, "pay": PAY})
	_empty(cit)
	_food(s, 5000)
	for i in 3:
		_sunrise(s)
	t.check(why == "" and int(cit.gov.crew_slots) == 0 and _idle(s) > 0, "0 places set, %d idle ('%s')" % [_idle(s), why])
	t.check(cit.crew_ids().is_empty(), "0 places: nobody is hired (crew %d)" % cit.crew_ids().size())

## Crew pay 0: nobody is hired into the open places.
func test_crew_refill_no_pay(t) -> void:
	var s = PayT._town_signed()
	var cit = s.colony.cit
	_empty(cit)
	_places(cit, 5, 0)
	_food(s, 5000)
	for i in 3:
		_sunrise(s)
	t.check(_idle(s) > 0, "no pay, 5 places, %d idle" % _idle(s))
	t.check(cit.crew_ids().is_empty(), "no pay: nobody is hired (crew %d)" % cit.crew_ids().size())

## Fire staff (cit_staff 0) at every public building: the crew grows at the next sunrise and nobody goes back to work
## there. Then his 0 is taken away and people do go, so it was his 0 that kept them away.
func test_crew_refill_keeps_fired_building_empty(t) -> void:
	var s = PayT._town_signed()
	var cit = s.colony.cit
	_places(cit, cit.crew_ids().size() + 1, PAY)
	_food(s, 5000)
	_sunrise(s)
	var farm: int = CrewSimT._staffed(s)      # a public farm: work that is there (the rest of this town's stores are full)
	t.check(farm > 0 and int(s.colony.building(farm).workers) > 0, "the staffing pass sends crew to the public farm")
	if farm <= 0:
		return
	var ids := _staffed(s)
	for id in ids:
		CitT._send_why(s, {"type": "cit_staff", "id": id, "n": 0})
	t.check(_at_work(s) == 0, "Fire staff empties all %d of them (%d left)" % [ids.size(), _at_work(s)])
	var n1: int = cit.crew_ids().size()
	_places(cit, n1 + 1, PAY)
	_food(s, 5000)
	_sunrise(s)
	t.check(cit.crew_ids().size() > n1, "the open place is taken at sunrise (crew %d, was %d)" % [cit.crew_ids().size(), n1])
	var most := 0
	for i in 600:                  # four staffing passes
		s.step()
		most = maxi(most, _at_work(s))
	t.check(most == 0, "nobody goes back while the player's count is 0 (%d at most)" % most)
	s.colony.cit_host.held.clear()  # not cit_staff: that sends people itself, and the staffing pass is what is tested
	for i in 600:
		if _at_work(s) > 0:
			break
		s.step()
	t.check(_at_work(s) > 0, "without his 0 the staffing pass sends people (%d; farm: '%s')" % [_at_work(s),
		s.colony.cit_host.pub_staff_why(farm)])

## A vacancy waits from before the charter at a building the player set to 0 people: nobody takes it.
func test_crew_refill_vacancy_at_zero(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var ho = c.cit_host
	_places(c.cit, c.cit.crew_ids().size() + 1, PAY)
	_food(s, 5000)
	_sunrise(s)
	var farm: int = CrewSimT._staffed(s)
	t.check(ho.staff(farm, 0) == "" and int(c.building(farm).workers) == 0, "the farm is set to 0 people")
	var who := {}
	for aid in c.cit.crew_ids():
		var a = c.agent(int(aid))
		if who.is_empty() and a != null and int(a.b) == 0:
			who = a
	t.check(not who.is_empty(), "somebody on the crew is free")
	if who.is_empty():
		return
	ho.posts = {farm: 1}
	t.check(not ho._take_post(who) and int(c.building(farm).workers) == 0, "nobody takes the vacancy at 0 (%d work there)" % int(c.building(farm).workers))
	ho.posts = {farm: 1}
	ho.staff(farm, 0)
	t.check(not ho.posts.has(farm), "setting an empty building to 0 throws its vacancy away")
	c._release(who)
	who.b = 0
	c.building(farm).workers = 0
	ho.held.erase(farm)
	ho.posts = {farm: 1}
	t.check(ho._take_post(who) and int(c.building(farm).workers) == 1, "without his 0 the vacancy is taken")

## Whoever gathers for the family, builds its site or studies has work, though no building: the daily hiring leaves them.
func test_crew_refill_leaves_people_at_work(t) -> void:
	var s = PayT._town_signed()
	var c = s.colony
	var cit = c.cit
	var kinds := {}
	for aid in c.cit_host.cit_idle_adults():
		var j := int(c.agent(int(aid)).get("job", 0))
		kinds[j] = int(kinds.get(j, 0)) + 1
	print("  [crew-refill] jobs of the idle in a signed town (job: people): %s" % str(kinds))
	var site := 0
	for off: Vector2i in c._rings(20):
		if site <= 0 and c.placement_error("storage", c.home.x + off.x, c.home.y + off.y) == "":
			site = int(c.place("storage", c.home.x + off.x, c.home.y + off.y))
	t.check(site > 0 and not c.building(site).done, "a site stands open")
	_empty(cit)
	cit._dry = {}
	var ids: PackedInt32Array = c.cit_host.cit_idle_adults()
	t.check(ids.size() >= 8, "8 people without a building (%d)" % ids.size())
	if ids.size() < 8 or site <= 0:
		return
	var logs := int(Defs.Res.LOGS)
	for aid in ids:
		cit.set_job(int(aid), DC.Job.COMMONS, logs)
		c.agent(int(aid)).erase("hg")
	cit.set_job(ids[0], DC.Job.SITE, site)
	cit.set_job(ids[1], DC.Job.STUDY, site)
	# free: no job, sent to gather because out of work, a site that is gone, a bounty that is gone
	cit.set_job(ids[2], DC.Job.NONE, 0)
	c.agent(ids[3])["hg"] = 1
	cit.set_job(ids[4], DC.Job.SITE, 999999)
	cit.set_job(ids[5], DC.Job.BOUNTY, 999999)
	var want := [ids[2], ids[3], ids[4], ids[5]]
	want.sort()
	_places(cit, mini(DC.CREW_SLOTS_MAX, ids.size()), PAY)
	_food(s, 50000)
	cit._crew_refill()
	t.check(Array(cit.crew_ids()) == want, "only the 4 without work are hired: %s, not %s" % [want, Array(cit.crew_ids())])
	# one gatherer's family finds no more logs: its gatherers are free
	var hid: int = cit.household_of(ids[6])
	cit._dry[hid * 8 + logs] = int(cit._tick) + 5000
	cit._crew_refill()
	t.check(cit.crew_ids().has(ids[6]), "a gatherer who finds nothing is hired")
	t.check(not cit.crew_ids().has(ids[0]) and not cit.crew_ids().has(ids[1]), "the builder and the student stay")

## The town adds places for its public buildings above the number the player set: the screen says so, with the numbers.
func test_crew_refill_words_say_the_places_added(t) -> void:
	var s = PayT._town_signed()
	_two_farms(s)
	_empty(s.colony.cit)
	_places(s.colony.cit, 2, 1)
	_food(s, 5000)
	_sunrise(s)
	var cr: Dictionary = UiApi.crew(s)
	t.check(int(cr.places) > 2 and int(cr.hired) > 2 and int(cr.hired) <= int(cr.places), "2 set, %d places, %d hired" % [cr.places, cr.hired])
	var line: String = GovScreen.crew_status_text(int(cr.slots), int(cr.places), int(cr.hired), bool(cr.money), GovScreen.crew_stays(s))
	t.check(line.contains("%d places: the 2 you set, plus %d job" % [cr.places, int(cr.places) - 2]), "the crew line: '%s'" % line)
	t.check(GovScreen.crew_stays(s) and GovScreen.PLACES_TIP_STAYS.contains("Public buildings add their own places"), "the Places tip: '%s'" % GovScreen.PLACES_TIP_STAYS)

## Two public farms: 4 jobs, so the town adds places above the 2 set. One farm's 2 jobs add none (host bank_places).
static func _two_farms(s) -> void:
	for i in 2:
		CrewSimT._staffed(s)

## 2 places at a pay of 20, both taken at sunrise, and public food that opens more places only at a lower pay.
func _dear(t):
	var s = PayT._town_signed()
	var c = s.colony
	_two_farms(s)
	_empty(c.cit)
	_places(c.cit, 2, 20)
	for i in Defs.FOOD_EAT_ORDER.size():    # the store and the stock both, so a load finds the same
		var r := int(Defs.FOOD_EAT_ORDER[i])
		var d: int = (239 if i == 0 else 0) - int(c.cit.pub[r])
		c.cit.pub[r] += d
		c.stock[r] += d
	_sunrise(s)
	t.check(c.cit.crew_ids().size() == 2, "set-up: 2 places at 20 meals, 2 on the crew (%d)" % c.cit.crew_ids().size())
	return s

static func _order(s, cmds: Array) -> void:
	for cmd: Dictionary in cmds:
		var cc := cmd.duplicate()
		cc["tick"] = s.tick
		s.enqueue(cc)
	s.apply_due()

const DEAR := {"type": "cit_crew", "slots": 2, "pay": 20}
const CHEAP := {"type": "cit_crew", "slots": 2, "pay": 1}

## Lower pay right after sunrise: the same people are hired in the world played on and in the one saved and loaded.
func test_crew_refill_pay_order_after_a_load(t) -> void:
	var h = _dear(t)
	var l = FT._load(SaveSystem.to_json(h, 1))
	t.check(l != null and FT._apart(h, l) == "", "the same before the order: %s" % FT._apart(h, l))
	for s in [h, l]:
		_order(s, [CHEAP])
	t.check(h.colony.cit.crew_ids().size() > 2, "the lower pay hires more at once (crew %d)" % h.colony.cit.crew_ids().size())
	t.check(FT._apart(h, l) == "", "the same after the order: %s" % FT._apart(h, l))
	for i in 40:
		h.step()
		l.step()
	t.check(FT._apart(h, l) == "", "the same 40 steps later: %s" % FT._apart(h, l))

## Two pay orders on one tick: the last one's pay decides, not the places counted for the first.
func test_crew_refill_two_pay_orders_on_one_tick(t) -> void:
	var a = _dear(t)
	var b = FT._load(SaveSystem.to_json(a, 1))
	_order(a, [DEAR, CHEAP])
	_order(b, [CHEAP])
	var na: PackedInt32Array = a.colony.cit.crew_ids()
	var nb: PackedInt32Array = b.colony.cit.crew_ids()
	t.check(nb.size() > 2, "the lower pay alone hires more (crew %d)" % nb.size())
	t.check(na == nb, "after the dear order on the same tick it hires the same people (crew %d, alone %d)" % [na.size(), nb.size()])

## The finished public buildings that take staff.
static func _staffed(s) -> Array:
	var out := []
	for b in s.colony.buildings:
		if b.done and int(b.get("own", 0)) == 0 and not b.has("eo") and Levels.crew_max(b) > 0:
			out.append(int(b.id))
	return out

static func _at_work(s) -> int:
	var n := 0
	for id in _staffed(s):
		n += int(s.colony.building(id).workers)
	return n

static func _idle(s) -> int:
	return s.colony.cit_host.cit_idle_adults().size()

static func _places(cit, slots: int, pay: int) -> void:
	cit.gov.crew_set = true
	cit.gov.crew_slots = slots
	cit.gov.crew_pay = pay

static func _empty(cit) -> void:
	for aid in Array(cit.crew_ids()):
		cit.set_job(int(aid), DC.Job.NONE, 0)

## Public food for two days of pay for `want` people, and 3 meals over (less than one more person needs). After the
## charter the meals paid go straight back to the public store (citizens.transfer), so a day's pay takes nothing here.
static func _need(want: int) -> int:
	return want * PAY * 2 + 3

## The public store holds n meals of the first good people eat, and no other food.
static func _food(s, n: int) -> void:
	for r in Defs.FOOD_EAT_ORDER:
		s.colony.cit.pub[int(r)] = 0
	s.colony.cit.pub[int(Defs.FOOD_EAT_ORDER[0])] = n

## The next step is the first of a day for the crew: pay, then hiring.
static func _sunrise(s) -> void:
	s.colony.cit.gov.pay_day -= 1
	s.step()
