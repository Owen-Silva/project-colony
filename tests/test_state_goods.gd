extends RefCounted
## v0.3.3, three lanes together (firm-goods, home-planks, small-5): a company the state has a part of closes with planks
## in hand, in a chartered citizens town with a state office. The treasury's part goes on sale for the state (market.
## hand_over), never into the public store, and the reserve and the office count the store only. So a plank must be in one
## place at a time: on sale or in the store, whatever the reserve is: automatic, over the store or far under it.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const BrickT = preload("res://tests/test_bricks.gd")
const FirstT = preload("res://tests/test_brick_first.gd")
const CapT = preload("res://tests/test_reserve_cap.gd")
const HomeT = preload("res://tests/test_home_planks.gd")
const R = Defs.Res

const OWNERS := DE.ACC_HH + DE.Cls.OWN
const HELD := 40                                  # planks in the hands of the closing company
const STORE := 200

static func _on_sale(c) -> int:
	return int(c.econ.market.offered(DE.ACC_GOV, DE.good_of_res(R.PLANKS)))

static func _store(c) -> int:
	return int(c.cit.public_stock(R.PLANKS))

## A company with money of its own (as HomeT._company_site gives one).
static func _company(e) -> int:
	var fid: int = e.firms.create("shop", -1, OWNERS)
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_FIRM + fid, int(e.ledger.bal(DE.ACC_GOV)) / 4, DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	return fid

## A town with STORE planks in store, none on sale for the state, a price over cost and more asked for than anyone sells;
## then a company with `bp` of the state's money closes holding HELD planks.
func _closed(t, bp: int) -> Object:
	var s = BrickT._asking()
	var c = s.colony
	var e = c.econ
	var g: int = DE.good_of_res(R.PLANKS)
	CapT._room(c)
	e.gov.arrears_on = 0
	e.market.withdraw(DE.ACC_GOV, g, 1000000)
	e.market.prices[g] = maxi(int(e.market.prices[g]), int(e.market.ref_cost[g]) * 2)
	e.market.dem_cat[g * DE.CAT_COUNT + DE.CAT_CONSTRUCTION] = 100000
	FirstT._hold(c, R.PLANKS, STORE)
	var fid := _company(e)
	e.firms.set_gov_stake(fid, bp, DE.Cause.POLICY)
	e.market.supply_add(DE.ACC_FIRM + fid, g, HELD)
	var all: int = e.market.supply(g)
	var own: int = e.market.offered(OWNERS, g)
	var part: int = HELD * bp / DE.BP
	e.firms._finish_liq(e, fid)
	t.check(e.firms.status_of(fid) == DE.FS_FREE, "setup: the company is closed")
	t.check(_on_sale(c) == part and int(e.market.offered(OWNERS, g)) - own == HELD - part, "%d of the %d are on sale for the state (%d), the rest for the owners (%d)" % [
		part, HELD, _on_sale(c), int(e.market.offered(OWNERS, g)) - own])
	t.check(int(e.market.supply(g)) == all, "nothing came to the market or left it: %d, was %d" % [e.market.supply(g), all])
	t.check(_store(c) == STORE and int(c.stock[R.PLANKS]) >= STORE, "and none of it is in the store too: %d" % _store(c))
	return s

## The office's turn: what is in store and what is on sale for the state are the same planks as before.
func _turn(t, c, what: String) -> void:
	var was := _store(c) + _on_sale(c)
	c.econ.gov._state_office(c.econ, c, R.PLANKS)
	t.check(_store(c) + _on_sale(c) == was, "%s: %d in store and %d on sale are the %d there were" % [what, _store(c), _on_sale(c), was])

## Automatic: the reserve is what the store holds, without the planks on sale.
func test_stategoods_auto(t) -> void:
	for bp: int in [DE.BP, 2500]:
		var s = _closed(t, bp)
		var c = s.colony
		var part := _on_sale(c)
		CapT._player(t, c, R.PLANKS, 7)
		CapT._player(t, c, R.PLANKS, -1)
		var want: int = maxi(STORE, int(c.cit_host._build_floor(R.PLANKS)))
		t.check(int(c.econ.gov.reserve[R.PLANKS]) == want, "automatic: the reserve is %d, not the %d on sale as well: %d" % [want, part, c.econ.gov.reserve[R.PLANKS]])
		t.check(HomeT._sells_to(c, R.PLANKS) == STORE, "setup: the store is at its number (%d)" % HomeT._sells_to(c, R.PLANKS))
		_turn(t, c, "automatic, stake %d" % bp)
		t.check(_on_sale(c) == part and _store(c) == STORE, "at its number the office neither takes them back nor adds: %d on sale" % _on_sale(c))
		t.check(c.econ.gov.office_above(c.econ, c, R.PLANKS) == 0, "nothing is left over for companies")

## The player asks for more than the store has: the office takes back what is missing, no more.
func test_stategoods_reserve_over_the_store(t) -> void:
	var s = _closed(t, DE.BP)
	var c = s.colony
	CapT._player(t, c, R.PLANKS, STORE + 25)
	_turn(t, c, "25 missing")
	t.check(_store(c) == STORE + 25 and _on_sale(c) == HELD - 25, "25 of the %d come into the store (%d), the rest stays on sale (%d)" % [HELD, _store(c), _on_sale(c)])
	_turn(t, c, "again")
	t.check(_store(c) == STORE + 25 and _on_sale(c) == HELD - 25, "and a second turn moves nothing: %d and %d" % [_store(c), _on_sale(c)])

## The store is far past its number: the planks of the company count in what the office puts on sale, and they sell.
func test_stategoods_store_past_its_number(t) -> void:
	var s = _closed(t, DE.BP)
	var c = s.colony
	var e = c.econ
	var g: int = DE.good_of_res(R.PLANKS)
	CapT._player(t, c, R.PLANKS, 0)
	var stays := HomeT._sells_to(c, R.PLANKS)
	FirstT._hold(c, R.PLANKS, stays + 400)
	t.check(e.gov.office_above(e, c, R.PLANKS) == 400, "setup: 400 past the number (%d)" % e.gov.office_above(e, c, R.PLANKS))
	_turn(t, c, "400 past the number")
	t.check(_on_sale(c) == 100 and _store(c) == stays + 340, "a quarter is on sale, the company's %d among it: %d on sale, %d in store" % [HELD, _on_sale(c), _store(c)])
	var fid := _company(e)
	var before := _store(c)
	var cash: int = e.ledger.bal(DE.ACC_GOV)
	var got: int = e.market.order(DE.ACC_FIRM + fid, g, 20, DE.CAT_CONSTRUCTION)
	t.check(got > 0 and _on_sale(c) < 100, "a company buys %d of them: %d still on sale" % [got, _on_sale(c)])
	t.check(int(e.ledger.bal(DE.ACC_GOV)) > cash and _store(c) == before, "the treasury is paid and the store keeps what it has (%d)" % _store(c))
