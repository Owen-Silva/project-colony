extends RefCounted
## Lane cit-idle4 (round 3 review: default s11 Hard lost 18 people vs herd 9, nearly all newcomer households asleep
## outside with no home; player s1 worked 10.90 adults vs herd 15.59 with the crew full and the public food banked).
## (a) idle_mode bit 256: the families pull and accept_migrants count only the beds a newcomer could sleep in tonight
## (host_colony.newcomer_beds: public beds nobody needs), the safety part included; (b) bit 512: the auto crew never
## hires from a household with no home of its own (citizens.crew_hires); (c) bit 1024: the crew places set are a floor,
## the banked public food opens more for the public jobs there are (citizens.crew_places, host_colony.bank_places).
## Pure tests on the real Sim with citizens on.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Families = preload("res://sim/families.gd")
const Automation = preload("res://sim/automation.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")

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

## A public building of `kind` near the landing, finished; its id (0 = none found).
func _build(s, kind: String) -> int:
	var h: Vector2i = s.colony.home
	for r in range(4, 30):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.colony.placement_error(kind, p.x, p.y) == "":
					var id: int = s.colony.place(kind, p.x, p.y)
					if id > 0:
						s.colony.debug_complete(id)
						return id
	return 0

## Public food set to `food` units of berries (no meat, no bread).
func _pub_food(s, food: int) -> void:
	var cit = s.colony.cit
	for r in Defs.FOOD_EAT_ORDER:
		cit.pub[int(r)] = 0
	cit.pub[Defs.Res.FOOD] = food

func _cid(s) -> int:
	return s.civs.civ_ids()[0] if s.civs != null and not s.civs.civ_ids().is_empty() else -1

## (a) newcomer_beds: never above the old free-bed count; a finished public house adds all its beds, the same house as
## a family's home adds none; an accepted group takes exactly its own count of them; with none left nobody comes and
## the pull is 0 (beds, food, jobs and safety all gated). Bit 256 off: the old rule (beds + MIGRANT_OVERFLOW - pop).
func test_newcomer_beds_gate_arrivals_and_pull(t) -> void:
	for on in [true, false]:
		var s = _world()
		var c = s.colony
		var h = c.cit_host
		var f = s.families
		if not on:
			c.cit.idle_mode &= ~256
		f.policy = "open"
		t.check(h.newcomer_beds() == 0, "the landing: every family still homeless, no newcomer bed (%d)" % h.newcomer_beds())
		# Public houses until the town's own homeless all have a bed and one is left over (then a house adds exactly its
		# beds: no clamp at 0 in the way).
		for k in 12:
			if h.newcomer_beds() > 0:
				break
			if _build(s, "house") == 0:
				break
		var nb0: int = h.newcomer_beds()
		t.check(nb0 > 0 and nb0 <= maxi(0, c.housing_capacity() - c.population()),
			"newcomer beds %d (> 0 with public houses) never above capacity - pop %d" % [nb0, c.housing_capacity() - c.population()])
		var hb := _build(s, "house")
		if hb == 0:
			t.check(false, "setup: a public house")
			return
		var beds: int = int(Defs.bdef("house").get("beds", 0))
		var nb1: int = h.newcomer_beds()
		t.check(nb1 == nb0 + beds, "a public house adds its %d beds (%d -> %d)" % [beds, nb0, nb1])
		var hid: int = int(c.cit.hh.ids()[0])
		c.building(hb).own = hid
		t.check(h.newcomer_beds() == nb0, "the same house as a family's home adds none (%d)" % h.newcomer_beds())
		c.building(hb).own = 0
		var pop0: int = c.population()
		var old_room: int = maxi(0, c.housing_capacity() + Families.MIGRANT_OVERFLOW - pop0)
		var n: int = f.accept_migrants({"from": _cid(s), "adults": 40})
		if on:
			t.check(n == mini(40, nb1) and n > 0, "on: a group of 40 takes the %d newcomer beds (%d came)" % [nb1, n])
			t.check(h.newcomer_beds() == nb1 - n, "the newcomers sleep in them: %d left" % h.newcomer_beds())
			t.check(f.accept_migrants({"from": _cid(s), "adults": 3}) == 0 or nb1 - n > 0,
				"no newcomer bed left: nobody comes")
			if h.newcomer_beds() == 0:
				f._bad.clear()
				f._raids.clear()
				var p: int = f._compute_pull(c)
				t.check(p == 0, "no newcomer bed: pull 0, safety included (%d)" % p)
		else:
			t.check(n == mini(40, old_room), "off: the old rule, beds + overflow - pop (%d of %d)" % [n, old_room])
			t.check(n > nb1 or old_room <= nb1, "off: the old rule takes more than the newcomer beds (%d vs %d)" % [n, nb1])

## (b) crew_hires: the auto crew (never set) skips a household with no home of its own; a set crew, a housed family or
## bit 512 off: hires. Through a real review: a homeless family with every good dry and a crew place open stays off it.
func test_auto_crew_never_hires_homeless(t) -> void:
	var s = _world()
	var c = s.colony
	var cit = c.cit
	var hid: int = int(cit.hh.ids()[0])
	var home0: int = int(cit.hh.home[hid])
	t.check(home0 == 0, "the landing: the family has no home yet (%d)" % home0)
	cit.gov.crew_set = false
	cit.hh.home[hid] = 0
	t.check(not cit.crew_hires(hid), "auto crew, no home: not hired")
	cit.gov.crew_set = true
	t.check(cit.crew_hires(hid), "a set crew hires anyone")
	cit.gov.crew_set = false
	cit.idle_mode &= ~512
	t.check(cit.crew_hires(hid), "bit 512 off: hired as before")
	cit.idle_mode |= 512
	cit.hh.home[hid] = maxi(1, home0)
	t.check(cit.crew_hires(hid), "a family with a home: hired")
	cit.hh.home[hid] = 0
	for aid in cit.hh.members[hid]:
		if cit.crew_ids().has(aid):
			cit.set_job(int(aid), DC.Job.NONE, 0)
	cit.gov.crew_slots = 10
	cit.gov.crew_pay = 1
	_pub_food(s, 1000)
	for k in DC.COMMONS.size():
		cit.mark_dry(hid, int(DC.COMMONS[k][0]), s.tick + Defs.DAY_TICKS, false)
	cit._review(hid, true)
	var on_crew := 0
	for aid in cit.hh.members[hid]:
		if cit.crew_ids().has(aid):
			on_crew += 1
	t.check(on_crew == 0, "a homeless family, every good dry, a place open: nobody joins the auto crew (%d)" % on_crew)

## (c) crew_places: the places set are a floor; the banked public food (BANK_DAYS of pay a place) opens more, up to the
## public jobs there are; never for the auto crew, never with 0 places set or no pay, never with bit 1024 off.
func test_crew_places_scale_with_banked_food(t) -> void:
	var s = _world()
	var c = s.colony
	var cit = c.cit
	var h = c.cit_host
	for b in c.buildings:
		if not b.done and int(b.get("own", 0)) == 0:
			c.debug_complete(int(b.id))
	var farm := _build(s, "farm")
	var saw := _build(s, "sawmill")
	if farm == 0 or saw == 0:
		t.check(false, "setup: farm %d, sawmill %d" % [farm, saw])
		return
	cit.gov.crew_set = true
	cit.gov.crew_slots = 3
	cit.gov.crew_pay = 5
	var jobs := 0
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) == 0 and Automation._can_work(c, b) and not h.pub_stocked(b, 3):
			jobs += int(h.held.get(int(b.id), int(Defs.bdef(b.kind).cap)))
	_pub_food(s, 0)
	h._bank_tick = -1
	t.check(cit.crew_places() == 3, "no public food: the places set (%d)" % cit.crew_places())
	_pub_food(s, 1000)
	h._bank_tick = -1
	var want: int = maxi(3, mini(mini(1000 / (5 * h.BANK_DAYS), DC.CREW_SLOTS_MAX), jobs))
	t.check(cit.crew_places() == want and want > 3,
		"1000 banked at pay 5: %d places (%d public jobs) vs %d" % [cit.crew_places(), jobs, want])
	t.check(int(UiApi.crew(s).get("places", -1)) == want, "the Government screen's crew reads the places (%s)" % UiApi.crew(s))
	t.check(cit.crew_open() == (cit.crew_ids().size() < want), "crew_open reads the places")
	_pub_food(s, 5 * h.BANK_DAYS * 2)
	h._bank_tick = -1
	t.check(cit.crew_places() == 3, "2 places banked, 3 set: the floor (%d)" % cit.crew_places())
	_pub_food(s, 1000)
	h._bank_tick = -1
	cit.gov.crew_set = false
	t.check(cit.crew_places() == 3, "the auto crew: its own places (%d)" % cit.crew_places())
	cit.gov.crew_set = true
	cit.idle_mode &= ~1024
	t.check(cit.crew_places() == 3, "bit 1024 off: the places set (%d)" % cit.crew_places())
	cit.idle_mode |= 1024
	cit.gov.crew_pay = 0
	h._bank_tick = -1
	t.check(cit.crew_places() == 3, "no pay: the places set (%d)" % cit.crew_places())
	cit.gov.crew_pay = 5
	cit.gov.crew_slots = 0
	h._bank_tick = -1
	t.check(cit.crew_places() == 0, "0 places set: no crew (%d)" % cit.crew_places())
