extends RefCounted
## Army supply tests (stage 5, lane A6 reduced cut: sim/army/supply.gd). Food draw-down away from home and the
## refill on return; out-of-supply entry and exit at the exact boundary ticks (slices and settles agree); turret
## ammo: no shot at 0, restock request -> claim -> deliver -> fires again; fuel as a new resource id with no code
## change; same inputs -> same hash; the empty state adds nothing to the hash or the save; a JSON save round trip
## that keeps running identically; members' ammo top-up from the squad reserve. Prints an empty-tick micro-bench.

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Supply = preload("res://sim/army/supply.gd")
const Squads = preload("res://sim/army/squads.gd")

const DAY := Defs.DAY_TICKS

class FakeArmy:
	var squads
	var ammo := PackedInt32Array()
	var ammomax := PackedInt32Array()

## True when every value (recursively) is an int, String or bool: no floats.
static func _no_floats(v) -> bool:
	match typeof(v):
		TYPE_FLOAT:
			return false
		TYPE_DICTIONARY:
			for k in v:
				if not _no_floats(v[k]):
					return false
		TYPE_ARRAY:
			for e in v:
				if not _no_floats(e):
					return false
	return true

static func _ticks(s, a: int, b: int) -> void:
	for t in range(a, b):
		s.tick(t)

# --- Draw-down and refill -------------------------------------------------------------------------------

func test_army_supply_drawdown_and_refill(t) -> void:
	var s = Supply.new()
	var q = Squads.new()
	var sq: int = q.create(AD.Faction.PLAYER)
	s.attach_squads(q)
	s.add_squad(sq, 0)
	t.check(s.amount(sq, "food", 0) == Supply.SQUAD_FOOD_CAP and s.cap_of(sq, "food") == 3000, "a new squad is full: 3 days")
	t.check(s.amount(sq, "food", 5 * DAY) == 3000 and not s.is_away(sq), "at home nothing burns")
	t.check(q.food[sq] == 300 and q.hungry[sq] == 0, "squads.food mirrors 3.00 days")
	var t0 := 1000
	s.set_home(sq, false, t0)
	t.check(s.is_away(sq), "left home")
	t.check(s.amount(sq, "food", t0) == 3000, "full on the leaving tick")
	t.check(s.amount(sq, "food", t0 + 126) == 2993, "126 ticks = 7 milli-days (floor)")
	t.check(s.amount(sq, "food", t0 + DAY / 2) == 2500, "half a day away: 2.5 days left")
	t.check(s.amount(sq, "food", t0 + DAY) == 2000 and s.days_left(sq, t0 + DAY) == 200, "one day away: 2 days left")
	t.check(s.amount(sq, "ammo", t0 + DAY) == Supply.SQUAD_AMMO_CAP, "ammo does not burn with time")
	_ticks(s, t0 + DAY - Supply.SLICE + 1, t0 + DAY + 1)       # the slice lands within the last SLICE ticks: food 2000..2002
	t.check(q.food[sq] == 200, "a slice writes squads.food (days x 100): %d" % q.food[sq])
	t.check(s.draw(sq, "ammo", 50, t0 + DAY) == 50 and s.amount(sq, "ammo", t0 + DAY) == 70, "draw takes from the reserve")
	var back := t0 + DAY + 100
	s.set_home(sq, true, back)
	t.check(not s.is_away(sq), "home again")
	t.check(s.amount(sq, "food", back) == 3000 and s.amount(sq, "ammo", back) == Supply.SQUAD_AMMO_CAP, "refilled to cap at home")
	t.check(q.food[sq] == 300, "squads.food back to 3.00 days")
	s.set_home(sq, false, back + 10)
	t.check(s.amount(sq, "food", back + 10 + DAY) == 2000, "the clock restarts at the new leave tick")
	s.set_home(sq, false, back + 20)
	t.check(s.amount(sq, "food", back + 10 + DAY) == 2000, "set_home with the same state is a no-op")

# --- Out of supply boundary ----------------------------------------------------------------------------

func test_army_supply_out_boundary_exact(t) -> void:
	var s = Supply.new()
	var q = Squads.new()
	var sq: int = q.create(AD.Faction.PLAYER)
	s.attach_squads(q)
	s.add_squad(sq, 0)
	var t0 := 777
	s.set_home(sq, false, t0)
	var e: int = s.empty_tick(sq, "food")
	t.check(e == t0 + 3 * DAY, "3 days of food run out at t0 + 3 days: %d" % e)
	t.check(not s.is_out(sq, e - 1) and s.is_out(sq, e), "exact query: in supply at e-1, out at e")
	t.check(s.morale_bp_at(sq, e - 1) == 0 and s.morale_bp_at(sq, e) == Supply.OUT_MORALE_BP, "morale penalty starts at e")
	t.check(s.amount(sq, "food", e - 1) == 1 and s.amount(sq, "food", e) == 0, "1 milli-day left at e-1")
	_ticks(s, e - 40, e)
	t.check(not s.out_flag(sq) and q.hungry[sq] == 0 and s.out_since(sq) == -1, "slices before e: still in supply")
	_ticks(s, e, e + 40)
	t.check(s.out_flag(sq) and s.out_since(sq) == e, "slice after e: out, entry stamped at exactly e (%d)" % s.out_since(sq))
	t.check(q.hungry[sq] == 1 and s.morale_bp(sq) == Supply.OUT_MORALE_BP, "squads.hungry set: morale.gd applies -1500")
	t.check(Supply.OUT_MORALE_BP == AD.HUNGRY_MORALE, "the penalty is morale.gd's hungry penalty")
	var r := e + 500
	t.check(s.is_out(sq, r - 1), "still out the tick before it is home")
	s.set_home(sq, true, r)
	t.check(not s.is_out(sq, r) and not s.out_flag(sq) and s.out_since(sq) == -1, "home at r: out of supply ends at r")
	t.check(q.hungry[sq] == 0 and s.morale_bp(sq) == 0, "squads.hungry cleared on the return tick")
	# A boundary that does not divide evenly: 2999 milli-days -> ceil(2999 * DAY / 1000) ticks.
	var t1 := r + 10
	s.set_home(sq, false, t1)
	t.check(s.draw(sq, "food", 1, t1) == 1, "draw 1 milli-day")
	var e2: int = s.empty_tick(sq, "food")
	t.check(e2 == t1 + (2999 * DAY + 999) / 1000, "uneven boundary: %d" % (e2 - t1))
	t.check(s.amount(sq, "food", e2 - 1) == 1 and s.amount(sq, "food", e2) == 0, "food 1 at e2-1, 0 at e2")
	t.check(not s.is_out(sq, e2 - 1) and s.is_out(sq, e2), "out exactly at e2")
	# No slice ran: a later settle (a draw) still stamps the exact entry tick.
	s.draw(sq, "ammo", 1, e2 + 999)
	t.check(s.out_flag(sq) and s.out_since(sq) == e2, "settle after the boundary stamps e2, not the settle tick")
	# Drawing the last food while away = out at that tick.
	s.set_home(sq, true, e2 + 1000)
	var t2 := e2 + 2000
	s.set_home(sq, false, t2)
	t.check(s.draw(sq, "food", 5000, t2 + 5) == 3000, "draw is capped by what is there")
	t.check(s.out_flag(sq) and s.out_since(sq) == t2 + 5 and q.hungry[sq] == 1, "emptied by a draw: out at that tick")

# --- Turret ammo -----------------------------------------------------------------------------------------

func test_army_supply_turret_ammo_restock(t) -> void:
	var s = Supply.new()
	s.add_turret(77, 0, {"ammo": 10})
	t.check(s.can_fire(77) and s.turret_amount(77, "ammo") == 10, "a new turret is full")
	for i in 4:
		t.check(s.fire(77, i), "shot %d" % i)
	t.check(s.request_amount(77, "ammo") == 0 and s.find_request("ammo") == -1, "6/10: above the 50 % threshold, no request")
	t.check(s.fire(77, 4), "shot 5")
	t.check(s.request_amount(77, "ammo") == 5 and s.find_request("ammo") == 77, "5/10: a request opens at once")
	for i in 5:
		t.check(s.fire(77, 5 + i), "shot %d" % (6 + i))
	t.check(s.turret_amount(77, "ammo") == 0, "dry")
	t.check(not s.can_fire(77) and not s.fire(77, 20), "0 ammo: can_fire false, fire refuses")
	t.check(s.turret_amount(77, "ammo") == 0, "a refused shot spends nothing")
	t.check(s.claim_request(77, "ammo", 9, 30) == 10, "the hauler claims the whole need (cap - current)")
	t.check(s.claimed_by(77, "ammo") == 9 and s.find_request("ammo") == -1, "a claimed request is not offered again")
	t.check(s.claim_request(77, "ammo", 8, 31) == 0, "a second hauler cannot claim it")
	t.check(s.deliver(77, "ammo", 12, 9, 40) == 10, "delivery takes what fits (10 of 12)")
	t.check(s.can_fire(77) and s.fire(77, 41), "restocked: fires again")
	t.check(s.request_amount(77, "ammo") == 0 and s.claimed_by(77, "ammo") == -1, "request closed")
	t.check(s.can_fire(5) and s.fire(5, 50), "an untracked turret is not supply's business")
	s.remove_turret(77)
	t.check(s.is_empty() and not s.has_turret(77), "removed")

func test_army_supply_request_order_and_claims(t) -> void:
	var s = Supply.new()
	s.add_turret(3, 0, {"ammo": 10})
	s.add_turret(2, 0, {"ammo": 10})
	s.add_turret(1, 0, {"ammo": 100})
	for i in 6:
		s.fire(3, i); s.fire(2, i)
	for i in 50:
		s.fire(1, i)
	t.check(s.find_request("ammo") == 2, "40 % beats 50 %; a tie goes to the lower key")
	t.check(s.claim_request(2, "ammo", 7, 60) == 6 and s.claim_request(3, "ammo", 7, 60) == 6, "one hauler, two claims")
	t.check(s.find_request("ammo") == 1, "claimed requests are skipped")
	s.unclaim_by(7)
	t.check(s.find_request("ammo") == 2 and s.claimed_by(3, "ammo") == -1, "unclaim_by reopens every claim of a dead hauler")
	s.claim_request(2, "ammo", 4, 70)
	t.check(s.deliver(2, "ammo", 1, 4, 80) == 1, "a partial delivery")
	t.check(s.request_amount(2, "ammo") == 5 and s.claimed_by(2, "ammo") == -1, "still <= 50 %: the request reopens for the rest")
	s.add_turret(9, 90, {"ammo": 10}, false)
	t.check(s.request_amount(9, "ammo") == 10 and s.find_request("ammo") == 9, "a turret built empty asks at once")
	var reqs: Array = s.open_requests()
	t.check(reqs.size() == 4 and int(reqs[0].key) == 1 and int(reqs[3].key) == 9, "open_requests ascending key: %s" % str(reqs))

# --- Fuel: a new resource id, no code change -------------------------------------------------------------

func test_army_supply_fuel_new_id(t) -> void:
	var s = Supply.new()
	s.add_squad(0, 0)
	s.add_turret(40, 0)
	s.set_home(0, false, 50)
	var food_before: int = s.amount(0, "food", 50 + DAY)
	s.define_res("fuel", 2000, true)                 # 2 units per game day... x1000: 2000 per day, vital
	t.check(s.res_index("fuel") >= 0, "fuel defined")
	t.check(s.amount(0, "food", 50 + DAY) == food_before and s.turret_amount(40, "ammo") == Supply.TURRET_AMMO_CAP, "existing holders keep their amounts")
	t.check(s.amount(0, "fuel", 50 + DAY) == 0 and not s.is_out(0, 50 + DAY), "a holder without a fuel cap is never out for fuel")
	s.add_squad(1, 0, {"food": 3000, "fuel": 1000})
	s.set_home(1, false, 100)
	var e: int = s.empty_tick(1, "fuel")
	t.check(e == 100 + 1000 * DAY / 2000, "fuel runs out at 100 + half a day: %d" % e)
	t.check(not s.is_out(1, e - 1) and s.is_out(1, e), "out of fuel = out of supply at exactly e (vital)")
	t.check(s.amount(1, "food", e) == 2500, "food still there")
	s.set_home(1, true, e + 5)
	t.check(s.amount(1, "fuel", e + 5) == 1000 and not s.is_out(1, e + 5), "refuelled at home")
	s.add_turret(41, 0, {"ammo": 5, "fuel": 10}, false)
	t.check(s.find_request("fuel") == 41 and s.claim_request(41, "fuel", 3, 1) == 10, "fuel restock request")
	t.check(s.deliver(41, "fuel", 10, 3, 2) == 10 and s.turret_amount(41, "fuel") == 10, "fuel delivered")
	t.check(not s.can_fire(41), "fuel is not ammo")
	s.add_squad(2, 0, {"water": 5})
	t.check(s.res_index("water") >= 0 and s.amount(2, "water", 0) == 5, "an unknown cap id is defined on the fly")

# --- Hash ------------------------------------------------------------------------------------------------

static func _scenario(extra_shot: bool) -> PackedInt32Array:
	var s = Supply.new()
	var q = Squads.new()
	s.attach_squads(q)
	for i in 3:
		s.add_squad(q.create(AD.Faction.PLAYER), 0)
	s.add_turret(100, 0)
	s.add_turret(101, 0, {"ammo": 20})
	s.set_home(0, false, 10)
	s.set_home(2, false, 20)
	for tk in range(0, 3 * DAY + 200, 7):
		s.tick(tk)
		if tk % 701 == 0:
			s.draw(2, "food", 3, tk)
			s.fire(101, tk)
	if extra_shot:
		s.fire(100, 3 * DAY + 300)
	s.claim_request(101, "ammo", 4, 3 * DAY + 400)
	return s.canonical()

func test_army_supply_same_inputs_same_hash(t) -> void:
	var a := _scenario(false)
	var b := _scenario(false)
	t.check(a.size() > 0 and a == b, "same inputs -> same canonical (%d ints)" % a.size())
	t.check(hash(a) == hash(b), "same hash")
	t.check(_scenario(true) != a, "one more shot changes the hash")

func test_army_supply_empty_adds_nothing(t) -> void:
	var s = Supply.new()
	t.check(s.is_empty() and s.canonical().is_empty() and s.to_dict().is_empty(), "new: empty hash, empty save")
	s.define_res("fuel", 100, true)
	t.check(s.canonical().is_empty() and s.to_dict().is_empty(), "defining a resource adds nothing")
	_ticks(s, 0, 300)
	t.check(s.canonical().is_empty(), "ticks on an empty supply change nothing")
	s.add_squad(4, 0)
	s.set_home(4, false, 10)
	s.add_turret(8, 0)
	t.check(not s.canonical().is_empty(), "holders hash")
	s.remove_squad(4)
	s.remove_turret(8)
	t.check(s.is_empty() and s.canonical().is_empty() and s.to_dict().is_empty() and s._away.is_empty(), "removed again: empty")
	# micro-bench: the per-tick cost with nothing away (peace, N=1)
	var n := 200000
	var t0 := Time.get_ticks_usec()
	for i in n:
		s.tick(i)
	var us := Time.get_ticks_usec() - t0
	print("  supply.tick empty x%d: %d us (%.3f us/call)" % [n, us, float(us) / n])

# --- Save / load -----------------------------------------------------------------------------------------

static func _build_mid():
	var s = Supply.new()
	s.define_res("fuel", 2000, true)
	s.add_squad(0, 0)
	s.add_squad(3, 0, {"food": 3000, "ammo": 60, "fuel": 400})
	s.add_squad(5, 0)
	s.add_turret(70, 0, {"ammo": 10})
	s.add_turret(12, 0)
	s.set_home(3, false, 100)
	s.set_home(0, false, 200)
	_ticks(s, 0, 5000)
	s.draw(0, "ammo", 17, 5000)
	for i in 6:
		s.fire(70, 5000 + i)
	s.claim_request(70, "ammo", 33, 5010)
	return s

static func _run_on(s, a: int, b: int) -> void:
	for tk in range(a, b):
		s.tick(tk)
		if tk % 997 == 0:
			s.draw(0, "food", 2, tk)
			s.fire(12, tk)
	s.deliver(70, "ammo", 6, 33, b)
	s.set_home(3, true, b)

func test_army_supply_save_load_round_trip(t) -> void:
	var s = _build_mid()
	t.check(s.out_flag(3) and s.out_since(3) == 100 + 400 * DAY / 2000, "squad 3 ran out of fuel at its exact tick")
	var d: Dictionary = s.to_dict()
	t.check(_no_floats(d), "the save is ints and strings only")
	var j = JSON.parse_string(JSON.stringify(d))
	var s2 = Supply.from_dict(j)
	t.check(s2.canonical() == s.canonical(), "JSON round trip: identical canonical")
	t.check(s2.is_away(3) and s2.out_since(3) == s.out_since(3) and s2.claimed_by(70, "ammo") == 33, "state carried")
	# a game whose code defines fuel BEFORE loading (another registry order) hashes the same
	var s3 = Supply.new()
	s3.define_res("fuel", 2000, true)
	s3.define_res("zinc", 0, false)
	s3.load_dict(j)
	var s4 = Supply.new()
	s4.define_res("zinc", 0, false)
	s4.load_dict(d)
	t.check(s3.canonical() == s4.canonical(), "registry order does not change the hash")
	_run_on(s, 5000, 5000 + 2 * DAY)
	_run_on(s2, 5000, 5000 + 2 * DAY)
	t.check(s2.canonical() == s.canonical(), "loaded and original stay identical over 2 more days")
	t.check(s2.amount(0, "food", 5000 + 2 * DAY) == s.amount(0, "food", 5000 + 2 * DAY), "same food")
	var empty = Supply.from_dict({})
	t.check(empty.is_empty() and empty.canonical().is_empty(), "absent key = empty supply")

## The last squad is gone and a friend joins: with the next squad both have the same world. The host used to remember the
## rows (shot, fuel) of squads long gone, and the save of an empty supply says nothing of them.
func test_army_supply_empty_forgets_the_rows_of_the_gone(t) -> void:
	var s = Supply.new()
	s.add_squad(3, 0, {"food": 3000, "shot": 40})
	s.ensure_res("fuel")
	s.add_turret(70, 0)
	s.remove_squad(3)
	t.check(s.R == 4, "a turret is still tracked: %s" % str(s.res_ids))
	s.remove_turret(70)
	t.check(s.to_dict().is_empty() and s.R == 2, "nobody left: %s" % str(s.res_ids))
	var friend = Supply.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	for x in [s, friend]:
		x.add_squad(5, 100)
		x.set_home(5, false, 120)
		x.tick(130)
	t.check(s.canonical() == friend.canonical() and s.to_dict() == friend.to_dict(), "the next squad: %s | %s" % [str(s.to_dict()), str(friend.to_dict())])
	# the friend's own supply brought the rows in with the save: he forgets them at the same moment
	for x in [s, friend]:
		x.ensure_res("shot")
	var third = Supply.from_dict(s.to_dict())
	for x in [s, friend, third]:
		x.remove_squad(5)
		x.add_squad(6, 200)
	t.check(s.canonical() == friend.canonical() and s.canonical() == third.canonical(), "and the one after: %s | %s | %s" % [str(s.res_ids), str(friend.res_ids), str(third.res_ids)])
	# what the startup defines stays
	var f = Supply.new()
	f.define_res("fuel", 2000, true)
	f.add_squad(1, 0, {"food": 10, "shot": 5})
	f.remove_squad(1)
	t.check(Array(f.res_ids) == ["food", "ammo", "fuel"] and f.res_burn[f.res_index("fuel")] == 2000, "startup rows: %s" % str(f.res_ids))
	f.load_dict({})
	t.check(f.R == 3, "and after an empty save")

# --- Members' ammo top-up --------------------------------------------------------------------------------

func test_army_supply_top_up_units(t) -> void:
	var fa := FakeArmy.new()
	fa.squads = Squads.new()
	var sq: int = fa.squads.create(AD.Faction.PLAYER)
	fa.squads.members[sq] = PackedInt32Array([0, 1, 2])
	fa.ammo = PackedInt32Array([0, 25, 0])
	fa.ammomax = PackedInt32Array([30, 30, 0])
	var s = Supply.new()
	s.add_squad(sq, 0, {"food": 3000, "ammo": 20})
	s.set_home(sq, false, 10)
	t.check(s.top_up_units(fa, sq, 20) == 20, "away: the reserve hands out what it has")
	t.check(fa.ammo[0] == 20 and fa.ammo[1] == 25 and s.amount(sq, "ammo", 20) == 0, "lowest id first; reserve empty")
	t.check(s.top_up_units(fa, sq, 21) == 0, "an empty reserve gives nothing")
	s.set_home(sq, true, 30)
	t.check(s.top_up_units(fa, sq, 31) == 15 and fa.ammo[0] == 30 and fa.ammo[1] == 30 and fa.ammo[2] == 0, "home: full rounds, melee untouched")
	t.check(s.amount(sq, "ammo", 31) == 20, "home top-ups do not spend the reserve")
