extends RefCounted
## Lane econ-owed, on the 20-family citizens town of tests/test_econ_pay.gd, signed:
##  1. the food the families buy at market is theirs and they eat it before the public store's; over 12 days every unit
##     bought lands, every unit landed is eaten or still at home, and storage == public + families' every hour;
##  2. the state office trades stored meals at the same rate as the families' purchases land (div market units each).

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const PayT = preload("res://tests/test_econ_pay.gd")

const DAYS := 12

static func _town(t):
	var s = PayT._town_signed()
	var c = s.colony
	if c.econ == null or not c.econ.chartered() or c.econ.cit_hand.is_empty():
		t.check(false, "the citizens town signs its charter")
		return null
	# This sandbox town starts stocked past its storage and a full store buys no meals: goods it does not eat leave.
	var over: int = int(c.stock_total()) - int(c.capacity()) + 400
	for r in Defs.RES_COUNT:
		if over > 0 and not c.is_food(r) and int(c.stock[r]) > 0:
			over -= int(c.stock_take(r, mini(over, int(c.stock[r]))))
	return s

static func _claims(c, r: int) -> int:
	var n := 0
	for h in c.cit.hh.ids():
		n += int(c.cit.hh.claim(h, r))
	return n

func test_owed_family_eats_own_food_first(t) -> void:
	var s = _town(t)
	if s == null:
		return
	var c = s.colony
	var cit = c.cit
	var hid: int = cit.hh.ids()[0]
	var aid: int = cit.hh.members[hid][0]
	for r in Defs.FOOD_EAT_ORDER:
		c.stock_take(r, int(c.stock[r]))
	c.deposit(Defs.Res.FOOD, 40)
	t.check(int(cit.pub[Defs.Res.FOOD]) == 40, "40 food in the public store (%d)" % int(cit.pub[Defs.Res.FOOD]))
	var fams: int = cit.hh.ids().size()
	var gap0: int = cit.pantry_gap()
	t.check(cit.pantry_add(Defs.Res.FOOD, 30) == 30, "30 of it bought by the families")
	t.check(_claims(c, Defs.Res.FOOD) == 30 and int(cit.pub[Defs.Res.FOOD]) == 10 and String(cit.check_ledger()) == "",
		"30 at home, 10 public, ledger '%s'" % cit.check_ledger())
	t.check(cit.pantry_gap() == gap0 - 30, "the families want 30 meals fewer (%d -> %d)" % [gap0, cit.pantry_gap()])
	var none := 0
	for h in cit.hh.ids():
		none += 1 if int(cit.hh.claim(h, Defs.Res.FOOD)) == 0 else 0
	t.check(fams > 30 or none == 0, "every one of the %d families got some (%d got none)" % [fams, none])
	var own: int = int(cit.hh.claim(hid, Defs.Res.FOOD))
	for i in own:
		cit.take_meal(aid)
	t.check(int(cit.hh.claim(hid, Defs.Res.FOOD)) == 0 and int(cit.pub[Defs.Res.FOOD]) == 10,
		"the family's own %d meals went first, the public store untouched (%d)" % [own, int(cit.pub[Defs.Res.FOOD])])
	t.check(cit.take_meal(aid) == Defs.Res.FOOD and int(cit.pub[Defs.Res.FOOD]) == 9, "then one public meal")

func test_owed_meals_conserved(t) -> void:
	var s = _town(t)
	if s == null:
		return
	var c = s.colony
	var e = c.econ
	var hh = e.households
	var cit = c.cit
	var n: int = hh._meal_g.size()
	var prev := []
	var bought := []
	var claims0 := []
	var carry0: PackedInt64Array = hh.meal_carry.duplicate()
	var in0 := []
	var out0 := []
	for k in n:
		var r: int = DE.res_of(int(hh._meal_g[k]))
		prev.append(int(e.market.hh_d[int(hh._meal_g[k])]))
		bought.append(0)
		claims0.append(_claims(c, r))
		in0.append(int(cit.pantry_in[r]) if cit.pantry_in.size() > r else 0)
		out0.append(int(cit.pantry_eaten[r]) if cit.pantry_eaten.size() > r else 0)
	var bad := []
	for i in DAYS * Defs.DAY_TICKS:
		s.step()
		for k in n:
			var v: int = int(e.market.hh_d[int(hh._meal_g[k])])
			bought[k] += v - int(prev[k]) if v >= int(prev[k]) else v      # the counter restarts every day
			prev[k] = v
		if i % 750 == 0:
			var why := String(cit.check_ledger())
			if why != "" and bad.size() < 4:
				bad.append("tick %d: %s" % [s.tick, why])
	t.check(bad.is_empty(), "storage == public + families' every hour for %d days: %s" % [DAYS, bad])
	e.sim = s
	var div: int = hh._meal_div(e)
	e.sim = null
	var landed := 0
	var eaten := 0
	for k in n:
		var r: int = DE.res_of(int(hh._meal_g[k]))
		var pin: int = (int(cit.pantry_in[r]) if cit.pantry_in.size() > r else 0) - int(in0[k])
		var pout: int = (int(cit.pantry_eaten[r]) if cit.pantry_eaten.size() > r else 0) - int(out0[k])
		landed += pin
		eaten += pout
		print("OWED %s bought %d market units, landed %d, eaten at home %d, at home %d -> %d, carry %d -> %d, public %d" % [
			Defs.RES_NAMES[r], bought[k], pin, pout, claims0[k], _claims(c, r), carry0[k], hh.meal_carry[k], int(cit.pub[r])])
		t.check(pin * div + int(hh.meal_carry[k]) - int(carry0[k]) == int(bought[k]),
			"%s: %d x landed %d + carry %d -> %d == bought %d" % [Defs.RES_NAMES[r], div, pin, carry0[k], hh.meal_carry[k], bought[k]])
		t.check(int(claims0[k]) + pin - pout == _claims(c, r),
			"%s: at home %d + landed %d - eaten %d == %d" % [Defs.RES_NAMES[r], claims0[k], pin, pout, _claims(c, r)])
	t.check(landed > 0 and eaten > 0, "the families bought food and ate it at home (%d landed, %d eaten)" % [landed, eaten])

func test_owed_state_office_meal_units(t) -> void:
	var s = _town(t)
	if s == null:
		return
	var c = s.colony
	var e = c.econ
	var gov = e.gov
	var m = e.market
	var r: int = Defs.Res.FOOD
	var g: int = DE.good_of_res(r)
	e.sim = s
	var div: int = gov.host_div(e, g)
	t.check(div == 3 and gov.host_div(e, DE.good_of_res(Defs.Res.STONE)) == 1, "a stored meal is 3 market meals, a stone 1 (%d)" % div)
	# take back whatever is on offer or filled, so the office starts from nothing on the market
	gov._store(m, c, r, g, int(m.withdraw(DE.ACC_GOV, g, int(m.offered(DE.ACC_GOV, g)))) + int(m.take_filled(DE.ACC_GOV, g)))
	var tot0: int = int(c.econ_stock(r)) * div + int(m.offered(DE.ACC_GOV, g))
	gov.reserve[r] = 0
	m.ref_cost[g] = 0
	# A forager works here, so the office offers only demand the firms leave unmet; on signing day there is none yet.
	m.dem_cat[g * DE.CAT_COUNT + DE.CAT_HOUSEHOLD] = int(m.supply(g)) + 100000
	var stored0: int = int(c.econ_stock(r))
	gov._state_office(e, c, r)
	var sold: int = int(m.offered(DE.ACC_GOV, g))
	t.check(sold > 0 and sold == (stored0 - int(c.econ_stock(r))) * div,
		"the office offers %d market meals for %d stored ones" % [sold, stored0 - int(c.econ_stock(r))])
	var tot1: int = int(c.econ_stock(r)) * div + int(m.offered(DE.ACC_GOV, g))
	print("OWED office: stock %d, offered %d, total %d -> %d" % [int(c.econ_stock(r)), int(m.offered(DE.ACC_GOV, g)), tot0, tot1])
	t.check(tot0 == tot1, "a sale makes and loses no food (%d -> %d market units)" % [tot0, tot1])
	var st: int = int(c.econ_stock(r))
	var of: int = int(m.offered(DE.ACC_GOV, g))
	if int(c.econ_room(r)) < 10:
		c.stock_take(Defs.Res.LOGS, 10)
		c.stock_take(r, 10)
		st = int(c.econ_stock(r))
	gov._store(m, c, r, g, 10)
	t.check(int(c.econ_stock(r)) == st + 3 and int(m.offered(DE.ACC_GOV, g)) == of + 1,
		"10 market meals bought by the state: 3 stored, 1 back on sale (stock %d -> %d, offer %d -> %d)" % [st, int(c.econ_stock(r)), of, int(m.offered(DE.ACC_GOV, g))])
	# the families' own food is not the state's to sell
	var pub0: int = int(c.econ_stock(r))
	c.cit.pantry_add(r, 2)
	t.check(int(c.econ_stock(r)) == pub0 - 2, "the state office sees only the public share (%d -> %d)" % [pub0, int(c.econ_stock(r))])
	e.sim = null
	t.check(String(c.cit.check_ledger()) == "", "ledger clean '%s'" % c.cit.check_ledger())
