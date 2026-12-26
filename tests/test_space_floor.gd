extends RefCounted
## Lane space-test (B1): a town that may build a launch pad keeps one building's worth of its goods too, and a rocket being
## built on the pad holds back what it still takes, as a placed building does. A town without space keeps what it always kept.

const Defs = preload("res://sim/defs.gd")
const Pad = preload("res://sim/space/pad.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const PadT = preload("res://tests/test_space_pad.gd")
const OpenT = preload("res://tests/test_space_open.gd")
const R = Defs.Res
const SPACE_TECH := ["electronics", "space_alloys", "rocketry", "space_flight"]
## What the floor counted before this lane.
static func _old() -> Array:
	return [Defs.BUILDINGS, Defs.BUILDINGS_S3, Defs.BUILDINGS_ARMY, Defs.BUILDINGS_MODERN, Defs.BUILDINGS_JOBS, Defs.BUILDINGS_OUTPOST,
		Defs.transport_rows()]

static func _old_floor(c, r: int) -> int:
	var most := 0
	for cat: Dictionary in _old():
		for kind in cat:
			var d: Dictionary = Defs.bdef(String(kind))
			var cost: Array = d.get("cost", [])
			if bool(d.get("buildable", true)) and c.tech.kind_unlocked(String(kind)) and r < cost.size():
				most = maxi(most, int(cost[r]))
	return most

## A chartered citizens town that knows it all, and (with `pad`) a finished launch pad. -> [sim, pad]
static func _town(pad := true) -> Array:
	var s = PayT._town_signed()
	OpenT._tree(s.colony.tech)
	for id in SPACE_TECH:
		s.colony.tech.done[id] = true
	s.colony.tech.chartered = true
	if not pad:
		return [s, {}]
	var p := PadT._spot(s, 9, 9)
	return [s, PadT._add(s, "launch_pad", p.x, p.y)]

static func _need(c, r: int) -> int:
	c.cit_host._need_tick = -1
	return int(c.cit_host._site_need(0, r))

func test_space_floor_knows_the_pad(t) -> void:
	var c = _town(false)[0].colony
	var h = c.cit_host
	t.check(c.tech.kind_unlocked("launch_pad") and c.tech.kind_unlocked("alloy_foundry"), "setup: the town may build the pad and the plants")
	for e in [[R.STEEL, 60], [R.CONCRETE, 120], [R.ELECTRONICS, 30]]:
		t.check(int(h._build_floor(e[0])) == maxi(int(e[1]), _old_floor(c, e[0])), "%s: one pad's worth is %d, the floor %d" % [Defs.RES_IDS[e[0]], e[1], h._build_floor(e[0])])
	for id in SPACE_TECH:
		c.tech.done.erase(id)
	var other: Array = []
	for r in Defs.RES_COUNT:
		if int(h._build_floor(r)) != _old_floor(c, r):
			other.append(Defs.RES_IDS[r])
	t.check(other.is_empty(), "without the space research the floor is what it was: %s" % [other])

func test_space_floor_rocket_holds_its_goods(t) -> void:
	var got := _town()
	var s = got[0]
	var c = s.colony
	var h = c.cit_host
	var b: Dictionary = got[1]
	var id := int(b.id)
	var before: Array = PadT.WHOLE.map(func(e): return _need(c, e[0]))
	t.check(Pad.order(c, id, true) == "", "a rocket is ordered")
	for i in PadT.WHOLE.size():
		var e: Array = PadT.WHOLE[i]
		var whole: int = int(e[1]) + int(e[2])
		t.check(_need(c, e[0]) - int(before[i]) == whole, "%s: the rocket holds back %d, wanted %d" % [Defs.RES_IDS[e[0]], _need(c, e[0]) - int(before[i]), whole])
	# What lies on the pad already is no longer waited for.
	b.inp[R.STEEL] = 8
	t.check(_need(c, R.STEEL) - int(before[0]) == 40, "8 steel on the pad: 40 to go")
	b.inp[R.STEEL] = 0
	# A workshop and a level up leave it lying, the pad itself may take it.
	var shop: Dictionary = {}
	for x in c.buildings:
		if x.done and int(x.get("own", 0)) == 0 and String(x.kind) != "launch_pad":
			shop = x
			break
	t.check(not shop.is_empty(), "setup: another public building")
	h._need_tick = -1
	var have := int(c.cit.held(0, R.STEEL))
	if have <= 0:
		c.deposit(R.STEEL, 30)
		have = int(c.cit.held(0, R.STEEL))
	t.check(have > 0, "setup: steel in the store (%d)" % have)
	h._need_tick = -1
	t.check(int(h.avail_for(shop, R.STEEL)) <= have - 48, "a workshop leaves the rocket's steel: %d of %d" % [h.avail_for(shop, R.STEEL), have])
	t.check(int(h.avail_up(shop, R.STEEL)) <= have - 48, "a level up too: %d" % h.avail_up(shop, R.STEEL))
	t.check(int(h.avail_for(b, R.STEEL)) == have - int(before[0]), "the pad may take it: %d of %d" % [h.avail_for(b, R.STEEL), have])
	# Nobody can walk there: it counts with the far ones, and holds nothing back.
	b["unreach"] = int(c.tick) + 1000
	t.check(_need(c, R.STEEL) == int(before[0]) and int(h.cit_public_need(R.STEEL)) >= 48, "out of reach: counted apart")
	b.erase("unreach")
	t.check(int(h.cit_public_need_now(R.STEEL)) == int(h.cit_public_need(R.STEEL)), "the panel counts the same")
	# Built and full, or stopped: nothing more is held.
	b.rk = {"s": 5, "n": 0}
	t.check(_need(c, R.FUEL) == int(before[4]), "a full rocket waits for nothing")
	b.rk = {"s": 0, "n": 0}
	t.check(Pad.order(c, id, false) == "" and _need(c, R.STEEL) == int(before[0]), "stopped: nothing is held back")

## Lane space-join-9 (v0.3.4 took good_waited_for out of HostColony._held_back into its two callers; the pad's exception
## stays inside it): a rocket is the state's own work, so its goods go to the pad even below the state's reserve, while a
## workshop beside it leaves the reserve lying. Both callers (avail_for, input_kept) ask _held_back, so both see it.
func test_space_floor_pad_draws_under_the_reserve(t) -> void:
	var got := _town()
	var s = got[0]
	var c = s.colony
	var h = c.cit_host
	var b: Dictionary = got[1]
	var r: int = R.STEEL
	t.check(Pad.order(c, int(b.id), true) == "", "a rocket is ordered")
	t.check(bool(c.cit.chartered), "setup: a chartered town")
	var shop: Dictionary = {}
	for x in c.buildings:
		if x.done and int(x.get("own", 0)) == 0 and String(x.kind) != "launch_pad" and String(x.kind) != "coal_generator" \
				and not Defs.TOWN_MAKERS.has(String(x.kind)):
			shop = x
			break
	t.check(not shop.is_empty(), "setup: another public building")
	c.deposit(R.STEEL, 30)
	c.econ.gov.set_reserve(r, 0)
	h._need_tick = -1
	var pad0: int = h.avail_for(b, r)
	var shop0: int = h.avail_for(shop, r)
	var kept0: int = h.input_kept(b)
	c.econ.gov.set_reserve(r, 1000)          # the player's reserve: counted in full
	h._need_tick = -1
	t.check(int(h._state_keep(r)) == 1000, "setup: the state keeps 1000 steel (%d)" % h._state_keep(r))
	t.check(int(h.avail_for(shop, r)) < shop0, "a workshop leaves the reserve lying: %d, was %d" % [h.avail_for(shop, r), shop0])
	t.check(int(h._held_back(b, r)) == 0, "the town holds nothing back from the pad: %d" % h._held_back(b, r))
	t.check(int(h.avail_for(b, r)) == pad0, "the pad may take the rocket's steel below the reserve: %d, was %d" % [h.avail_for(b, r), pad0])
	t.check(int(h.input_kept(b)) == kept0, "and nobody is kept from the pad for it: %d, was %d" % [h.input_kept(b), kept0])
