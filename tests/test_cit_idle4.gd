extends RefCounted
## Lane cit-idle4 (round 3 review: default s11 Hard lost 18 people vs herd 9, nearly all newcomer households asleep
## outside with no home; player s1 worked 10.90 adults vs herd 15.59 with the crew full and the public food banked).
## (a) idle_mode bit 256: the families pull and accept_migrants count only the beds a newcomer could sleep in tonight
## (host_colony.newcomer_beds: public beds nobody needs), the safety part included; (b) bit 512: the auto crew never
## hires from a household with no home of its own (citizens.crew_hires); (c) bit 1024: the crew places set are a floor,
## the banked public food opens more for the public jobs there are (citizens.crew_places, host_colony.bank_places).
## Round 4 review of the first measure (player s11 lost 13 people of one homeless household refilled by the colony's
## own growth settlers; player s1's free crew stood still with no log tile near the crate): (d) bit 256 also holds the
## colony's growth while anyone has no bed tonight (Colony.growth_rate, host_colony.rough_sleepers); (e) bit 2048: a
## free crew member's hand work looks as far as COMMONS_FAR_RADIUS, then the next good, and marks a good with no tile
## dry for the crew (hid 0) (host_colony._crew_hand). Round 4b (default s11 Hard: settlers let in with nobody outside
## but no bed for them died in the next storm, one after another): (f) bit 4096 holds growth until a newcomer bed waits.
## Round 4c (default s11 Hard: 20 of 31 people in homeless households idle beside an open crew place; player s1 work
## 11.96 vs herd 15.59 with the storage full of the crew's logs): (g) bit 8192 the auto crew takes a homeless family
## whose home siting failed while nobody sleeps outside (citizens.crew_hires); (h) bit 16384 the crew's hand work
## skips a building good the public holds PUB_KEEP of (host_colony._hand_stocked); (i) bit 32768 an adult with
## nothing worth doing gathers food while the storage is under three quarters full (choices._next_work,
## host_colony.hand_food_room).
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

## (d) rough_sleepers / growth_rate: houses that are one family's home count in housing_capacity but sleep nobody else,
## so with everyone else outside the colony grows no settler (bit 256); bit 256 off: it grows as before; the same houses
## public: everyone has a bed and it grows. newcomer_beds and rough_sleepers are one balance (never both above 0).
func test_growth_waits_for_rough_sleepers(t) -> void:
	var s = _world()
	var c = s.colony
	var h = c.cit_host
	var cit = c.cit
	t.check(h.rough_sleepers() > 0 and h.newcomer_beds() == 0,
		"the landing: people outside (%d), no newcomer bed (%d)" % [h.rough_sleepers(), h.newcomer_beds()])
	var hid: int = int(cit.hh.ids()[0])
	var houses: Array = []
	for k in 10:
		if c.housing_capacity() > c.population() + 1:
			break
		var id := _build(s, "house")
		if id == 0:
			break
		c.building(id).own = hid
		houses.append(id)
	c.hunger = 0
	if c.housing_capacity() <= c.population() + 1:
		t.check(false, "setup: family houses for more beds than people (%d beds, %d people)" % [c.housing_capacity(), c.population()])
		return
	var out: int = h.rough_sleepers()
	t.check(out > 0 and h.newcomer_beds() == 0,
		"%d beds for %d people, all of them one family's: %d still outside" % [c.housing_capacity(), c.population(), out])
	t.check(c.growth_rate() == 0 and not c._can_grow(), "bit 256: no settler while %d sleep outside (rate %d)" % [out, c.growth_rate()])
	var g0: int = c.growth
	c._tick_growth()
	t.check(c.growth == g0, "bit 256: no growth banked (%d -> %d)" % [g0, c.growth])
	cit.idle_mode &= ~256
	t.check(c.growth_rate() > 0, "bit 256 off: the old rule, a fed colony with spare beds grows (%d)" % c.growth_rate())
	cit.idle_mode |= 256
	for id in houses:
		c.building(id).own = 0
	t.check(h.rough_sleepers() == 0 and h.newcomer_beds() > 0,
		"the same houses public: nobody outside (%d), %d newcomer beds" % [h.rough_sleepers(), h.newcomer_beds()])
	t.check(c.growth_rate() > 0, "bit 256, everyone in a bed: it grows (%d)" % c.growth_rate())
	# bit 4096: nobody outside but no newcomer bed either (the public beds all taken, the spare beds a family's second
	# house): no settler; 4096 off: the round 4a rule (nobody outside) lets one in.
	var spare := _build(s, "house")
	if spare == 0:
		t.check(false, "setup: a spare house for the family")
		return
	c.building(spare).own = hid
	var added := 0
	while h.newcomer_beds() > 0 and added < 40:
		c.agents.append(c._new_agent(c.home))
		added += 1
	c.hunger = 0
	t.check(h.newcomer_beds() == 0 and h.rough_sleepers() == 0 and c.housing_capacity() > c.population(),
		"setup: no newcomer bed (%d), nobody outside (%d), %d beds for %d people" % [h.newcomer_beds(), h.rough_sleepers(), c.housing_capacity(), c.population()])
	t.check(c.growth_rate() == 0, "bit 4096: no newcomer bed, no settler (rate %d)" % c.growth_rate())
	cit.idle_mode &= ~4096
	t.check(c.growth_rate() > 0, "bit 4096 off: nobody outside is enough (rate %d)" % c.growth_rate())
	cit.idle_mode |= 4096

## Every tile within `radius` rings of the crate's stand-in for each of `kinds` reserved by nobody (-99); only the
## kind's own gather tiles with `only_gather`. The keys it reserved (the caller erases them).
func _reserve_round_home(s, kinds: Array, radius: int, only_gather := false) -> Array:
	var c = s.colony
	var keys: Array = []
	var rings: Array = c._rings(radius)
	for kind in kinds:
		var z: Vector2i = Defs.bdef(kind).size
		var ctr: Vector2i = c.center({"x": c.home.x, "y": c.home.y, "w": z.x, "h": z.y})
		var idx: Array = []
		if only_gather:
			idx = Array(c._gather_cands(null, ctr, radius, c._gather_tab(kind, false)))
		else:
			idx = range(rings.size())
		for j in idx:
			var off: Vector2i = rings[int(j)]
			var tk: int = Defs.tkey(ctr.x + off.x, ctr.y + off.y)
			if not c.reserved.has(tk):
				c.reserved[tk] = -99
				keys.append(tk)
	return keys

func _unreserve(s, keys: Array) -> void:
	for tk in keys:
		s.colony.reserved.erase(tk)

## The first tile of `kind` round the crate a crew hand would take: COMMONS_RADIUS, then COMMONS_FAR_RADIUS (-1 = none).
func _crew_tile(s, kind: String) -> int:
	var c = s.colony
	var h = c.cit_host
	var z: Vector2i = Defs.bdef(kind).size
	var sb := {"kind": kind, "x": c.home.x, "y": c.home.y, "w": z.x, "h": z.y, "skip": []}
	var tk: int = c._find_gather(sb, Defs.bdef(kind).gather, h.COMMONS_RADIUS)
	if tk < 0:
		tk = c._find_gather(sb, Defs.bdef(kind).gather, h.COMMONS_FAR_RADIUS)
	return tk

## (e) _crew_hand (bit 2048): no log tile within COMMONS_RADIUS of the crate: a free crew member takes the first one
## out to COMMONS_FAR_RADIUS; no log tile at all: logs dry for the crew (hid 0, no family's mark) and the next good
## (stone, then berries); nothing anywhere: every good with room dry, no task. Through the think: a crew member with no
## public site and nothing near works far; bit 2048 off: the old rule (COMMONS_RADIUS only, no task, no mark).
func test_crew_hand_far_then_next_good(t) -> void:
	var s = _world()
	var c = s.colony
	var h = c.cit_host
	var cit = c.cit
	var L: int = Defs.Res.LOGS
	var S: int = Defs.Res.STONE
	var F: int = Defs.Res.FOOD
	for b in c.buildings:
		if not b.done and int(b.get("own", 0)) == 0:
			c.debug_complete(int(b.id))
	if c.room_for(L) <= 0 or c.room_for(S) <= 0:
		t.check(false, "setup: room for logs %d and stone %d" % [c.room_for(L), c.room_for(S)])
		return
	var a: Dictionary = c.agents[0]
	var kinds: Array = ["woodcutter", "quarry", "forager"]
	cit._dry.clear()
	var near: Array = _reserve_round_home(s, kinds, h.COMMONS_RADIUS)
	var far_tk := _crew_tile(s, "woodcutter")
	if far_tk < 0:
		t.check(false, "setup: a log tile between COMMONS_RADIUS and COMMONS_FAR_RADIUS of the crate")
		return
	a.task = {}
	t.check(h._crew_hand(a, L) and int(a.task.get("t", -1)) == far_tk and int(a.task.get("co", -1)) == 0,
		"nothing near the crate: the first log tile out to %d tiles (%s vs %d)" % [h.COMMONS_FAR_RADIUS, a.task, far_tk])
	t.check(not cit.commons_dry(0, L), "a log tile found: logs not dry for the crew")
	c.reserved.erase(far_tk)
	# Every log tile out to COMMONS_FAR_RADIUS taken: the next good.
	_unreserve(s, near)
	var logs: Array = _reserve_round_home(s, ["woodcutter"], h.COMMONS_FAR_RADIUS, true)
	var want := _crew_tile(s, "quarry")
	if want < 0 and c.room_for(F) > 0:
		want = _crew_tile(s, "forager")
	if want < 0:
		t.check(false, "setup: stone or berries round the crate")
		return
	a.task = {}
	t.check(h._crew_hand(a, L) and int(a.task.get("t", -1)) == want,
		"no log tile anywhere: the next good's tile (%s vs %d)" % [a.task, want])
	t.check(cit.commons_dry(0, L), "no log tile anywhere: logs dry for the crew")
	var fam := false
	for hid in cit.hh.ids():
		fam = fam or cit.commons_dry(int(hid), L)
	t.check(not fam, "the crew's mark is no family's")
	c.reserved.erase(want)
	# Nothing anywhere: no task, every good with room dry.
	var all: Array = _reserve_round_home(s, kinds, h.COMMONS_FAR_RADIUS)
	cit._dry.clear()
	a.task = {}
	t.check(not h._crew_hand(a, L) and a.task.is_empty(), "nothing in reach: no task (%s)" % a.task)
	t.check(cit.commons_dry(0, L) and cit.commons_dry(0, S) and (c.room_for(F) <= 0 or cit.commons_dry(0, F)),
		"nothing in reach: logs, stone and berries dry for the crew")
	_unreserve(s, all)
	_unreserve(s, logs)
	# Through the think: a crew member, no public site, nothing near the crate.
	cit._dry.clear()
	near = _reserve_round_home(s, kinds, h.COMMONS_RADIUS)
	a["job"] = DC.Job.CREW
	a.b = 0
	h.posts.clear()
	var r: int = h._crew_gather()
	if r < 0:
		t.check(false, "setup: no public site, a good for the crew's hands (%d)" % r)
		return
	a.task = {}
	t.check(h._think(a) and String(a.task.get("k", "")) == "gather" and not near.has(int(a.task.get("t", -1))),
		"the think: a free crew member works beyond the crate's %d tiles (%s)" % [h.COMMONS_RADIUS, a.task])
	c.reserved.erase(int(a.task.get("t", -1)))
	cit.idle_mode &= ~2048
	cit._dry.clear()
	a.task = {}
	t.check(not h._think(a) and a.task.is_empty(), "bit 2048 off: nothing within %d tiles, no task (%s)" % [h.COMMONS_RADIUS, a.task])
	t.check(not h._commons_task(a, L, 0) and not cit.commons_dry(0, L), "bit 2048 off: the crew's search marks nothing")
	cit.idle_mode |= 2048
	_unreserve(s, near)

func test_commons_skip_survives_load(t) -> void:
	var s = _world()
	var c = s.colony
	var a: Dictionary = c.agents[0]
	c._abort(a)
	for tk in c._ring_goals(c.buildings[0]):
		var p := Defs.key_tile(tk)
		s.world.set_tile(p.x, p.y, Defs.Terrain.BUSH)
	var first := _crew_tile(s, "forager")
	if first < 0 or not c.cit_host._commons_task(a, Defs.Res.FOOD, 0):
		t.check(false, "setup: a free bush by the crate")
		return
	t.check(a.task.t == first, "the nearest bush is tried first")
	var second := _crew_tile(s, "forager")   # first is still reserved
	t.check(second >= 0, "a second bush is available")
	# The crate can reach the bush, but the worker is on an island.
	var island: Vector2i = c.home + Vector2i(30, 0)
	for off: Vector2i in c._rings(1):
		s.world.set_tile(island.x + off.x, island.y + off.y, Defs.Terrain.GRASS if off == Vector2i.ZERO else Defs.Terrain.WATER)
	var start := Vector2i(a.x, a.y)
	a.x = island.x * Defs.SUB + Defs.SUB / 2
	a.y = island.y * Defs.SUB + Defs.SUB / 2
	c._paths_left = 1
	c._go(a)
	t.check(a.task.is_empty() and a.wait == 30 and not c.reserved.has(first), "failed walk releases the bush")
	a.x = start.x
	a.y = start.y
	var saved: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	var copy = Sim.new()
	_keep.append(copy)
	copy.from_dict(saved)
	for col in [c, copy.colony]:
		var worker = col.agent(a.id)
		t.check(col.cit_host._commons_task(worker, Defs.Res.FOOD, 0) and worker.task.get("t", -1) == second,
			"both searches skip the failed bush and pick the next one")
	for i in 60:
		s.step()
		copy.step()
	t.check(s.state_hash() == copy.state_hash(), "hand gathering stays in step after load")
	saved.citizens.host.erase("commons_skip")
	copy.from_dict(saved)
	var b = copy.colony
	var hand = b.agent(a.id)
	t.check(b.cit_host._commons_task(hand, Defs.Res.FOOD, 0) and hand.task.get("t", -1) == first,
		"older saves start with no skipped bushes")

## (g) crew_hires bit 8192: the auto crew takes a homeless family whose home siting failed lately, but only while
## nobody sleeps outside; not once the failure lapses (the family tries its home again), not for a failed depot, not
## with bit 8192 off (the bit 512 rule).
func test_auto_crew_hires_homeless_when_home_cannot_be_sited(t) -> void:
	var s = _world()
	var c = s.colony
	var h = c.cit_host
	var cit = c.cit
	var hid: int = int(cit.hh.ids()[0])
	cit.gov.crew_set = false
	cit.hh.home[hid] = 0
	cit.hh.fail_kind[hid] = "shelter"
	cit.hh.fail_until[hid] = int(cit._tick) + DC.REVIEW_TICKS * 2
	t.check(h.rough_sleepers() > 0, "the landing: people outside (%d)" % h.rough_sleepers())
	t.check(not cit.crew_hires(hid), "home siting failed but %d sleep outside: not hired" % h.rough_sleepers())
	for k in 12:
		if h.rough_sleepers() == 0:
			break
		if _build(s, "house") == 0:
			break
	if h.rough_sleepers() > 0:
		t.check(false, "setup: public houses for everyone (%d outside)" % h.rough_sleepers())
		return
	t.check(cit.crew_hires(hid), "nobody outside, the family's home siting failed: hired")
	cit.idle_mode &= ~8192
	t.check(not cit.crew_hires(hid), "bit 8192 off: the bit 512 rule, not hired")
	cit.idle_mode |= 8192
	cit.hh.fail_kind[hid] = DC.FAMILY_DEPOT
	t.check(not cit.crew_hires(hid), "a failed depot is no failed home: not hired")
	cit.hh.fail_kind[hid] = "shelter"
	cit.hh.fail_until[hid] = int(cit._tick)
	t.check(not cit.crew_hires(hid), "the failure lapsed: the family tries its home again, not hired")

## (h) _hand_stocked bit 16384: logs under PUB_KEEP are gathered by hand; at PUB_KEEP over the open sites' need they
## are not; food never stops here (it is eaten); bit 16384 off: the bit 2048 rule (every good with room).
func test_crew_hand_skips_stocked_building_goods(t) -> void:
	var s = _world()
	var c = s.colony
	var h = c.cit_host
	var cit = c.cit
	var L: int = Defs.Res.LOGS
	var F: int = Defs.Res.FOOD
	for b in c.buildings:
		if not b.done and int(b.get("own", 0)) == 0:
			c.debug_complete(int(b.id))
	h._need_tick = -1                    # the per-tick site scan, taken again after the sites above finished
	var need: int = h._site_need(0, L)
	t.check(need == 0, "no public site open: no site need for logs (%d)" % need)
	cit.pub[L] = h.PUB_KEEP - 1
	t.check(not h._hand_stocked(L), "under PUB_KEEP: logs by hand")
	cit.pub[L] = h.PUB_KEEP
	t.check(h._hand_stocked(L), "PUB_KEEP logs, no site need: no more logs by hand")
	cit.pub[F] = h.PUB_KEEP * 10
	t.check(not h._hand_stocked(F), "food never stocked here (%d held)" % cit.pub[F])
	cit.idle_mode &= ~16384
	t.check(not h._hand_stocked(L), "bit 16384 off: logs by hand as before")
	cit.idle_mode |= 16384

## (i) _next_work bit 32768: an adult with nothing worth doing and the public food not short gathers food by hand while
## the storage is under three quarters full; not past it, not with the food marked dry, not with bit 32768 off.
func test_idle_adult_gathers_food_while_storage_has_room(t) -> void:
	var s = _world()
	var c = s.colony
	var h = c.cit_host
	var cit = c.cit
	var hid: int = int(cit.hh.ids()[0])
	var F: int = Defs.Res.FOOD
	var S: int = Defs.Res.STONE
	cit.gov.crew_pay = 0                 # no crew pay: the public food is never short (round 2 rule off the path)
	_pub_food(s, 1000)
	cit._dry.clear()
	h._room_tick = -1
	h._short_tick = -1                   # both per-tick caches judged again with the setup above
	t.check(not h.pub_food_short(), "setup: the public food not short")
	var cap: int = int(c.capacity())
	var used: int = int(c.stock_total()) + int(c.storage_incoming)
	if cap <= 0 or used >= cap * 3 / 4:
		t.check(false, "setup: the landing storage under three quarters full (%d of %d)" % [used, cap])
		return
	t.check(h.hand_food_room(), "%d of %d stored: room for hand food" % [used, cap])
	var ch = cit.ch
	ch._c = cit
	ch.hid = hid
	ch._bj = DC.Job.NONE
	ch._bjt = 0
	ch._next_work(0, 0, 0)
	t.check(ch._bj == DC.Job.COMMONS and ch._bjt == F, "nothing worth doing, room: food by hand (%d, %d)" % [ch._bj, ch._bjt])
	cit.idle_mode &= ~32768
	ch._bj = DC.Job.NONE
	ch._next_work(0, 0, 0)
	t.check(ch._bj == DC.Job.NONE, "bit 32768 off: the round 2 rule, rests while the public food is not short")
	cit.idle_mode |= 32768
	cit.mark_dry(hid, F, Defs.DAY_TICKS, false)
	ch._bj = DC.Job.NONE
	ch._next_work(0, 0, 0)
	t.check(ch._bj == DC.Job.NONE, "food marked dry for the family: rests")
	cit._dry.clear()
	var add: int = cap * 3 / 4 - used + 1
	c.stock[S] = int(c.stock[S]) + add
	h._room_tick = -1
	t.check(not h.hand_food_room(), "three quarters full: no room for hand food")
	ch._bj = DC.Job.NONE
	ch._next_work(0, 0, 0)
	t.check(ch._bj == DC.Job.NONE, "three quarters full: rests")
	c.stock[S] = int(c.stock[S]) - add
	h._room_tick = -1
	ch._c = null
