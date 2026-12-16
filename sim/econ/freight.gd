extends "res://sim/econ/econ_module.gd"
## Freight round 2 (v0.2.3; research/freight-market-design.md, Owen's decisions 12-14): the money side of freight.
## Carrier companies (each owned by a named family with its own wallet) and town lines sell slots on their vessels;
## a booking pays the price into the freight escrow, the carrier is paid when the goods arrive, and every vessel's
## crew wages, fuel and port dues are real ledger transfers. The Transport minister's freight price cap lives here.
## Freight is shown (DE.FREIGHT_SHOWN true since v023-freightui): the Freight page and every goods list show it.
## Transport drives linked lines (ext >= 0): its trips call book_line/load/deliver/cancel/sailed, crew_set reports hired
## crews and port_unmet the slots that could not sail. v023-freight4: a port with unmet freight lets a family found a
## company there (found_ok -> found_need -> found_at, then pay_vessel + add_line(..., paid)). Saved under the econ's
## optional "freight" key (to_dict; {} while pristine, so freight-less saves are unchanged).
##
## Money (all through the ledger; reused tags, so the ledger's flow layout and old saves are unchanged):
##   booking        buyer -> escrow                   MISC (money held, not yet a sale)
##   delivery       escrow -> company                 SALE_B2B / SALE_GOV / SALE_CONSUMER by the buyer
##                  escrow -> GOV (a town line)       STATE_SALE (MISC when the town booked its own line)
##   refund         escrow -> buyer                   MISC
##   crew           company -> labour households      WAGE          (town line: GOV -> households, WAGE_PUBLIC)
##   fuel, dues     company -> GOV                    STATE_SALE    (the town's fuel and berths; town lines: no move)
##   vessel         company -> GOV                    CAPEX         (the yard is the town's)
##   founding       owners' households -> company     EQUITY_IN
##   profit tax     company -> GOV                    TAX_PROFIT
##   dividend       company -> family wallet          DIVIDEND      (dividend tax: wallet -> GOV, TAX_INCOME)
##   family spend   wallet -> owners' households      MISC
##   nationalise    GOV -> wallet (value + premium)   SHARE_TRADE;  company cash -> GOV, LIQUIDATION
##   privatise      owners' households -> company     EQUITY_IN (max(new vessel, line value) + working capital, or
##                  refused); company -> GOV the line's value, SHARE_TRADE; any excess of a new vessel's price -> back
##   bankruptcy     company -> creditors (wages, then the town), rest -> wallet, LIQUIDATION
## Wear is book depreciation (no money moves): it lowers profit, so the cash stays in the company as its
## replacement fund. Fuel and dues for town lines are the town paying itself: priced into the cost, no transfer.
## The physical fuel is burned by transport (planes today; boats in round 3), never here (no double burn).

const Defs = preload("res://sim/defs.gd")

const CO_GONE := 0          # dissolved (bankrupt, nationalised, or no heir): its lines are town lines now
const CO_ACTIVE := 1
const BK_SIGNED := 0        # paid into escrow, goods not on board yet (refundable)
const BK_LOADED := 1        # on board: delivered even if the company fails
const BK_DONE := 2
const BK_REFUNDED := 3
const BK := 8               # booking stride: id, buyer, cat, line, slots, price, state, day
const WHY_OK := 0
const WHY_CAP := 1          # the cap is below this line's cost (the cap is binding)
const WHY_COST := 2         # the national price is below this line's cost
const WHY_COVER := 3        # a town line under the cap, and the town does not cover the loss
const WHY_GONE := 4
## News events (POLICY_CHANGE, subject news.POL_FREIGHT, a = company, b = event).
const EV_FOUNDED := 0
const EV_NATIONALIZED := 1
const EV_PRIVATIZED := 2
const EV_BANKRUPT := 3
const EV_HEIR := 4
const EV_NO_HEIR := 5
const EV_FOUNDED_AT := 6         # v023-freight4: a family founded a company at a port (amount = the port's DT kind)
const SURNAMES := ["Abbot", "Brandt", "Carver", "Dunmore", "Ellery", "Farrow", "Garth", "Hale", "Ingram", "Jory",
	"Keel", "Lowe", "Merrow", "Norland", "Orrin", "Pike", "Quill", "Rook", "Sable", "Tarrant", "Underhill", "Vance",
	"Wexley", "Yorke"]
const CO_SUFFIX := ["Barges", "Shipping", "Air"]

# Saved state.
var cap := 0                         # Transport minister's freight price cap, mills/slot (0 = no cap)
var cover := false                   # the town covers its lines' losses under a binding cap (Question D)
var esc := -1                        # escrow ledger account (reserved on first use)
var next_bk := 0
var bk := PackedInt64Array()         # open bookings (stride BK)
# Families.
var fam_acct := PackedInt64Array()
var fam_ser := PackedInt64Array()    # name seed
var fam_gen := PackedInt64Array()    # 0 = founder, +1 per heir
var fam_end := PackedInt64Array()    # day the current head stops running the company
var fam_div := PackedInt64Array()    # dividends received, lifetime (mills)
# Companies.
var co_acct := PackedInt64Array()
var co_fam := PackedInt64Array()
var co_kind := PackedInt64Array()    # name suffix (first vessel kind)
var co_st := PackedInt64Array()
var co_owe_w := PackedInt64Array()   # unpaid crew wages (paid first)
var co_owe_g := PackedInt64Array()   # unpaid fuel / dues to the town
var co_late := PackedInt64Array()    # days in a row with unpaid bills
var co_rev := PackedInt64Array()     # lifetime P&L (mills): revenue, cash costs, wear, profit tax, dividends
var co_cost := PackedInt64Array()
var co_wear := PackedInt64Array()
var co_tax := PackedInt64Array()
var co_divp := PackedInt64Array()
var co_rev_d := PackedInt64Array()   # today's revenue
var co_pl_d := PackedInt64Array()    # last day's profit (after wear, before tax)
# Lines (one vessel each).
var ln_co := PackedInt64Array()      # company, or -1 = a town line
var ln_kind := PackedInt64Array()
var ln_trips := PackedInt64Array()   # legs a day
var ln_tiles := PackedInt64Array()   # tiles a leg (fuel)
var ln_pub := PackedInt64Array()     # 1 = calls at public ports (pays dues)
var ln_ext := PackedInt64Array()     # transport line id (round 3), -1 = not linked: bookings settle at the day close
var ln_value := PackedInt64Array()   # vessel book value (mills)
var ln_unit := PackedInt64Array()    # full cost per slot (mills), refreshed each day close
var ln_sold := PackedInt64Array()    # slots sold today
var ln_on := PackedInt64Array()      # 1 = in service
var ln_legs := PackedInt64Array()    # round 3: legs a linked line (ext >= 0) really sailed today (transport counts them)
var fleet_cost := 0                  # capacity-weighted cost per slot of the fleet (feeds the market's floor)
# v023-freight4: a linked line's real crew in a chartered citizens town (line -> hired heads; transport sets it from
# host_colony.fr_crew). A line listed here pays those heads' wages at the day close in place of the abstract
# DE.FV_CREW; a world without citizens never lists one (saved as "hand" only when non-empty: old saves unchanged).
var ln_hand := {}
# v023-freight4: unmet freight at the town's ports (transport port id -> slots a vessel there could not sail with
# today) and each port's run of day closes in a row with some (port -> days). Saved as "pu" / "ps" only when non-empty.
var pu_today := {}
var pu_run := {}
# v023-freight4 Job B: companies founded at a port by a family (company -> transport port id; saved "cpt"), the day of
# each port's last founding (port -> day; "fol") and how many this town has founded so far ("fon"). Absent = none.
var co_port := {}
var co_pk := {}          # company -> the DT kind of the port it was founded at ("cpk"), for its card and the news
var fo_last := {}
var fo_n := 0

func reset() -> void:
	cap = 0
	cover = false
	esc = -1
	next_bk = 0
	fleet_cost = 0
	ln_hand = {}
	pu_today = {}
	pu_run = {}
	co_port = {}
	co_pk = {}
	fo_last = {}
	fo_n = 0
	for f in _ARR:
		set(f, PackedInt64Array())

const _ARR := ["bk", "fam_acct", "fam_ser", "fam_gen", "fam_end", "fam_div", "co_acct", "co_fam", "co_kind", "co_st",
	"co_owe_w", "co_owe_g", "co_late", "co_rev", "co_cost", "co_wear", "co_tax", "co_divp", "co_rev_d", "co_pl_d",
	"ln_co", "ln_kind", "ln_trips", "ln_tiles", "ln_pub", "ln_ext", "ln_value", "ln_unit", "ln_sold", "ln_on", "ln_legs"]

## Nothing has happened yet (the save omits the module, so worlds without freight keep their exact save and hash).
func pristine() -> bool:
	return cap == 0 and not cover and esc < 0 and ln_co.is_empty() and co_acct.is_empty() and fam_acct.is_empty() \
		and ln_hand.is_empty() and pu_today.is_empty() and pu_run.is_empty() and fo_n == 0

# --- Names ----------------------------------------------------------------------------------------------------------

func family_name(f: int) -> String:
	if f < 0 or f >= fam_ser.size():
		return "A family"
	var e = econ()
	return "The %s family" % SURNAMES[F.hash_range(e.world_seed, int(fam_ser[f]), DE.NS_FREIGHT, 0, SURNAMES.size() - 1)]

func company_name(c: int) -> String:
	if c < 0 or c >= co_fam.size():
		return "The town lines"
	var e = econ()
	var s: String = SURNAMES[F.hash_range(e.world_seed, int(fam_ser[co_fam[c]]), DE.NS_FREIGHT, 0, SURNAMES.size() - 1)]
	return "%s %s" % [s, CO_SUFFIX[clampi(int(co_kind[c]), 0, 2)]]

# --- Setup (round 3: transport calls these when a port gets a carrier and its vessels) -------------------------------

func _esc() -> int:
	if esc < 0:
		esc = econ().firms.reserve_acct()
	return esc

func _new_family(d: int) -> int:
	var e = econ()
	var f := fam_acct.size()
	var a: int = e.firms.reserve_acct()
	if a < 0:
		return -1
	fam_acct.append(a)
	var ser: int = F.hash3(e.world_seed, f * 977 + 13, DE.NS_FREIGHT)
	fam_ser.append(ser)
	fam_gen.append(0)
	fam_end.append(d + F.hash_range(e.world_seed, ser, DE.NS_FREIGHT + 1, DE.FREIGHT_HEAD_DAYS_MIN, DE.FREIGHT_HEAD_DAYS_MAX))
	fam_div.append(0)
	return f

## fix13: undo _new_family(f) when the company it was made for could not open (found / found_at are all-or-nothing):
## the family's records go and its fresh, still-empty account closes; the firm id is handed back if it was the last
## one reserved (as reserve_acct does on its own failure).
func _drop_family(e, f: int) -> void:
	if f != fam_acct.size() - 1:
		return
	var fid: int = fam_acct[f] - DE.ACC_FIRM
	for arr in ["fam_acct", "fam_ser", "fam_gen", "fam_end", "fam_div"]:
		var p: PackedInt64Array = get(arr)
		p.resize(f)
		set(arr, p)
	e.ledger.close_firm(fid)
	if fid == e.firms.n - 1:
		e.firms.n -= 1

## Found a carrier company owned by a new named family, funded by the owners' households: the first vessel's price
## plus FREIGHT_START_DAYS of its crew's wages (EQUITY_IN). Returns the company or -1 (the owners cannot fund it).
## vessel >= 0 (v023-freightfix, privatize): the vessel's real price when it is above a new one's DE.FV_VALUE.
func found(kind: int, cause: int = DE.Cause.COMPETITION, vessel: int = -1) -> int:
	var e = econ()
	if kind < 0 or kind >= DE.FV_IDS.size():
		return -1
	var hull: int = maxi(int(DE.FV_VALUE[kind]), vessel)
	var need: int = hull + DE.FREIGHT_START_DAYS * int(DE.FV_CREW[kind]) * e.labor.wage(0)
	var own := DE.ACC_HH + DE.CLS_COUNT - 1
	if e.ledger.bal(own) < need:
		return -1
	var f := _new_family(_day())
	if f < 0:
		return -1
	var c := _new_company(e, f, kind)
	if c < 0:
		_drop_family(e, f)
		return -1
	e.ledger.transfer(own, co_acct[c], need, DE.Tag.EQUITY_IN, cause)
	_news(c, EV_FOUNDED, cause, need)
	return c

## A new active company of family f running kind vessels (no money moves here). Returns it or -1.
func _new_company(e, f: int, kind: int) -> int:
	var a: int = e.firms.reserve_acct()
	if a < 0:
		return -1
	var c := co_acct.size()
	co_acct.append(a)
	co_fam.append(f)
	co_kind.append(kind)
	co_st.append(CO_ACTIVE)
	for arr in ["co_owe_w", "co_owe_g", "co_late", "co_rev", "co_cost", "co_wear", "co_tax", "co_divp", "co_rev_d", "co_pl_d"]:
		var p: PackedInt64Array = get(arr)
		p.append(0)
		set(arr, p)
	return c

# --- v023-freight4 Job B: families found freight companies at a port with unmet freight ----------------------------
# Transport asks once a day per crew-short vessel (when it counts the day's unmet freight). A port founds when its run
# of day closes with unmet freight reaches FREIGHT_FOUND_RUN and the national price pays this route's cost floor
# (unit_cost of the waiting vessel's line) by FREIGHT_FOUND_MARGIN_PCT; at most one founding per port per
# FREIGHT_FOUND_GAP_DAYS and FREIGHT_FOUND_MAX per town. Integer maths, called inside the sim tick: lockstep-safe.

## True when port `port` (its waiting line ln) may found a company today.
func found_ok(port: int, ln: int) -> bool:
	if ln < 0 or ln >= ln_on.size() or ln_on[ln] == 0:
		return false
	if unmet_run(port) < DE.FREIGHT_FOUND_RUN or fo_n >= DE.FREIGHT_FOUND_MAX:
		return false
	if fo_last.has(port) and _day() - int(fo_last[port]) < DE.FREIGHT_FOUND_GAP_DAYS:
		return false
	var floor_c := unit_cost(ln)
	return floor_c > 0 and econ().market.freight_price() * 100 >= floor_c * DE.FREIGHT_FOUND_MARGIN_PCT

## What a vessel of Defs resource cost `cost` ([[res, n], ...]) costs at the national price, mills (a good with no
## market yet: DE.FREIGHT_GOOD_FALLBACK a unit).
func goods_price(r: int) -> int:
	var g := DE.good_of_res(r)
	return econ().market.price(g) if g >= 0 else DE.FREIGHT_GOOD_FALLBACK

func vessel_price(cost: Array) -> int:
	var n := 0
	for it in cost:
		n += int(it[1]) * goods_price(int(it[0]))
	return n

## The founding money: the vessel at its normal price + FREIGHT_FOUND_WAGE_DAYS of its crew's wages.
func found_need(kind: int, price: int) -> int:
	return price + DE.FREIGHT_FOUND_WAGE_DAYS * int(DE.FV_CREW[kind]) * econ().labor.wage(0)

## The founder for port `port`: the richest named family (wallet) that can pay `need` and has no active company at
## this port, ties to the lowest id; else -2 = a new family from the owners' households (the top class account) if
## they can pay it; else -1 (nobody can afford one).
func founder(port: int, need: int) -> int:
	var e = econ()
	var best := -1
	var bb := -1
	for f in fam_acct.size():
		var b: int = e.ledger.bal(fam_acct[f])
		if b < need or b <= bb:
			continue
		var owns := false
		for c in co_fam.size():
			if co_fam[c] == f and co_st[c] == CO_ACTIVE and int(co_port.get(c, -1)) == port:
				owns = true
				break
		if not owns:
			best = f
			bb = b
	if best >= 0:
		return best
	return -2 if e.ledger.bal(DE.ACC_HH + DE.CLS_COUNT - 1) >= need else -1

## Found a company of fv kind `kind` at transport port `port` (DT kind pkind) with `need` from the founder's wallet.
## Returns the company or -1. The caller then buys the vessel (pay_vessel) and opens its line (add_line, paid).
func found_at(port: int, pkind: int, kind: int, need: int, cause: int = DE.Cause.SHORTAGE) -> int:
	var e = econ()
	if kind < 0 or kind >= DE.FV_IDS.size():
		return -1
	var f := founder(port, need)
	if f == -1:
		return -1
	var src: int = DE.ACC_HH + DE.CLS_COUNT - 1
	var fresh := f == -2
	if fresh:
		f = _new_family(_day())
		if f < 0:
			return -1
	else:
		src = fam_acct[f]
	var c := _new_company(e, f, kind)
	if c < 0:
		if fresh:
			_drop_family(e, f)
		return -1
	e.ledger.transfer(src, co_acct[c], need, DE.Tag.EQUITY_IN, cause)
	co_port[c] = port
	co_pk[c] = pkind
	fo_last[port] = _day()
	fo_n += 1
	_news(c, EV_FOUNDED_AT, cause, pkind)
	return c

## Company c pays for its vessel's goods: town_m for the goods the town store sold it, imp_m for the goods it had to
## buy abroad (the outside world), both at the national price. Never more than its cash.
func pay_vessel(c: int, town_m: int, imp_m: int) -> void:
	var e = econ()
	var a: int = co_acct[c]
	e.ledger.pay_upto(a, DE.ACC_GOV, town_m, DE.Tag.STATE_SALE, DE.Cause.SHORTAGE)
	e.ledger.pay_upto(a, DE.ACC_FOREIGN, imp_m, DE.Tag.IMPORT, DE.Cause.SHORTAGE)

## The transport port company c was founded at (-1 = a town line sold or an older company).
func port_of(c: int) -> int:
	return int(co_port.get(c, -1))

## Put a vessel in service on a line. co >= 0: the company buys it from the town's yard (CAPEX, what it can pay;
## refused if it cannot pay in full). co = -1: a town line. Returns the line or -1.
func add_line(co: int, kind: int, trips: int, tiles: int, pub: bool, ext: int = -1, paid: int = -1) -> int:
	var e = econ()
	if not line_ok(kind, trips, tiles):
		return -1
	if co >= 0 and (co >= co_st.size() or co_st[co] != CO_ACTIVE):
		return -1
	var val: int = int(DE.FV_VALUE[kind])
	if paid >= 0:
		val = paid                 # v023-freight4: a family company already bought its vessel's goods (pay_vessel)
	elif co >= 0:
		if e.ledger.bal(co_acct[co]) < val:
			return -1
		e.ledger.transfer(co_acct[co], DE.ACC_GOV, val, DE.Tag.CAPEX, DE.Cause.COMPETITION)   # an asset: wear writes it off
	var ln := ln_co.size()
	ln_co.append(co)
	ln_kind.append(kind)
	ln_trips.append(trips)
	ln_tiles.append(tiles)
	ln_pub.append(1 if pub else 0)
	ln_ext.append(ext)
	ln_value.append(val)
	ln_unit.append(0)
	ln_sold.append(0)
	ln_on.append(1)
	ln_legs.append(0)
	ln_unit[ln] = _unit_cost(e, ln)
	var offered: bool = not (int(e.h) % DE.HOURS_PER_DAY == 0 and int(e.phase_next) == 0)   # today's offers are out
	if offered and _why(e, ln) == WHY_OK:
		e.market.freight_offer(_payee(ln), _slots_day(ln))      # a new vessel joins today's offers
	return ln

## fix13: true when add_line would take a line of this shape (an active company aside). Callers that must spend money
## before opening the line (transport's _fr_found) ask first, so a founding is all-or-nothing.
static func line_ok(kind: int, trips: int, tiles: int) -> bool:
	return kind >= 0 and kind < DE.FV_IDS.size() and trips > 0 and tiles >= 0

## Take a vessel out of service: its unstarted bookings are refunded.
func retire_line(ln: int) -> void:
	if ln < 0 or ln >= ln_on.size() or ln_on[ln] == 0:
		return
	_refund_line(ln, false)
	ln_on[ln] = 0
	ln_hand.erase(ln)

# --- Costs and prices ------------------------------------------------------------------------------------------------

func _day() -> int:
	var e = econ()
	return int(e.h) / DE.HOURS_PER_DAY if e != null else 0

func _slots_day(ln: int) -> int:
	return int(DE.FV_SLOTS[ln_kind[ln]]) * int(ln_trips[ln])

## Fuel units one leg burns (as DT.trip_fuel).
func _leg_fuel(ln: int) -> int:
	var per: int = int(DE.FV_FUEL_TILES[ln_kind[ln]])
	var t: int = ln_tiles[ln]
	return (t + per - 1) / per if per > 0 and t > 0 else 0

## Fuel price, mills per unit: the base, up to twice that as the town's fuel stock runs low.
func fuel_price() -> int:
	var e = econ()
	var stock := DE.FREIGHT_FUEL_COMFORT
	var ho = e.host() if e != null else null
	var r := Defs.RES_IDS.find("fuel")
	if ho != null and r >= 0:
		stock = clampi(int(ho.econ_stock(r)), 0, DE.FREIGHT_FUEL_COMFORT)
	return DE.FREIGHT_FUEL_BASE + DE.FREIGHT_FUEL_BASE * (DE.FREIGHT_FUEL_COMFORT - stock) / DE.FREIGHT_FUEL_COMFORT

func _wear(ln: int) -> int:
	var v: int = ln_value[ln]
	return mini(v, maxi(1, F.mulbp(v, DE.FREIGHT_WEAR_BP_DAY))) if v > 0 else 0

## One day's full cost of a line sailing its schedule (crew + fuel + dues + wear), mills.
func _day_cost(e, ln: int) -> int:
	var legs: int = ln_trips[ln]
	var c: int = int(DE.FV_CREW[ln_kind[ln]]) * e.labor.wage(0)
	c += legs * _leg_fuel(ln) * fuel_price()
	if ln_pub[ln] == 1:
		c += legs * DE.FREIGHT_PORT_DUE
	return c + _wear(ln)

## Full cost per slot of a line at full schedule (rounded up), mills.
func _unit_cost(e, ln: int) -> int:
	var s := _slots_day(ln)
	return (_day_cost(e, ln) + s - 1) / s if s > 0 else 0

func unit_cost(ln: int) -> int:
	return ln_unit[ln] if ln >= 0 and ln < ln_unit.size() else 0

## The national price a new booking may be charged at most (the cap clamps it).
func ceiling() -> int:
	var p: int = econ().market.freight_price()
	return mini(p, cap) if cap > 0 else p

## A line's price per slot for a new booking: its cost (+ margin for a company), never above the national price
## or the cap (Question A: lines may sell cheaper).
func quote(ln: int) -> int:
	var own: int = maxi(DE.PRICE_MIN, F.mulbp(ln_unit[ln], DE.BP + (DE.FREIGHT_MARGIN_BP if ln_co[ln] >= 0 else 0)))
	return mini(ceiling(), own)

## Why a line takes no new bookings (WHY_OK = it does).
func why(ln: int) -> int:
	return _why(econ(), ln)

func _why(e, ln: int) -> int:
	if ln_on[ln] == 0:
		return WHY_GONE
	var u: int = ln_unit[ln]
	var nat: int = e.market.freight_price()
	var ceil_: int = mini(nat, cap) if cap > 0 else nat
	if ceil_ >= u:
		return WHY_OK
	var capped := cap > 0 and cap < u and nat >= cap   # the price is pinned at a cap under this line's cost
	if ln_co[ln] < 0:
		if cover:
			return WHY_OK
		return WHY_COVER if capped else WHY_COST
	return WHY_CAP if capped else WHY_COST

## True when the cap stops at least one line that the national price alone would not.
func cap_binding() -> bool:
	var e = econ()
	for ln in ln_on.size():
		var w := _why(e, ln)
		if w == WHY_CAP or w == WHY_COVER:
			return true
	return false

func _payee(ln: int) -> int:
	var c: int = ln_co[ln]
	return co_acct[c] if c >= 0 and co_st[c] == CO_ACTIVE else DE.ACC_GOV

# --- Bookings --------------------------------------------------------------------------------------------------------

## A real order wants `slots` slots: the cheapest lines with room take it (a tie: the lower line id, the earlier
## departure). The buyer pays each slot's price into escrow now (what its cash covers). Returns slots booked.
func book(buyer: int, slots: int, cat: int, cause: int = DE.Cause.TRADE) -> int:
	var e = econ()
	if slots <= 0 or cat < 0 or cat >= DE.CAT_COUNT or not e.ledger.is_open(buyer):
		return 0
	e.market.freight_want(slots, cat)
	var cand: Array = []
	for ln in ln_on.size():
		if _why(e, ln) == WHY_OK and _slots_day(ln) > ln_sold[ln]:
			cand.append([quote(ln), ln])
	cand.sort_custom(func(a, b): return int(a[0]) < int(b[0]) or (int(a[0]) == int(b[0]) and int(a[1]) < int(b[1])))
	var left := slots
	var ea := _esc()
	if ea < 0:
		return 0
	for c in cand:
		if left <= 0:
			break
		var q: int = c[0]
		var ln: int = c[1]
		var n := mini(left, _slots_day(ln) - int(ln_sold[ln]))
		n = mini(n, maxi(0, e.ledger.bal(buyer)) / q)
		if n <= 0:
			break                    # the buyer's cash runs out on the cheapest line: dearer ones cannot do better
		n = e.market.freight_book(_payee(ln), n, cat)
		if n <= 0:
			continue
		e.ledger.transfer(buyer, ea, n * q, DE.Tag.MISC, cause)
		ln_sold[ln] += n
		bk.append_array(PackedInt64Array([next_bk, buyer, cat, ln, n, q, BK_SIGNED, _day()]))
		next_bk += 1
		left -= n
	return slots - left

## fix13: bookings are only ever appended with a rising next_bk and _compact keeps their order, so ids ascend:
## binary search (no new state, save format and hash unchanged). A miss falls back to the old scan, so even a save
## whose ids were somehow out of order finds the same booking as before.
func _bk_find(id: int) -> int:
	var lo := 0
	var hi: int = bk.size() / BK - 1
	while lo <= hi:
		var mid := (lo + hi) >> 1
		var v: int = bk[mid * BK]
		if v == id:
			return mid * BK
		if v < id:
			lo = mid + 1
		else:
			hi = mid - 1
	for i in range(0, bk.size(), BK):
		if bk[i] == id:
			return i
	return -1

## Goods of booking id are on board (round 3: the vessel left the port): a failed company still delivers them.
func load(id: int) -> bool:
	var i := _bk_find(id)
	if i < 0 or bk[i + 6] != BK_SIGNED:
		return false
	bk[i + 6] = BK_LOADED
	return true

## The goods of booking id arrived: escrow pays the line's carrier (the town if it took the line over).
func deliver(id: int) -> bool:
	var i := _bk_find(id)
	return i >= 0 and _deliver_at(econ(), i)

func _deliver_at(e, i: int) -> bool:
	var st: int = bk[i + 6]
	if st != BK_SIGNED and st != BK_LOADED:
		return false
	var buyer: int = bk[i + 1]
	var ln: int = bk[i + 3]
	var amt: int = bk[i + 4] * bk[i + 5]
	var to := _payee(ln)
	var tag := DE.Tag.SALE_B2B
	if to == DE.ACC_GOV:
		tag = DE.Tag.MISC if buyer == DE.ACC_GOV else DE.Tag.STATE_SALE
	elif buyer == DE.ACC_GOV:
		tag = DE.Tag.SALE_GOV
	elif buyer >= DE.ACC_HH and buyer < DE.ACC_HH + DE.CLS_COUNT:
		tag = DE.Tag.SALE_CONSUMER
	e.ledger.transfer(esc, to, amt, tag, DE.Cause.TRADE)
	var c: int = ln_co[ln]
	if c >= 0 and to == co_acct[c]:
		co_rev_d[c] += amt
	bk[i + 6] = BK_DONE
	return true

## Refund booking id if its goods never left (a cancelled trip, a failed company).
func refund(id: int) -> bool:
	var i := _bk_find(id)
	return i >= 0 and _refund_at(econ(), i)

func _refund_at(e, i: int, give_back: bool = true) -> bool:
	if bk[i + 6] != BK_SIGNED:
		return false
	e.ledger.transfer(esc, int(bk[i + 1]), bk[i + 4] * bk[i + 5], DE.Tag.MISC, DE.Cause.TRADE)
	bk[i + 6] = BK_REFUNDED
	if give_back:
		_give_back(e, i)
	return true

## give_back = false when the line itself is going away (retire_line): its slots are not sold again.
func _refund_line(ln: int, give_back: bool = true) -> void:
	var e = econ()
	for i in range(0, bk.size(), BK):
		if bk[i + 3] == ln:
			_refund_at(e, i, give_back)

## fix13: a refunded or cancelled booking frees its slots. If it was booked today on a line still in service and the
## market's day is still open, the line can sell them again: ln_sold drops, the slots go back on offer (not new
## supply, so added_d is unchanged) and today's sold count (and households' share) is reversed. A booking from an
## earlier day, or one refunded after the day's offers expired, frees nothing (ln_sold is reset at the next day start).
func _give_back(e, i: int) -> void:
	var ln: int = bk[i + 3]
	if ln < 0 or ln >= ln_on.size() or ln_on[ln] == 0 or int(bk[i + 7]) != _day() or not _market_open(e):
		return
	var n: int = mini(int(bk[i + 4]), int(ln_sold[ln]))
	if n <= 0:
		return
	ln_sold[ln] -= n
	_reoffer(e, _payee(ln), n)
	var m = e.market
	var sd: PackedInt64Array = m.sold_d
	sd[DE.FREIGHT] = maxi(0, sd[DE.FREIGHT] - n)
	m.sold_d = sd
	if int(bk[i + 2]) == DE.CAT_HOUSEHOLD:
		var hd: PackedInt64Array = m.hh_d
		hd[DE.FREIGHT] = maxi(0, hd[DE.FREIGHT] - n)
		m.hh_d = hd

## True while today's freight offers stand: after the day start (slot 0 of hour 0 offers them) and before the
## day-end market close (slot 9 of the last hour expires them).
func _market_open(e) -> bool:
	var hod: int = int(e.h) % DE.HOURS_PER_DAY
	var ph: int = int(e.phase_next)
	if hod == 0 and ph == 0:
		return false
	return not (hod == DE.HOURS_PER_DAY - 1 and ph > 9)

# --- Round 3: transport drives linked lines (sim/transport/transport.gd) ---------------------------------------------

## A booking on one line (a vessel's trip): buyer pays slots x the line's price into escrow. Returns the booking id,
## or -(1 + WHY_*) when the line takes no new bookings (-1 - WHY_GONE etc.), or BOOK_NO_CASH when the buyer cannot
## pay. The town shipping its own goods on its own town line pays itself (MISC both ways), so the line's market price
## does not stop it (no loss to cover). A trip is real capacity: what today's offer lacks is offered first.
const BOOK_NO_CASH := -100

func book_line(buyer: int, ln: int, slots: int, cat: int, cause: int = DE.Cause.TRADE) -> int:
	var e = econ()
	if ln < 0 or ln >= ln_on.size() or slots <= 0 or cat < 0 or cat >= DE.CAT_COUNT or not e.ledger.is_open(buyer):
		return -1 - WHY_GONE
	if ln_on[ln] == 0:
		return -1 - WHY_GONE
	var pay := _payee(ln)
	var own := buyer == pay
	if not own:
		var w := _why(e, ln)
		if w != WHY_OK:
			return -1 - w
	var q := quote(ln)
	if e.ledger.bal(buyer) < slots * q:
		return BOOK_NO_CASH
	var ea := _esc()
	if ea < 0:
		return -1 - WHY_GONE
	e.market.freight_want(slots, cat)
	var got: int = e.market.freight_book(pay, slots, cat)
	if got < slots:
		e.market.freight_offer(pay, slots - got)
		e.market.freight_book(pay, slots - got, cat)
	e.ledger.transfer(buyer, ea, slots * q, DE.Tag.MISC, cause)
	ln_sold[ln] += slots
	var id := next_bk
	bk.append_array(PackedInt64Array([id, buyer, cat, ln, slots, q, BK_SIGNED, _day()]))
	next_bk += 1
	return id

## The goods of booking id never arrived (the vessel was lost, or turned back to the port it left): the buyer gets the
## whole price back, loaded or not.
func cancel(id: int) -> bool:
	var i := _bk_find(id)
	if i < 0 or (bk[i + 6] != BK_SIGNED and bk[i + 6] != BK_LOADED):
		return false
	var e = econ()
	e.ledger.transfer(esc, int(bk[i + 1]), bk[i + 4] * bk[i + 5], DE.Tag.MISC, DE.Cause.TRADE)
	bk[i + 6] = BK_REFUNDED
	_give_back(e, i)
	return true

## A linked line's vessel sailed one leg (transport burned its fuel): the day close bills exactly these legs.
func sailed(ln: int) -> void:
	if ln >= 0 and ln < ln_legs.size():
		ln_legs[ln] += 1

## Fuel one leg of line ln burns (= DT.trip_fuel for the vessel kind and route length).
func leg_fuel(ln: int) -> int:
	return _leg_fuel(ln) if ln >= 0 and ln < ln_on.size() else 0

## Money the escrow must hold: every open booking's price.
func escrow_due() -> int:
	var s := 0
	for i in range(0, bk.size(), BK):
		if bk[i + 6] == BK_SIGNED or bk[i + 6] == BK_LOADED:
			s += bk[i + 4] * bk[i + 5]
	return s

func _compact() -> void:
	var out := PackedInt64Array()
	for i in range(0, bk.size(), BK):
		if bk[i + 6] == BK_SIGNED or bk[i + 6] == BK_LOADED:
			out.append_array(bk.slice(i, i + BK))
	bk = out

# --- Phases ----------------------------------------------------------------------------------------------------------

## Slot 0 of each hour: at the day's first hour every line in service offers its day of slots.
func hour(h: int) -> void:
	if ln_on.is_empty() or h % DE.HOURS_PER_DAY != 0:
		return
	var e = econ()
	for ln in ln_on.size():
		ln_sold[ln] = 0
		if _why(e, ln) == WHY_OK:
			e.market.freight_offer(_payee(ln), _slots_day(ln))

## Day end, before the market moves prices (slot 9): unlinked lines' bookings arrive, every vessel's costs are paid,
## companies book their P&L, pay tax and dividends; late payers go bankrupt; family heads age; the fleet's cost
## per slot becomes the market's freight floor.
func day_close(d: int) -> void:
	if pristine():
		return
	var e = econ()
	var lg = e.ledger
	for i in range(0, bk.size(), BK):
		if ln_ext[bk[i + 3]] < 0:
			_deliver_at(e, i)
	var w0: int = e.labor.wage(0)
	var fp := fuel_price()
	var nc := co_acct.size()
	var cash_d := PackedInt64Array()
	cash_d.resize(nc)
	var wear_d := PackedInt64Array()
	wear_d.resize(nc)
	for c in nc:
		cash_d[c] = 0
		wear_d[c] = 0
	# Creditors first: yesterday's unpaid wages, then the town.
	for c in nc:
		if co_st[c] == CO_ACTIVE:
			_pay_owed(e, c)
	# fix13: creditors first across the whole company, not per line. Pass 1 pays every company line's crew; pass 2
	# then bills the town (fuel + port dues) and pays the town lines' crews, in line order. A company short of cash
	# no longer pays line 0's fuel before line 1's crew. With enough cash every amount and every town-side step is
	# the same as before (company wages never touch the town's account).
	var nl := ln_on.size()
	var crew_l := PackedInt64Array()
	crew_l.resize(nl)
	var gov_l := PackedInt64Array()
	gov_l.resize(nl)
	for ln in nl:
		if ln_on[ln] == 0:
			continue
		var legs: int = ln_trips[ln] if ln_sold[ln] > 0 else 0      # an empty vessel stays in port (no fuel)
		if ln_ext[ln] >= 0:
			legs = ln_legs[ln]                  # a linked vessel: the legs transport sailed (and burned fuel for)
			ln_legs[ln] = 0
		var crew: int = int(ln_hand.get(ln, DE.FV_CREW[ln_kind[ln]])) * w0   # v023-freight4: the real crew when hired
		var gov_bill: int = legs * _leg_fuel(ln) * fp + (legs * DE.FREIGHT_PORT_DUE if ln_pub[ln] == 1 else 0)
		crew_l[ln] = crew
		gov_l[ln] = gov_bill
		var wr := _wear(ln)
		ln_value[ln] -= wr
		var c: int = ln_co[ln]
		if c >= 0 and co_st[c] == CO_ACTIVE:
			var pw: int = lg.pay_upto(co_acct[c], DE.ACC_HH, crew, DE.Tag.WAGE, DE.Cause.EARNINGS)
			co_owe_w[c] += crew - pw
			cash_d[c] += crew + gov_bill
			wear_d[c] += wr
		ln_unit[ln] = _unit_cost(e, ln)
	for ln in nl:
		if ln_on[ln] == 0:
			continue
		var c: int = ln_co[ln]
		if c >= 0 and co_st[c] == CO_ACTIVE:
			var pg: int = lg.pay_upto(co_acct[c], DE.ACC_GOV, gov_l[ln], DE.Tag.STATE_SALE, DE.Cause.EARNINGS)
			co_owe_g[c] += gov_l[ln] - pg
		else:
			lg.pay_upto(DE.ACC_GOV, DE.ACC_HH, crew_l[ln], DE.Tag.WAGE_PUBLIC, DE.Cause.GOV_SPEND)
	var tax_bp: int = e.gov.tax_bp("profit", 0)
	var div_tax_bp: int = e.gov.tax_bp("income", DE.CLS_COUNT - 1)
	for c in nc:
		if co_st[c] != CO_ACTIVE:
			continue
		var a: int = co_acct[c]
		var pl: int = co_rev_d[c] - cash_d[c] - wear_d[c]
		co_rev[c] += co_rev_d[c]
		co_cost[c] += cash_d[c]
		co_wear[c] += wear_d[c]
		co_pl_d[c] = pl
		co_rev_d[c] = 0
		if co_owe_w[c] + co_owe_g[c] > 0:
			co_late[c] += 1
			if co_late[c] >= DE.FREIGHT_LATE_DAYS:
				_bankrupt(e, c)
			continue
		co_late[c] = 0
		if pl <= 0:
			continue
		var tx: int = e.gov.collect(a, F.mulbp(pl, tax_bp), DE.Tag.TAX_PROFIT, DE.Cause.TAX)
		co_tax[c] += tx
		var keep: int = DE.FREIGHT_RESERVE_DAYS * cash_d[c]
		var dv: int = mini(F.mulbp(pl - tx, DE.FREIGHT_DIV_BP), lg.bal(a) - keep)
		if dv > 0:
			var f: int = co_fam[c]
			lg.transfer(a, fam_acct[f], dv, DE.Tag.DIVIDEND, DE.Cause.EARNINGS)
			co_divp[c] += dv
			fam_div[f] += dv
			e.gov.collect(fam_acct[f], F.mulbp(dv, div_tax_bp), DE.Tag.TAX_INCOME, DE.Cause.TAX)
	for f in fam_acct.size():
		_family_day(e, f, d)
	_unmet_close()
	_compact()
	_fleet_cost(e)

func _pay_owed(e, c: int) -> void:
	var a: int = co_acct[c]
	if co_owe_w[c] > 0:
		co_owe_w[c] -= e.ledger.pay_upto(a, DE.ACC_HH, co_owe_w[c], DE.Tag.WAGE, DE.Cause.EARNINGS)
	if co_owe_g[c] > 0:
		co_owe_g[c] -= e.ledger.pay_upto(a, DE.ACC_GOV, co_owe_g[c], DE.Tag.STATE_SALE, DE.Cause.EARNINGS)

## A family spends a share of its wallet (it lives among the owners' households); its head ages and hands over.
func _family_day(e, f: int, d: int) -> void:
	var a: int = fam_acct[f]
	var sp: int = F.mulbp(maxi(0, e.ledger.bal(a)), DE.FREIGHT_FAM_SPEND_BP)
	if sp > 0:
		e.ledger.transfer(a, DE.ACC_HH + DE.CLS_COUNT - 1, sp, DE.Tag.MISC, DE.Cause.EARNINGS)
	if d < fam_end[f]:
		return
	var owns := false
	for c in co_fam.size():
		if co_fam[c] == f and co_st[c] == CO_ACTIVE:
			owns = true
	fam_gen[f] += 1
	fam_end[f] = d + F.hash_range(e.world_seed, int(fam_ser[f]) + fam_gen[f], DE.NS_FREIGHT + 1,
		DE.FREIGHT_HEAD_DAYS_MIN, DE.FREIGHT_HEAD_DAYS_MAX)
	if not owns:
		return
	var heir: bool = F.hash_range(e.world_seed, int(fam_ser[f]) + fam_gen[f], DE.NS_FREIGHT + 2, 0, DE.BP - 1) \
		>= DE.FREIGHT_NO_HEIR_BP
	for c in co_fam.size():
		if co_fam[c] != f or co_st[c] != CO_ACTIVE:
			continue
		if heir:
			_news(c, EV_HEIR, DE.Cause.NONE, fam_gen[f])
		else:
			_dissolve(e, c, DE.ACC_GOV, DE.Tag.LIQUIDATION, DE.Cause.NONE)   # no heir: the estate goes to the town
			e.ledger.transfer(a, DE.ACC_GOV, maxi(0, e.ledger.bal(a)), DE.Tag.LIQUIDATION, DE.Cause.NONE)
			_news(c, EV_NO_HEIR, DE.Cause.NONE, 0)

## The company's lines become town lines; what it owes is paid first, the cash left goes to `to`.
func _dissolve(e, c: int, to: int, tag: int, cause: int) -> int:
	_pay_owed(e, c)
	co_owe_w[c] = 0
	co_owe_g[c] = 0
	var a: int = co_acct[c]
	var rest: int = maxi(0, e.ledger.bal(a))
	e.ledger.transfer(a, to, rest, tag, cause)
	for ln in ln_co.size():
		if ln_co[ln] == c:
			ln_co[ln] = -1
	co_st[c] = CO_GONE
	# fix13: today's unsold slots were offered under the company's account; its lines are town lines now (the town is
	# the payee), so the offer moves to the town or book() could not sell these lines for the rest of the day.
	var left: int = e.market.offered(a, DE.FREIGHT)
	if left > 0:
		e.market.withdraw(a, DE.FREIGHT, left)
		_reoffer(e, DE.ACC_GOV, left)
	return rest

## fix13: put n freight slots (back) on offer under acct without counting them as new supply today (they were counted
## when first offered): a move of who sells them, not more capacity.
func _reoffer(e, acct: int, n: int) -> void:
	var m = e.market
	m._consign(acct, DE.FREIGHT, n)
	var ad: PackedInt64Array = m.added_d
	ad[DE.FREIGHT] -= n
	m.added_d = ad

## Bankruptcy (Question F): unstarted bookings are refunded, goods on board are still delivered, the town runs the
## boats at once; creditors are paid first (crew, then the town), the family gets what is left.
func _bankrupt(e, c: int) -> void:
	for ln in ln_co.size():
		if ln_co[ln] == c:
			_refund_line(ln)
	_dissolve(e, c, fam_acct[co_fam[c]], DE.Tag.LIQUIDATION, DE.Cause.BANKRUPTCY)
	_news(c, EV_BANKRUPT, DE.Cause.BANKRUPTCY, 0)

## Capacity-weighted cost per slot of the lines in service: the market's freight cost floor.
func _fleet_cost(e) -> void:
	var num := 0
	var den := 0
	for ln in ln_on.size():
		if ln_on[ln] == 1:
			var s := _slots_day(ln)
			num += ln_unit[ln] * s
			den += s
	fleet_cost = (num + den - 1) / den if den > 0 else 0
	if den > 0:
		e.market.freight_cost_set(fleet_cost)

## Day end, after the market moved prices: the cap clamps the national price (signed bookings keep theirs).
func after_prices(_d: int) -> void:
	_clamp()

func _clamp() -> void:
	if cap <= 0:
		return
	var m = econ().market
	if m.prices[DE.FREIGHT] > cap:
		var p: PackedInt64Array = m.prices
		p[DE.FREIGHT] = cap
		m.prices = p

# --- Levers (commands) -----------------------------------------------------------------------------------------------

## Transport minister's lever: the freight price cap, mills per slot (0 = off). Applies to new bookings only.
func set_cap(n: int, cause: int) -> String:
	var old := cap
	cap = maxi(0, n)
	_clamp()
	if cap != old:
		econ().news.log(DE.NewsKind.POLICY_CHANGE, econ().news.POL_FREIGHT_CAP, cause, 0, cap, old)
	return ""

## Question D: the town covers its own lines' losses under a binding cap (else they pause).
func set_cover(on: bool, cause: int) -> String:
	if on != cover:
		cover = on
		econ().news.log(DE.NewsKind.POLICY_CHANGE, econ().news.POL_FREIGHT_COVER, cause, 0, 1 if on else 0, 0)
	return ""

## Fair value of a company: its vessels' book value plus its cash, less what it owes.
func value_of(c: int) -> int:
	var e = econ()
	var v: int = e.ledger.bal(co_acct[c]) - co_owe_w[c] - co_owe_g[c]
	for ln in ln_co.size():
		if ln_co[ln] == c:
			v += ln_value[ln]
	return maxi(0, v)

## v023-econphone: what nationalize(c) would pay the family now (fair value + FREIGHT_NAT_PREMIUM_BP). Pure read:
## no state change; the UI shows it on the Buy out button (snapshot_part companies[].buyout).
func buyout_price(c: int) -> int:
	return F.mulbp(value_of(c), DE.BP + DE.FREIGHT_NAT_PREMIUM_BP)

## Nationalise: the town pays the family fair value + 20 %; the company's cash comes with it; its lines become
## town lines (bookings keep their price; the town is paid on delivery).
func nationalize(c: int, cause: int) -> String:
	var e = econ()
	if c < 0 or c >= co_st.size() or co_st[c] != CO_ACTIVE:
		return "There is no such freight company."
	var price: int = buyout_price(c)
	# v023-freightfix: what the town really receives. _dissolve pays owed wages first (crew before owners) and the rest
	# of the cash comes to the town (an owed government bill goes to the town too), so this check is exact.
	var cash: int = maxi(0, e.ledger.bal(co_acct[c]))
	var cash_in: int = cash - mini(maxi(0, co_owe_w[c]), cash)
	if e.ledger.bal(DE.ACC_GOV) + cash_in < price:
		return "The treasury cannot pay %s for %s." % [e.news._money(price), company_name(c)]
	_dissolve(e, c, DE.ACC_GOV, DE.Tag.LIQUIDATION, cause)
	e.ledger.transfer(DE.ACC_GOV, fam_acct[co_fam[c]], price, DE.Tag.SHARE_TRADE, cause)
	_news(c, EV_NATIONALIZED, cause, price)
	return ""

## Privatise: a new named family buys town line ln at its book value (paid by the owners' households) and founds a
## company around it with the usual working capital.
func privatize(ln: int, cause: int) -> String:
	var e = econ()
	if ln < 0 or ln >= ln_co.size() or ln_on[ln] == 0 or ln_co[ln] >= 0:
		return "That is not a town freight line."
	var kind: int = ln_kind[ln]
	var price: int = ln_value[ln]
	var own := DE.ACC_HH + DE.CLS_COUNT - 1
	# v023-freightfix: the buyers must afford the real price. A line bought with goods (pay_vessel) can be worth more than
	# a new vessel, so the owners fund max(new vessel, this price) + working capital or the sale does not happen
	# (found() checks before it creates anything, so a refusal moves no money and leaves no record).
	var c := found(kind, cause, price)
	if c < 0:
		return "No family can afford %s." % e.news._money(price)
	var a: int = co_acct[c]
	# The founding capital covered a new vessel; the company buys this used one instead and hands the difference back.
	var back: int = int(DE.FV_VALUE[kind]) - price
	if back > 0:
		e.ledger.transfer(a, own, back, DE.Tag.EQUITY_IN, cause)
	e.ledger.transfer(a, DE.ACC_GOV, price, DE.Tag.SHARE_TRADE, cause)
	ln_co[ln] = c
	_news(c, EV_PRIVATIZED, cause, price)
	return ""

func _news(c: int, ev: int, cause: int, amt: int) -> void:
	var e = econ()
	e.news.log(DE.NewsKind.POLICY_CHANGE, e.news.POL_FREIGHT, cause, 0, c, ev * 1000000000000 + clampi(amt, 0, 999999999999))

# --- Checks, save, snapshot ------------------------------------------------------------------------------------------

## [] = OK: the escrow holds exactly the open bookings; no company or wallet is overdrawn.
func check() -> Array:
	var out: Array = []
	if esc >= 0 and econ().ledger.bal(esc) != escrow_due():
		out.append("F1 freight escrow %d != open bookings %d" % [econ().ledger.bal(esc), escrow_due()])
	for c in co_acct.size():
		if econ().ledger.bal(co_acct[c]) < 0:
			out.append("F2 freight company %d cash %d" % [c, econ().ledger.bal(co_acct[c])])
	for f in fam_acct.size():
		if econ().ledger.bal(fam_acct[f]) < 0:
			out.append("F2 family %d wallet %d" % [f, econ().ledger.bal(fam_acct[f])])
	for i in range(BK, bk.size(), BK):
		if bk[i] <= bk[i - BK]:
			out.append("F3 freight booking ids out of order at %d" % (i / BK))
			break
	return out

func to_dict() -> Dictionary:
	if pristine():
		return {}
	var d := {"cap": cap, "cover": 1 if cover else 0, "esc": esc, "next_bk": next_bk, "fleet_cost": fleet_cost}
	for f in _ARR:
		d[f] = F.unpack(get(f))
	if not ln_hand.is_empty():
		d["hand"] = _flat(ln_hand)
	if not pu_today.is_empty():
		d["pu"] = _flat(pu_today)
	if not pu_run.is_empty():
		d["ps"] = _flat(pu_run)
	if not co_port.is_empty():
		d["cpt"] = _flat(co_port)
		d["cpk"] = _flat(co_pk)
	if not fo_last.is_empty():
		d["fol"] = _flat(fo_last)
	if fo_n > 0:
		d["fon"] = fo_n
	return d

## v023-freight4: an int -> int Dictionary as [key, value, ...] in ascending key order (no Dictionary-order dependence).
static func _flat(m: Dictionary) -> Array:
	var ks: Array = m.keys()
	ks.sort()
	var out: Array = []
	for k in ks:
		out.append(int(k))
		out.append(int(m[k]))
	return out

static func _unflat(a: Array) -> Dictionary:
	var m := {}
	for i in range(0, a.size() - 1, 2):
		m[int(a[i])] = int(a[i + 1])
	return m

## v023-freight4: slots at transport port `port` that wanted to sail today and could not (no crew).
func port_unmet(port: int, slots: int) -> void:
	if slots > 0:
		pu_today[port] = int(pu_today.get(port, 0)) + slots

## Day closes in a row with unmet freight at port (0 = none yesterday).
func unmet_run(port: int) -> int:
	return int(pu_run.get(port, 0))

## The day close's unmet tally: a port with unmet slots today extends its run, every other port's run ends.
func _unmet_close() -> void:
	if pu_today.is_empty() and pu_run.is_empty():
		return
	var nr := {}
	for p in pu_today:
		nr[int(p)] = int(pu_run.get(p, 0)) + 1
	pu_run = nr
	pu_today = {}

## v023-freight4: transport tells the economy how many of a linked line's crew are hired (0 included: nobody yet).
func crew_set(ln: int, heads: int) -> void:
	if ln < 0 or ln >= ln_on.size() or ln_on[ln] == 0:
		return
	ln_hand[ln] = maxi(0, heads)

## Hired crew on line ln (-1 = not a citizens crew line: the abstract DE.FV_CREW is paid).
func crew_of(ln: int) -> int:
	return int(ln_hand.get(ln, -1))

func from_dict(d: Dictionary) -> void:
	reset()
	cap = int(d.get("cap", 0))
	cover = int(d.get("cover", 0)) == 1
	esc = int(d.get("esc", -1))
	next_bk = int(d.get("next_bk", 0))
	fleet_cost = int(d.get("fleet_cost", 0))
	for f in _ARR:
		set(f, F.pack(d.get(f, [])))
	if ln_legs.size() < ln_co.size():
		ln_legs.resize(ln_co.size())          # a round-2 save: no legs counted yet (resize zero-fills)
	ln_hand = _unflat(d.get("hand", []))
	pu_today = _unflat(d.get("pu", []))
	pu_run = _unflat(d.get("ps", []))
	co_port = _unflat(d.get("cpt", []))
	co_pk = _unflat(d.get("cpk", []))
	fo_last = _unflat(d.get("fol", []))
	fo_n = int(d.get("fon", 0))

func snapshot_part() -> Dictionary:
	if pristine():
		return {"shown": DE.FREIGHT_SHOWN}
	var comps: Array = []
	for c in co_acct.size():
		comps.append({"id": c, "name": company_name(c), "family": family_name(co_fam[c]), "gen": fam_gen[co_fam[c]],
			"port": port_of(c), "port_kind": int(co_pk.get(c, -1)),
			"active": co_st[c] == CO_ACTIVE, "cash": econ().ledger.bal(co_acct[c]), "rev": co_rev[c],
			"cost": co_cost[c], "wear": co_wear[c], "tax": co_tax[c], "div": co_divp[c], "pl_day": co_pl_d[c],
			"buyout": buyout_price(c) if co_st[c] == CO_ACTIVE else 0})
	var lns: Array = []
	for ln in ln_co.size():
		lns.append({"id": ln, "co": ln_co[ln], "kind": DE.FV_IDS[ln_kind[ln]], "on": ln_on[ln] == 1,
			"unit": ln_unit[ln], "quote": quote(ln), "why": why(ln), "sold": ln_sold[ln], "slots": _slots_day(ln)})
	return {"shown": DE.FREIGHT_SHOWN, "cap": cap, "cover": cover, "binding": cap_binding(), "fleet_cost": fleet_cost,
		"fuel_price": fuel_price(), "companies": comps, "lines": lns, "open_bookings": bk.size() / BK}
