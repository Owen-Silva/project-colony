extends RefCounted
## Lane power-coal: the town's own coal station burned nothing while the store held the coal its reserve named (a player
## who sets 200: dark for good with 200 in the store). Light for the whole town comes before the reserve. What an open
## public site waits for still stays, and so does everything for company stations and every other workshop.

const Defs = preload("res://sim/defs.gd")
const Automation = preload("res://sim/automation.gd")
const Industry = preload("res://sim/industry.gd")
const BrickT = preload("res://tests/test_bricks.gd")
const FirstT = preload("res://tests/test_brick_first.gd")
const CrewT = preload("res://tests/test_crew_post.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")
const Contract = preload("res://ui/contract.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const FT = preload("res://tests/test_first_turn.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const R = Defs.Res

## A chartered town with a coal station and a kiln, nothing waited for, and the player's coal reserve.
## [colony, station, kiln, sim] (keep the sim: the colony does not hold on to it)
static func _town(reserve: int) -> Array:
	var s = BrickT._asking()
	var c = s.colony
	CrewT.new()._crew(s, 6)
	var kiln := FirstT._shop(s, "kiln")
	var gen := BrickT._add(s, "coal_generator", BrickT._spot(s, 8, 5))     # with room for a pole and a shop beside it
	c.set_workers(int(gen.id), 2)
	gen.inp[R.COAL] = 0
	gen["fuel"] = 0
	for r in [R.LOGS, R.PLANKS, R.CUT_STONE, R.IRON, R.BRICKS, R.STONE]:
		FirstT._hold(c, r, FirstT._need(c, r) + 50)
	c.econ.gov.set_reserve(R.COAL, reserve)       # by the player: counts in full
	return [c, gen, kiln, s]

## What one worker of b fetches of the coal.
static func _fetch(c, b: Dictionary) -> int:
	for a in c.agents:
		if int(a.b) == int(b.id):
			c._release(a)
			a.task = {}
			var n: int = int(a.task.n) if c._haul_in(a, b, R.COAL) else 0
			return n
	return -1

func test_light_first_reserve_above_the_stock(t) -> void:
	var w := _town(200)
	var c = w[0]
	var h = c.cit_host
	FirstT._hold(c, R.COAL, 150)
	t.check(int(w[1].workers) > 0, "setup: somebody works at the station")
	t.check(h._state_keep(R.COAL) == 200 and h.makers_need(R.COAL) == 0 and FirstT._need(c, R.COAL) == 0, "setup: only the reserve holds coal back (%d)" % h._state_keep(R.COAL))
	t.check(h.avail_for(w[1], R.COAL) == 150, "the station may draw all of it: %d" % h.avail_for(w[1], R.COAL))
	t.check(h.avail_for(w[2], R.COAL) <= 0, "the kiln none: %d" % h.avail_for(w[2], R.COAL))
	var n := _fetch(c, w[1])
	t.check(n > 0 and n <= Automation.in_cap(w[1]), "and a worker fetches it: %d" % n)
	t.check(int(w[1].inp_inc[R.COAL]) == n and int(c.stock_reserved[R.COAL]) == n, "booked once on both sides")

func test_light_first_reserve_below_the_stock(t) -> void:
	var w := _town(50)
	var c = w[0]
	var h = c.cit_host
	FirstT._hold(c, R.COAL, 150)
	t.check(h.avail_for(w[1], R.COAL) == 150, "the station: %d" % h.avail_for(w[1], R.COAL))
	t.check(h.avail_for(w[2], R.COAL) == 100, "the kiln leaves the reserve: %d" % h.avail_for(w[2], R.COAL))

## What an open public site waits for stays, whoever asks.
func test_light_first_site_coal_stays(t) -> void:
	var w := _town(200)
	var c = w[0]
	var h = c.cit_host
	FirstT._hold(c, R.COAL, 150)
	h._site_need(0, R.COAL)                        # counted for this tick: 40 coal more from here on
	h._need[R.COAL] = 40
	t.check(h.avail_for(w[1], R.COAL) == 110, "40 are a site's: %d" % h.avail_for(w[1], R.COAL))
	h._need[R.COAL] = 150
	t.check(h.avail_for(w[1], R.COAL) <= 0 and _fetch(c, w[1]) == 0, "all are a site's: nothing is fetched")

func test_light_first_no_more_than_it_holds(t) -> void:
	var w := _town(200)
	var c = w[0]
	FirstT._hold(c, R.COAL, 150)
	w[1].inp[R.COAL] = Automation.in_cap(w[1])
	t.check(int(w[1].workers) > 0 and _fetch(c, w[1]) == 0, "its own store is full: nothing is fetched")
	t.check(int(w[1].inp_inc[R.COAL]) == 0 and int(c.stock_reserved[R.COAL]) == 0, "and nothing is booked")

func test_light_first_no_coal(t) -> void:
	var w := _town(200)
	var c = w[0]
	FirstT._hold(c, R.COAL, 0)
	t.check(c.cit_host.avail_for(w[1], R.COAL) <= 0 and _fetch(c, w[1]) == 0, "nothing to fetch")
	t.check(Industry.status(c, w[1]) == "no fuel", "and it says so: '%s'" % Industry.status(c, w[1]))

## A company's station, and a family's, leave the reserve as before.
func test_light_first_only_the_towns_own(t) -> void:
	var w := _town(120)
	var c = w[0]
	var h = c.cit_host
	FirstT._hold(c, R.COAL, 150)
	w[1]["eo"] = 1
	t.check(h.avail_for(w[1], R.COAL) == 30, "a company's leaves the reserve: %d" % h.avail_for(w[1], R.COAL))
	w[1].erase("eo")
	w[1]["own"] = 3
	t.check(h.avail_for(w[1], R.COAL) == int(c.cit.held(3, R.COAL)) - 120, "a family's too: %d" % h.avail_for(w[1], R.COAL))
	w[1]["own"] = 0
	t.check(h.avail_for(w[1], R.COAL) == 150, "the town's own does not: %d" % h.avail_for(w[1], R.COAL))

## Before the charter there is no reserve and nothing changes.
func test_light_first_before_the_charter(t) -> void:
	var s = CitT._town(515)
	var c = s.colony
	BrickT._techs(c)
	var gen := FirstT._shop(s, "coal_generator")
	FirstT._hold(c, R.COAL, 60)
	t.check(not c.cit.chartered and c.cit_host.avail_for(gen, R.COAL) == 60 - FirstT._need(c, R.COAL), "all but what sites need: %d" % c.cit_host.avail_for(gen, R.COAL))

# --- The first worker -------------------------------------------------------------------------------------------------

static func _free(h) -> int:
	var n := 0
	for aid in h.cit.crew_ids():
		var a = h.c.agent(int(aid))
		n += 1 if a != null and h._free_crew(a) else 0
	return n

## _town(200) with 150 coal, a public site open and no more free crew than stay free for it; the station stands empty
## and cold on one grid with a company's machine shop that has a worker. [colony, station, shop, sim]
static func _dark(t) -> Array:
	var w := _town(200)
	var s = w[3]
	var c = w[0]
	var h = c.cit_host
	var gen: Dictionary = w[1]
	h.cit.gov.crew_set = true          # nobody hires, and no workshop rests, while the test looks
	h.cit.idle_mode = 0
	h.cit.pub[R.FOOD] = int(h.cit.pub[R.FOOD]) + 5000
	c.stock[R.FOOD] = int(c.stock[R.FOOD]) + 5000
	for b in c.buildings:
		if b.done and h._state_staffs(b):
			c.set_workers(int(b.id), 0)
			h.held[int(b.id)] = 0
	h.held.erase(int(gen.id))
	CrewT.new()._crew(s, 6)
	var shop := BrickT._add(s, "machine_shop", Vector2i(int(gen.x) + 5, int(gen.y)))
	c.set_workers(int(shop.id), 1)
	shop["eo"] = 1
	BrickT._add(s, "power_pole", Vector2i(int(gen.x) + 3, int(gen.y) + 2))
	var guard := 0
	while _free(h) > h.staff_keep() and guard < 20:
		guard += 1
		FirstT._shop(s, "mason")
	FirstT._hold(c, R.COAL, 150)
	c.power.refresh(c)
	t.check(int(shop.workers) == 1 and c.power.net_of(int(gen.id)) != 0 and c.power.net_of(int(gen.id)) == c.power.net_of(int(shop.id)),
		"setup: station and shop on one grid, %d at the shop" % int(shop.workers))
	t.check(h._public_site_open() and _free(h) > 0 and _free(h) <= h.staff_keep() and int(gen.workers) == 0,
		"setup: a site is open, %d free, %d stay free for it" % [_free(h), h.staff_keep()])
	return [c, gen, shop, s]

static func _pass(h) -> void:
	h._staff_step(h.STAFF_TICKS - 1)

func test_light_first_empty_station_gets_one(t) -> void:
	var w := _dark(t)
	var h = w[0].cit_host
	t.check(h.pub_staff_why(int(w[1].id)) == "", "somebody comes, so no reason is shown: '%s'" % h.pub_staff_why(int(w[1].id)))
	_pass(h)
	t.check(int(w[1].workers) == 1, "one goes to the dark station: %d" % int(w[1].workers))
	for i in 8:
		_pass(h)
		t.check(int(w[1].workers) == 1, "and stays, pass %d" % i)

## Also once it burns: without it the grid would be short again.
func test_light_first_last_worker_stays(t) -> void:
	var w := _dark(t)
	var c = w[0]
	var h = c.cit_host
	for b in c.buildings:
		if b.done and h._state_staffs(b):
			c.set_workers(int(b.id), 1 if b == w[1] else 0)
	t.check(int(w[1].workers) == 1, "setup: only the station has a worker")
	t.check(h._busiest(false) == null, "cold: nobody is taken from it")
	w[1]["fuel"] = 100
	t.check(h._busiest(false) == null, "burning: nobody is taken from it")
	w[2]["fire"] = 1
	t.check(h._busiest(false) == w[1], "nothing wants power: its worker may go to the site")

func test_light_first_nobody_without_need(t) -> void:
	var w := _dark(t)
	var c = w[0]
	var h = c.cit_host
	var id := int(w[1].id)
	var none := func(why: String) -> void:
		_pass(h)
		t.check(int(w[1].workers) == 0, "%s: %d" % [why, int(w[1].workers)])
	t.check(h.staff(id, 0) == "", "the player sets 0")
	none.call("the player's 0 stays")
	h.held.erase(id)
	FirstT._hold(c, R.COAL, 0)
	t.check(h.pub_staff_why(id) == "Free crew finish a building first.", "no coal: '%s'" % h.pub_staff_why(id))
	none.call("no coal, nobody")
	FirstT._hold(c, R.COAL, 150)
	w[2]["fire"] = 1
	none.call("nothing wants power")
	w[2].erase("fire")
	w[1]["eo"] = 1
	none.call("a company staffs its own")
	w[1].erase("eo")
	var two := BrickT._add(w[3], "coal_generator", Vector2i(int(w[1].x), int(w[1].y) + 3))
	c.set_workers(int(two.id), 0)
	h.held[int(two.id)] = 0
	two["fuel"] = 100
	c.power.refresh(c)
	t.check(c.power.net_of(id) != 0 and c.power.net_of(int(two.id)) == c.power.net_of(id), "setup: a second station on the grid")
	h.held.erase(id)
	t.check(not h._light_first(w[1]), "another station gives enough: this one needs nobody")
	two["fuel"] = 0
	_pass(h)
	t.check(int(w[1].workers) == 1, "and with that one cold somebody comes: %d" % int(w[1].workers))

## _dark, but the public food is gone and `crew` crew members are at jobs: one at the station, the next at a mason. A
## public farm wants one person, and nobody is free. [colony, station, farm, mason, sim]
static func _hungry(t, crew: int) -> Array:
	var w := _dark(t)
	var s = w[3]
	var c = w[0]
	var h = c.cit_host
	for b in c.buildings:
		if b.done and h._state_staffs(b):
			c.set_workers(int(b.id), 0)
			h.held[int(b.id)] = 0
	h.held.erase(int(w[1].id))
	var left := crew
	for aid in h.cit.crew_ids().duplicate():
		if h._free_crew(c.agent(int(aid))):
			left -= 1
			if left < 0:
				h.cit.set_job(int(aid), CitT.DC.Job.NONE, 0)
	var mason := BrickT._add(s, "mason", BrickT._spot(s, 2, 2))
	var farm := BrickT._add(s, "farm", BrickT._spot(s, 4, 4))
	c.set_workers(int(farm.id), 0)
	h.held[int(farm.id)] = 1
	c.set_workers(int(w[1].id), 1)
	c.set_workers(int(mason.id), crew - 1)
	h.held[int(mason.id)] = crew - 1
	for r in Defs.FOOD_EAT_ORDER:
		h.cit.pub[int(r)] = 0
	h.cit.gov.crew_pay = 5
	c.power.refresh(c)
	t.check(h.food_low() and _free(h) == 0 and int(w[1].workers) == 1 and int(farm.workers) == 0 and int(mason.workers) == crew - 1 and h._light_first(w[1]),
		"setup: food low, %d free, station %d, farm %d, mason %d" % [_free(h), int(w[1].workers), int(farm.workers), int(mason.workers)])
	return [c, w[1], farm, mason, s]

## Food comes before light: with nobody else at work the station's last worker goes to the farm, and stays there; the next
## free crew member goes to the station.
func test_light_first_food_takes_the_last(t) -> void:
	var w := _hungry(t, 1)
	var h = w[0].cit_host
	for i in 4:
		_pass(h)
		t.check(int(w[2].workers) == 1 and int(w[1].workers) == 0, "pass %d: he works at the farm (farm %d, station %d)" % [i, int(w[2].workers), int(w[1].workers)])
	CrewT.new()._crew(w[4], 1)
	t.check(_free(h) == 1 and h.food_low(), "setup: one more crew member, free, and food still low")
	for i in 4:
		_pass(h)
		t.check(int(w[2].workers) == 1 and int(w[1].workers) == 1, "then pass %d: both have one (farm %d, station %d)" % [i, int(w[2].workers), int(w[1].workers)])

func test_light_first_food_takes_another_first(t) -> void:
	var w := _hungry(t, 2)
	var h = w[0].cit_host
	for i in 4:
		_pass(h)
		t.check(int(w[2].workers) == 1 and int(w[3].workers) == 0 and int(w[1].workers) == 1,
			"pass %d: the mason's goes (farm %d, mason %d, station %d)" % [i, int(w[2].workers), int(w[3].workers), int(w[1].workers)])

# --- Before the makers too, while the grid is short without it --------------------------------------------------------

## _dark with a kiln of the town's own that public sites wait for, and exactly the coal it still needs in the store.
## [colony, station, shop, sim, kiln, that coal]
static func _makers(t) -> Array:
	var w := _dark(t)
	var c = w[0]
	var h = c.cit_host
	var kiln = null
	for b in c.buildings:
		if b.kind == "kiln":
			kiln = b
	h.held.erase(int(kiln.id))
	FirstT._hold(c, R.BRICKS, 0)
	var need: int = h.makers_need(R.COAL)
	FirstT._hold(c, R.COAL, need)
	t.check(need > 0 and h.makers_need(R.COAL) == need and FirstT._need(c, R.COAL) == 0 and h._state_keep(R.COAL) == 200,
		"setup: the kiln waits for %d coal, all there is; no site wants any" % need)
	return [c, w[1], w[2], w[3], kiln, need]

func test_light_first_before_the_makers(t) -> void:
	var w := _makers(t)
	var c = w[0]
	var h = c.cit_host
	var gen: Dictionary = w[1]
	t.check(h.avail_for(gen, R.COAL) == int(w[5]), "a dark grid's station may draw it: %d of %d" % [h.avail_for(gen, R.COAL), int(w[5])])
	t.check(h.input_kept(gen) == -1 and h.kept_for(gen, R.COAL) == "", "and is told to leave it for nobody: %d '%s'" % [h.input_kept(gen), h.kept_for(gen, R.COAL)])
	t.check(h.avail_for(w[4], R.COAL) == int(w[5]), "the kiln may draw it too: %d" % h.avail_for(w[4], R.COAL))
	t.check(h.pub_staff_why(int(gen.id)) == "", "somebody comes: '%s'" % h.pub_staff_why(int(gen.id)))
	_pass(h)
	t.check(int(gen.workers) == 1, "one goes there: %d" % int(gen.workers))
	h._need_tick = -1
	t.check(_fetch(c, gen) > 0, "and fetches coal")

## Burning, it is still the one the grid needs: it does not go out again for the makers' sake.
func test_light_first_before_the_makers_while_it_burns(t) -> void:
	var w := _makers(t)
	var h = w[0].cit_host
	w[1]["fuel"] = 100
	h._need_tick = -1
	t.check(h.avail_for(w[1], R.COAL) == int(w[5]), "burning: %d of %d" % [h.avail_for(w[1], R.COAL), int(w[5])])

## A station the grid can do without leaves the makers' coal, and says for whom.
func test_light_first_makers_when_not_needed(t) -> void:
	var w := _makers(t)
	var c = w[0]
	var h = c.cit_host
	var gen: Dictionary = w[1]
	var left := func(why: String) -> void:
		h._need_tick = -1
		t.check(h.avail_for(gen, R.COAL) <= 0 and h.input_kept(gen) == R.COAL, "%s: it leaves the coal (%d)" % [why, h.avail_for(gen, R.COAL)])
		var say: String = h.kept_say(gen, R.COAL)
		t.check(h.kept_for(gen, R.COAL) == "kiln" and say.begins_with("Leaves the coal for the "), "%s: '%s'" % [why, say])
	w[2]["fire"] = 1
	left.call("nothing wants power")
	w[2].erase("fire")
	h._need_tick = -1
	t.check(h.avail_for(gen, R.COAL) == int(w[5]), "the shop works again: %d" % h.avail_for(gen, R.COAL))
	var two := BrickT._add(w[3], "coal_generator", Vector2i(int(gen.x), int(gen.y) + 3))
	c.set_workers(int(two.id), 0)
	h.held[int(two.id)] = 0
	two["fuel"] = 100
	c.power.refresh(c)
	t.check(c.power.net_of(int(two.id)) == c.power.net_of(int(gen.id)) and c.power.net_of(int(gen.id)) != 0, "setup: a second station on the grid")
	left.call("another station gives enough")
	h._need_tick = -1
	t.check(h.avail_for(two, R.COAL) == int(w[5]), "that one is needed: %d" % h.avail_for(two, R.COAL))
	two["fuel"] = 0
	h._need_tick = -1
	t.check(h.avail_for(gen, R.COAL) == int(w[5]), "and with that one cold both are: %d" % h.avail_for(gen, R.COAL))

## Only the town's own, and never what an open site itself waits for.
func test_light_first_makers_who_is_bound(t) -> void:
	var w := _makers(t)
	var h = w[0].cit_host
	w[1]["eo"] = 1
	h._need_tick = -1
	t.check(h.avail_for(w[1], R.COAL) <= 0 and h.input_kept(w[1]) == R.COAL, "a company's station leaves it: %d" % h.avail_for(w[1], R.COAL))
	w[1].erase("eo")
	h._need_tick = -1
	h._site_need(0, R.COAL)
	h._need[R.COAL] = int(w[5])
	t.check(h.avail_for(w[1], R.COAL) <= 0 and h.input_kept(w[1]) == R.COAL and h.kept_for(w[1], R.COAL) == "", "a site's own coal stays: %d" % h.avail_for(w[1], R.COAL))
	var say: String = h.kept_say(w[1], R.COAL)
	t.check(say.begins_with("Waits for coal: kept for building sites."), "and it says so: '%s'" % say)

## The station burnt the last of it: the kiln says what it waits for.
func test_light_first_makers_words_when_it_is_gone(t) -> void:
	var w := _makers(t)
	var c = w[0]
	c.set_workers(int(w[4].id), 1)
	w[4].inp[R.COAL] = 0
	FirstT._hold(c, R.COAL, 0)
	var lines := "\n".join(ColonyHud.building_lines(w[3], w[4]))
	t.check(int(w[4].workers) == 1 and lines.contains("No coal in the store.") and not lines.contains("town has enough"), "its panel: %s" % lines)
	var say: String = Contract.maker_line(c, "kiln")
	t.check(say == "Your kiln stands still: no coal in the store.", "the site that waits for bricks: '%s'" % say)
	w[4].inp[R.COAL] = 50
	say = Contract.maker_line(c, "kiln")
	t.check(say == "Your kiln makes bricks.", "with coal inside: '%s'" % say)

## The two grids hand each other the graph after a building is finished: the same as one built afresh, and nothing shared.
func test_light_first_grid_handed_over(t) -> void:
	var w := _dark(t)
	var c = w[0]
	var p = c.power
	var same := func(why: String) -> void:
		var fresh = p.get_script().new()
		fresh.refresh(c)
		for g in [p, p._look]:
			g._resum(c)
			t.check(g.networks == fresh.networks and g.links == fresh.links and g._net == fresh._net and g._g_fl == fresh._g_fl and g._g_nodes == fresh._g_nodes,
				"%s: %s as built afresh" % [why, "the live grid" if g == p else "the second"])
		t.check(not p.networks.is_empty() and not is_same(p.networks[0], p._look.networks[0]) and is_same(p._g_by[p.networks[0].id], p.networks[0]), "%s: own rows" % why)
	p.short_without(c, w[1])
	BrickT._add(w[3], "power_pole", Vector2i(int(w[1].x) + 3, int(w[1].y) + 4))
	p.short_without(c, w[1])      # the second grid first, the live one takes it
	p.tick_second(c, {})
	same.call("asked first")
	BrickT._add(w[3], "power_pole", Vector2i(int(w[1].x) + 3, int(w[1].y) + 6))
	p.tick_second(c, {})          # the live one first
	t.check(p.short_without(c, w[1]), "the dark station is needed")
	same.call("summed first")
	w[2]["fire"] = 1
	t.check(not p.short_without(c, w[1]), "nothing wants power: it is not")

## The poles are measured only against what stands near them: the same wires in the same order, and the same networks, as
## all measured against all. Ranges of today and of long wires, and a crowd across the seam of the world.
func test_light_first_wires_as_all_against_all(t) -> void:
	const Power = preload("res://sim/power.gd")
	var s = BrickT._asking()
	var c = s.colony
	var keep: Array = c.buildings
	var roll := 12345
	for x0 in [0, 700, Defs.WORLD_W - 30]:
		var list: Array = []
		for i in 160:
			roll = (roll * 1103515245 + 12345) % 2147483648
			var kind: String = ["power_pole", "machine_shop", "coal_generator", "machine_shop", "wind_turbine"][(roll >> 8) % 5]
			roll = (roll * 1103515245 + 12345) % 2147483648
			var px: int = x0 + (roll >> 8) % 100      # wide enough for more than one network
			roll = (roll * 1103515245 + 12345) % 2147483648
			var b: Dictionary = c._new_building(kind, posmod(px, Defs.WORLD_W), 40 + (roll >> 8) % 60)
			b["id"] = 100000 + i
			b["done"] = true
			list.append(b)
		c.buildings = list
		var p = Power.new()
		p.refresh(c)
		var lr: int = Power.link_range(c)
		var rr: int = Power.reach_range(c)
		var nodes: Array = p._g_nodes
		var links: Array = []
		var head := {}                            # id -> the smallest id it hangs together with
		for b in nodes:
			head[int(b.id)] = int(b.id)
		for i in nodes.size():
			var a: Dictionary = nodes[i]
			if not Power.is_pole(a):
				continue
			for j in nodes.size():
				var o: Dictionary = nodes[j]
				var ok := false
				if Power.is_pole(o):
					ok = j > i and Defs.tile_dist(Vector2i(a.x, a.y), Vector2i(o.x, o.y)) <= lr
				else:
					ok = Power.dist_to_foot(Vector2i(a.x, a.y), o) <= rr
				if ok:
					links.append([mini(a.id, o.id), maxi(a.id, o.id)])
					var one := mini(head[int(a.id)], head[int(o.id)])
					var gone := maxi(head[int(a.id)], head[int(o.id)])
					for id in head:
						if head[id] == gone:
							head[id] = one
		t.check(links.size() > 50 and p.links == links, "x %d: %d wires, the same in the same order (%d)" % [x0, p.links.size(), links.size()])
		var wrong := 0
		for i in nodes.size():
			for j in i:
				var na: int = p.net_of(int(nodes[i].id))
				var nb: int = p.net_of(int(nodes[j].id))
				if (na != 0 and na == nb) != (head[int(nodes[i].id)] == head[int(nodes[j].id)]):
					wrong += 1
		t.check(wrong == 0 and p.networks.size() > 1, "x %d: %d networks, %d pairs wrong" % [x0, p.networks.size(), wrong])
	c.buildings = keep

## short_without stops as soon as it knows: the same answer as the whole sum, for a station with more, just enough and
## too little beside it. Asked twice: the second time it starts with the machines that settled the first answer, and
## the first time in a new round with the ones that settled the round before.
func test_light_first_short_as_the_whole_sum(t) -> void:
	var w := _dark(t)
	var c = w[0]
	var p = c.power
	var seen := {}
	var told := 0
	for fuel in [0, 5]:
		for fire in [0, 1]:
			for hands in [0, 2]:
				w[1]["fuel"] = fuel
				w[2]["fire"] = fire
				var had: int = w[2].workers
				w[2]["workers"] = hands
				var fresh = p.get_script().new()
				fresh.refresh(c)
				for b in c.buildings:
					if b == null or not b.done or not p.is_generator(b):
						continue
					var n: Dictionary = fresh.network(fresh.net_of(int(b.id)))
					var want: bool = not n.is_empty() and int(n.demand) > int(n.supply) - p.gen_output(c, b, p.wind_pct(c))
					seen[want] = true
					for turn in 2:
						t.check(p.short_without(c, b) == want, "fuel %d fire %d hands %d, %s, turn %d: %s" % [fuel, fire, hands, b.kind, turn, want])
					told = maxi(told, p._look._told.size())
				w[2]["workers"] = had
	t.check(seen.size() == 2, "setup: both answers were asked for")
	t.check(told > 0, "setup: an order was remembered")

## The dark station's grid with three machine shops, in building order: a company's (it rests), one with the player's stop
## line, one of the town's own. Which of them settled the station's question last time is remembered, and not saved.
## [host sim, station, own shop]
## The setup changes the town by hand inside one tick (the firms' rows, workers, a site), after the host has taken its
## once-a-tick counts: drop them, as a new tick would, so that the host counts the town as it now stands.
static func _drop_counts(h) -> void:
	h._fr_tick = -1
	h._need_tick = -1
	h._mk_tick = -1

static func _remembered(t) -> Array:
	var w := _dark(t)
	var c = w[0]
	var h = c.cit_host
	var gen: Dictionary = w[1]
	var e = c.econ
	var rows: Array = e.cit_hand.get("rows", []).duplicate(true)
	var fid := -1
	var most := -1
	for f in e.firms.n:                  # the company with the most people, so that the shop keeps somebody
		var n := 0
		for k in DE.WORK_CLS:
			n += int(e.labor.workers_at(DE.ACC_FIRM + f, k))
		if e.firms.status[f] != DE.FS_FREE and n > most:
			most = n
			fid = f
	rows.append([int(w[2].id), fid, 0, int(e.firms.serial[maxi(fid, 0)]), -1])
	e.cit_hand["rows"] = rows
	var stop := BrickT._add(w[3], "machine_shop", Vector2i(int(gen.x), int(gen.y) + 3))
	var own := BrickT._add(w[3], "machine_shop", Vector2i(int(gen.x) + 5, int(gen.y) + 3))
	h.cit.idle_mode = 16
	for row in Automation.inputs(own):
		c.econ.gov.set_reserve(int(row[0]), 0)
		FirstT._hold(c, int(row[0]), FirstT._need(c, int(row[0])) + 300)
	FirstT._hold(c, Automation.output_res(c, own), 0)
	c.set_workers(int(stop.id), 0)
	c.set_workers(int(own.id), 1)
	h.held.erase(int(own.id))
	w[2]["workers"] = maxi(1, int(w[2].workers))
	var at: Vector2i = BrickT._spot(w[3], 3, 3)
	c._add_building(c._new_building("house", at.x, at.y))   # an open public site, so that goods reach one
	c.power.refresh(c)
	_drop_counts(h)
	t.check(fid >= 0 and h.firm_rests(w[2]) and not h.firm_rests(own) and not h.pub_stocked(own) and int(own.workers) == 1,
		"setup: the company's shop rests, the town's own works")
	t.check(c.power.net_of(int(own.id)) == c.power.net_of(int(gen.id)) and c.power.net_of(int(stop.id)) == c.power.net_of(int(gen.id)), "setup: all on one grid")
	t.check(c.power.short_without(c, gen) and c.power._look._told.get(int(gen.id), {}).has(int(own.id)), "setup: the town's own shop settled it")
	stop["workers"] = 1
	stop["target"] = 5000
	return [w[3], gen, own]

## The host asks the shop it remembers first, a friend who has just loaded the game the first one in building order. What
## the town counts once a tick must be counted at the same moment on both: goods that reach a site later in the tick
## would be in one count and not in the other.
func test_light_first_asked_in_any_order(t) -> void:
	var w := _remembered(t)
	var h = w[0]
	var l = FT._load(FT.SaveSystem.to_json(h, 1))
	t.check(l != null and l.colony.power._look == null, "setup: the friend's copy remembers nothing")
	l.colony.cit.idle_mode = h.colony.cit.idle_mode   # a run setting, not saved (as in test_citizens_schools)
	var counted := []
	var left := []
	for s in [h, l]:
		var c = s.colony
		var ch = c.cit_host
		s._forget_tick()
		var gen: Dictionary = c.building(int(w[1].id))
		t.check(c.power.short_without(c, gen), "the grid is short without the station")
		var now := int(s.tick)
		counted.append([ch._fr_tick == now, ch._need_tick == now, ch._mk_tick == now])
		var n := []
		for b in c.buildings:                      # a load of each good reaches each open site
			if not b.done and int(b.get("own", 0)) == 0:
				var cost: Array = Defs.cost_of(b)
				for q in mini(cost.size(), Defs.RES_COUNT):
					if int(cost[q]) > int(b.delivered[q]):
						b.delivered[q] = int(b.delivered[q]) + 1
						n.append(ch._site_need(0, q))
		left.append(n)
	print("  [any order] counted host %s, friend %s; the sites' need host %s, friend %s" % [counted[0], counted[1], left[0], left[1]])
	t.check(not left[0].is_empty(), "setup: a site takes goods")
	t.check(counted[0] == counted[1], "the same counts are taken: host %s, friend %s" % [counted[0], counted[1]])
	t.check(left[0] == left[1], "and say the same later in the tick: host %s, friend %s" % [left[0], left[1]])

## Both play on, and a third copy that forgets the order at every step (a friend may join at any tick).
func test_light_first_loaded_plays_the_same(t) -> void:
	var w := _remembered(t)
	var h = w[0]
	var id := int(w[1].id)
	for i in 50:
		h.step()
	var text: String = FT.SaveSystem.to_json(h, 1)
	var l = FT._load(text)
	var f = FT._load(text)
	for s in [l, f]:
		s.colony.cit.idle_mode = h.colony.cit.idle_mode   # a run setting, not saved: _remembered set the host's
	var d := FT._apart(h, l)
	t.check(d == "", "setup: the copy is the host's world: %s" % d)
	var asked := 0
	var other := 0
	var at := -1
	for i in 1500:
		f.colony.power._look = null
		for s in [h, l, f]:
			s.step()
		var a: Dictionary = h.colony.power._look._told.get(id, {}) if h.colony.power._look != null else {}
		var b: Dictionary = f.colony.power._look._told.get(id, {}) if f.colony.power._look != null else {}
		asked += 1 if not b.is_empty() else 0
		other += 1 if not b.is_empty() and a.keys() != b.keys() else 0
		var x: int = FT.Lockstep.state_hash(h)
		if x != FT.Lockstep.state_hash(l) or x != FT.Lockstep.state_hash(f):
			at = i + 1
			break
	print("  [loaded] asked in %d of 1500 steps, in %d the host by another machine; station workers %d, apart at %d" % [asked, other, int(h.colony.building(id).workers), at])
	t.check(asked > 0, "setup: the question was asked while they played")
	t.check(at < 0, "equal at every step: apart at %d %s" % [at, FT._apart(h, l) if at >= 0 else ""])
