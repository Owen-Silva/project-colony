extends RefCounted
## Lane power-coal: the town's own coal station burned nothing while the store held the coal its reserve named (a player
## who sets 200: dark for good with 200 in the store). Light for the whole town comes before the reserve. What an open
## public site waits for still stays, and so does everything for company stations and every other workshop.

const Defs = preload("res://sim/defs.gd")
const Automation = preload("res://sim/automation.gd")
const Industry = preload("res://sim/industry.gd")
const BrickT = preload("res://tests/test_bricks.gd")
const FirstT = preload("res://tests/test_brick_first.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")
const R = Defs.Res

## A chartered town with a coal station and a kiln, nothing waited for, and the player's coal reserve.
## [colony, station, kiln, sim] (keep the sim: the colony does not hold on to it)
static func _town(reserve: int) -> Array:
	var s = BrickT._asking()
	var c = s.colony
	var kiln := FirstT._shop(s, "kiln")
	var gen := FirstT._shop(s, "coal_generator")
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
	t.check(_fetch(c, w[1]) == 0, "its own store is full: nothing is fetched")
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
