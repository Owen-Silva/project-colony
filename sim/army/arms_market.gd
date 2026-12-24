extends RefCounted
## The arms market (v0.2.1 lane L18, army-modern plan 3.6.1-3.6.6, 3.6.9, 3.6.13, 9.1-9.3): `colony.arms_market`.
## Families that own a private arms shop (smithy / arsenal / arms factory / vehicle factory with a family owner) sell
## weapons, ammo and vehicles to the government's armoury, and only to it: offers (a maker proposes a batch),
## requests (Owen asks, makers bid, a public row shows the public workshops' material cost), deals (made to order,
## carted to the armoury, paid on arrival in goods before the charter and money after it, 25 % less when late).
## Pure sim, no scene code. Nothing calls this file yet (L5 creates it on the colony and wires save / hash / slow
## tick; L12 industry calls next_job / made; L19 citizens call maker_review / demand_vp; L11 adds the commands that
## call accept / decline / post / cancel / pick / set_auto / cancel_deal; L20 draws the views), so it moves no hash.
##
## Units: item = an `Arms` id (sim/army/arms.gd, 0..27); grade 0 Standard, 1 Fine, 2 Superior (ammo always 0);
## ticks are sim ticks; a "day" here is tick / Defs.DAY_TICKS (0-based; the UI adds 1 if it shows 1-based days);
## prices are ints in the currency of the moment: value points (vp) before the charter, money after it (column cur).
##
## ---- HOST INTERFACE (L5 implements it on the colony side; duck-typed, held through a WeakRef, so the owner must
## keep the host object alive). Every method is required; all return ints / bools / arrays, never floats. ----
##   am_now() -> int                        the current sim tick
##   am_owner(bid) -> int                   the owning household id; -1 = public or the building is gone
##   am_kind(bid) -> String                 the building kind ("" when gone)
##   am_staffed(bid) -> int                 working staff now (0 = not staffed: no offers, no bids)
##   am_speed_bp(bid) -> int                work speed, 10000 = full (e.g. 6000 for a factory with no engineer lead)
##   am_grade(bid) -> int                   Arms.grade_for(colony, bid) (3.6.7), 0..2
##   am_has_tech(node) -> bool              a recipe's `tech` node is researched (only called with node != "")
##   am_has_inputs(bid, item) -> bool       the owner's claims already hold one cycle's inputs (else +1 day on ready)
##   am_dist(bid) -> int                    Chebyshev tiles to the nearest barracks or public depot; -1 = none
##   am_money() -> bool                     the charter has happened (prices and payment in money)
##   am_price(r) -> int                     price of Defs.Res r in the current currency (market_vp / BASE_VP before
##                                          the first market day; Market.price(g) after the charter)
##   am_wage_day() -> int                   a worker's day wage in the current currency (meals x BASE_VP[FOOD] before)
##   am_vp_to_money(v) -> int               the charter's vp-to-money rate (a vp deal paid after the charter)
##   am_kit_gaps() -> PackedInt32Array      ARMS_COUNT ints: arms still missing from squad loadouts
##   am_burn(item) -> int                   how much of an ammo id the army burns (any stable int; 0 = none)
##   am_public_ready(item, count) -> int    ready tick if a public workshop can make it via the order queue; -1 = no
##   am_arms() -> Arms                      colony.arms (the armoury: add on delivery, queue_add for a public pick)
##   am_wants(hid) -> Array                 the household's current wants, Defs.Res ids, highest value first
##   am_spendable(r) -> int                 public stockpile of r the market may pay out (after the soldiers' 1-day
##                                          food reserve and any other reserve)
##   am_transfer(hid, r, n) -> void         move n of r from the public stockpile into the household's claims
##                                          (citizens.debit(public) + citizens.credit(hid))
##   am_treasury() -> int                   money the treasury can pay now (after the charter)
##   am_pay_money(bid, hid, amt) -> void    Gov.pay(account_of(bid), amt, "ARMS")
##   am_news(text) -> void                  one news line
##
## ---- PUBLIC API (frozen names; army-modern section 11) ----
##   attach(host) / host                    set the host (WeakRef)
##   slow_tick(t)                           call every sim tick (or at least on ticks with t % SLOW_TICKS == SLOW_PHASE);
##                                          it works only on those ticks (never on econ slot ticks t % 750 <= 12)
##                                          and returns after one check when the market is empty
##   maker_review(bid)                      a household that owns arms shop `bid` reviews (L19): registers the maker,
##                                          maybe one offer, maybe bids on open requests
##   demand_vp(kind) -> int                 shortage signal for the household build choice (3.6.1)
##   next_job(bid) -> int                   item of the shop's oldest unfinished deal, -1 = nothing to make (L12)
##   made(bid, item, grade, n) -> int       a finished cycle at a private shop (L12): units placed into deals; any
##                                          surplus becomes the maker's held stock
##   loot(bid) -> Array                     [[item, grade, n], ...] bandits take the shop's held stock and the made
##                                          units of its deals that are still at the shop (L9)
##   accept(offer_id) / decline(offer_id) -> bool
##   post(item, count, due_day, max_price := 0, auto := true) -> int    request id, -1 when refused
##   cancel(request_id) -> bool / pick(request_id, row) -> bool (row 0..2 a bid in view order, -1 the public row)
##   set_auto(request_id, on) -> bool / cancel_deal(deal_id) -> bool
##   add_maker(bid) -> bool / remove_maker(bid)       (L5: a private arms shop was built / destroyed or sold)
##   validation for L11: offer_open(id), can_post(item, count, due_day) -> "" or reason, request_open(id),
##     can_pick(id, row), can_cancel_deal(id), deal_exists(id)
##   views for L20: offers_view(), requests_view(), deals_view(), deals_of(bid), maker_view(bid), want_list(),
##     material_cost(item), quote(bid, item), offers_n(), requests_n(), deals_n(), makers_n()
##   is_empty(), to_save() -> {} when empty, from_save(d), canonical() -> PackedInt32Array (EMPTY when empty)
##
## Determinism: ints only, no RNG, no wall clock, no Dictionary iteration for state; every table is a packed int
## array kept in ascending id order and scanned in that order. Cost: nothing per tick; the slow tick scans at most
## 6 offers + 8 requests + 32 deals + the makers; a review is 1 offer check + at most 8 request checks.

const Defs = preload("res://sim/defs.gd")
const Look = preload("res://sim/look.gd")
const ArmsScr = preload("res://sim/army/arms.gd")

const DAY := Defs.DAY_TICKS
const DAY_WORK := Defs.NIGHT_START       # = DefsCit.DAY_WORK_TICKS: working ticks in a game day
const ARMS_N := ArmsScr.ARMS_COUNT

const SLOW_TICKS := 30
const SLOW_PHASE := 15                   # 750 % 30 == 0, so t % 30 == 15 never lands on an econ slot (t % 750 <= 12)
const OFFERS_MAX := 6
const REQUESTS_MAX := 8
const BIDS_MAX := 3
const DEALS_MAX := 32
const MAKER_DEALS_MAX := 4
const MAKERS_MAX := 64
const MISS_CAP := 16
const OFFER_LIFE := 2 * DAY
const BID_WINDOW := DAY
const DECLINE_COOLDOWN := DAY / 2
const DEMAND_WINDOW := 2 * DAY
const CANCEL_LATE := 2 * DAY
const OFFER_SPAN := 2 * DAY              # an offer is at most what the shop makes in 2 days
const COUNT_MAX := 999
const DUE_DAYS_MAX := 3650                 # ten years ahead, as for contracts (R_DUE is a tick in 32 bits)
const E_DUE_FAR := "latest day is too far away (at most 3650 days)"
const PRICE_MAX := 1 << 24
const MARGIN_START := 2000
const MARGIN_MIN := 500
const MARGIN_MAX := 4000
const MARGIN_STEP := 500
const MARGIN_BUSY := 250
const GRADE_PREM_BP := [0, 1500, 3000]
const LATE_PAY_BP := 7500
const CART_BASE := 300
const CART_PER_TILE := 6
const CART_MAX := 1800
## The four arms workshop kinds (3.4), in the order the public row looks for a recipe.
const ARMS_KINDS := ["smithy", "arsenal", "arms_factory", "vehicle_factory"]

enum { MAKING, HELD, CART }                          # deal states; DONE / CANCELLED rows leave the table
enum { MISS_NONE, MISS_NO_MAKER, MISS_BUSY, MISS_TOO_SLOW, MISS_PRICE }   # higher = closer to a bid

# Table columns (append only; a missing column loads as its default).
const M_BID := 0
const M_MARGIN := 1
const M_ON_TIME := 2
const M_LATE := 3
const M_IDLE := 4          # tick the shop last became idle (no deals); -1 = busy
const M_COOL := 5          # no offer before this tick (declined offer)
const M_CREDIT := 6        # payment remainder under one unit, vp
const M_HITEM := 7         # held stock item (-1 none)
const M_H0 := 8            # held stock per grade 0 / 1 / 2
const MC := 11
const M_DEF := [0, MARGIN_START, 0, 0, -1, 0, 0, -1, 0, 0, 0]

const O_ID := 0
const O_BID := 1
const O_ITEM := 2
const O_COUNT := 3
const O_GRADE := 4
const O_PRICE := 5
const O_READY := 6
const O_EXPIRES := 7
const O_HELD := 8          # 1 = the maker's held stock
const O_CUR := 9
const OC := 10
const O_DEF := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]

const R_ID := 0
const R_ITEM := 1
const R_COUNT := 2
const R_DUE := 3           # last tick of the latest day
const R_MAX := 4           # max price each, 0 = none
const R_AUTO := 5
const R_POSTED := 6
const R_STATE := 7         # 0 bid window open, 1 window closed
const R_MISS := 8          # MISS_* when the window closed with no private bid
const RC := 9
const R_DEF := [0, 0, 0, 0, 0, 1, 0, 0, 0]

const B_REQ := 0           # request id
const B_BID := 1
const B_PRICE := 2
const B_READY := 3
const B_GRADE := 4
const B_CUR := 5
const BC := 6
const B_DEF := [0, 0, 0, 0, 0, 0]

const D_ID := 0
const D_BID := 1
const D_ITEM := 2
const D_COUNT := 3
const D_MADE := 4
const D_GRADE := 5         # promised grade
const D_PRICE := 6
const D_DUE := 7           # last tick of the due day
const D_CUR := 8
const D_STATE := 9
const D_WAIT := 10         # ticks waited for payment before the cart left (not counted toward lateness)
const D_CART := 11         # arrival tick once on the cart
const D_M0 := 12           # made per grade 0 / 1 / 2
const D_WFROM := 15        # tick a payment wait began, -1 = not waiting
const D_SHORT := 16        # how much the last payment try was short (view)
const DC := 17
const D_DEF := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1, 0]

const X_TICK := 0
const X_ITEM := 1
const X_VALUE := 2
const X_REASON := 3
const XC := 4
const X_DEF := [0, 0, 0, 0]

const SAVE_V := 1
const HASH_TAG := 0x414D4B31             # "AMK1"

var mk := PackedInt32Array()     # makers, ascending bid
var of := PackedInt32Array()     # offers, ascending id
var rq := PackedInt32Array()     # requests, ascending id
var bd := PackedInt32Array()     # bids, ascending request id then arrival
var dl := PackedInt32Array()     # deals, ascending id
var ms := PackedInt32Array()     # recent misses (demand_vp), ascending tick
var next_id := 1

## Derived, never saved: the armoury's want list (3.6.3), recomputed at most once per tick on use. The Arms screens
## read it between steps: one answer for steps and one for reads (sim/look.gd).
var _want2: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var want: PackedInt32Array:
	get: return _want2[Look.on]
var _want_tick2 := PackedInt64Array([-1, -1])
var want_tick: int:
	get: return _want_tick2[Look.on]
	set(v): Look.put(_want_tick2, v)
## Tests (or a caller) may inject recipes: {kind: [crafts rows]}; null = read Defs.bdef(kind)["crafts"].
var crafts_override = null

var _wh: WeakRef = null
var _plan := PackedInt32Array()          # barter payment scratch (RES_COUNT)
var _t_price := 0                        # _bid_terms results
var _t_ready := 0
var _t_grade := 0
var _mv := true                         # v021-perf: some deal may be HELD or CART (see slow_tick); derived, never saved
var _mv_n := -1                         # dl.size() when the deal pass last ran
# v021-ladder: the slow tick's offers, requests and idle passes act only on rows that are due (offer expired, request
# past its latest day or bid window or waiting on an auto pick, maker idle a full day). Each pass notes the earliest
# tick one of its rows can be due and the row array's size; until then, with the size unchanged, the pass would do
# nothing and is skipped. Appends and cuts change the size; the in-place writes that can make a row due sooner
# (_set_idle_if_free, set_auto) zero the stamp. Derived, never saved.
const _NEVER := 1 << 62
var _of_due := 0
var _of_n := -1
var _rq_due := 0
var _rq_n := -1
var _idle_due := 0
var _idle_n := -1

var host:
	get:
		return _wh.get_ref() if _wh != null else null

func _init(h = null) -> void:
	for w2 in _want2:
		w2.resize(ARMS_N)
	attach(h)

func attach(h) -> void:
	_wh = weakref(h) if h != null else null
	want_tick = -1

# --- small helpers --------------------------------------------------------------------------------------------

static func day_of(t: int) -> int:
	return t / DAY if t >= 0 else -1

static func end_of_day(t: int) -> int:
	return day_of(t) * DAY + DAY - 1

func makers_n() -> int:
	return mk.size() / MC

func offers_n() -> int:
	return of.size() / OC

func requests_n() -> int:
	return rq.size() / RC

func bids_n() -> int:
	return bd.size() / BC

func deals_n() -> int:
	return dl.size() / DC

func is_empty() -> bool:
	return mk.is_empty() and of.is_empty() and rq.is_empty() and bd.is_empty() and dl.is_empty() and ms.is_empty()

## Ids come from one counter. It restarts at 1 whenever the whole market is empty, so a peer that loaded an empty
## market (no save key) and a peer that kept running agree on the next id.
func _new_id() -> int:
	if is_empty():
		next_id = 1
	var id := next_id
	next_id += 1
	return id

static func _cut(a: PackedInt32Array, row: int, cols: int) -> PackedInt32Array:
	var out := a.slice(0, row * cols)
	out.append_array(a.slice(row * cols + cols))
	return out

func _find(a: PackedInt32Array, cols: int, col: int, v: int) -> int:
	var n := a.size() / cols
	for i in n:
		if a[i * cols + col] == v:
			return i
	return -1

func _maker_idx(bid: int) -> int:
	return _find(mk, MC, M_BID, bid)

func _offer_idx(id: int) -> int:
	return _find(of, OC, O_ID, id)

func _req_idx(id: int) -> int:
	return _find(rq, RC, R_ID, id)

func _deal_idx(id: int) -> int:
	return _find(dl, DC, D_ID, id)

func _margin_add(bid: int, dv: int) -> void:
	var mi := _maker_idx(bid)
	if mi >= 0:
		mk[mi * MC + M_MARGIN] = clampi(mk[mi * MC + M_MARGIN] + dv, MARGIN_MIN, MARGIN_MAX)

func _open_deals(bid: int) -> int:
	var n := 0
	for i in deals_n():
		if dl[i * DC + D_BID] == bid:
			n += 1
	return n

func _news(text: String) -> void:
	var h = host
	if h != null:
		h.am_news(text)

# --- recipes and prices (3.6.2) ---------------------------------------------------------------------------------

func _rows(kind: String) -> Array:
	if kind == "":
		return []
	if crafts_override is Dictionary:
		var o = crafts_override.get(kind, [])
		return o if o is Array else []
	if not Defs.has_kind(kind):
		return []
	var c = Defs.bdef(kind).get("crafts", [])
	return c if c is Array else []

func _tech_ok(row: Dictionary) -> bool:
	var node := String(row.get("tech", ""))
	if node == "":
		return true
	var h = host
	return h != null and bool(h.am_has_tech(node))

## The kind's arms recipe for item ({} when it has none or its tech is missing).
func _row_for(kind: String, item: int) -> Dictionary:
	for row in _rows(kind):
		if row is Dictionary and bool(row.get("arms", false)) and int(row.get("out", -1)) == item:
			return row if _tech_ok(row) else {}
	return {}

func _is_arms_kind(kind: String) -> bool:
	for row in _rows(kind):
		if row is Dictionary and bool(row.get("arms", false)):
			return true
	return false

## The first arms kind (ARMS_KINDS order) with an unlocked recipe for item.
func _recipe_any(item: int) -> Dictionary:
	for kind in ARMS_KINDS:
		var row := _row_for(kind, item)
		if not row.is_empty():
			return row
	return {}

static func _row_n(row: Dictionary) -> int:
	return maxi(1, int(row.get("n", 1)))

static func _row_ticks(row: Dictionary) -> int:
	return maxi(1, int(row.get("ticks", 1)))

## Sum over the recipe's inputs of n * price(r), for ONE cycle (row.n units).
func _inputs_cycle(row: Dictionary) -> int:
	var h = host
	if h == null:
		return 0
	var s := 0
	var ins = row.get("in", [])
	if ins is Array:
		for p in ins:
			if (p is Array or p is PackedInt32Array) and p.size() >= 2:
				s += int(p[1]) * maxi(0, int(h.am_price(int(p[0]))))
	return s

## Public workshops' price each: inputs only, no labour, no margin (3.6.5). -1 when nothing can make it.
func material_cost(item: int) -> int:
	if not ArmsScr.valid_item(item):
		return -1
	var row := _recipe_any(item)
	if row.is_empty():
		return -1
	return maxi(1, _inputs_cycle(row) / _row_n(row))

## cost(item, b) = (inputs + recipe_ticks * staff * wage_per_day / DAY_WORK_TICKS) / out_count
func _cost_each(bid: int, row: Dictionary) -> int:
	var h = host
	var staff := maxi(1, int(h.am_staffed(bid)))
	var lab := _row_ticks(row) * staff * maxi(0, int(h.am_wage_day())) / DAY_WORK
	return (_inputs_cycle(row) + lab) / _row_n(row)

func _margin_eff(mi: int, open: int) -> int:
	var mg: int = mk[mi * MC + M_MARGIN]
	if open >= 2:
		mg += MARGIN_BUSY * open
	return clampi(mg, MARGIN_MIN, MARGIN_MAX)

static func _priced(cost: int, margin: int, grade: int) -> int:
	return clampi(cost * (10000 + margin + int(GRADE_PREM_BP[clampi(grade, 0, 2)])) / 10000, 1, PRICE_MAX)

## Wall ticks per unit at the shop's speed (recipe ticks are working ticks; a day has DAY_WORK of them).
func _unit_ticks(bid: int, row: Dictionary) -> int:
	var speed := clampi(int(host.am_speed_bp(bid)), 1, 100000)
	var den := DAY_WORK * speed * _row_n(row)
	return maxi(1, (_row_ticks(row) * DAY * 10000 + den - 1) / den)

## Ticks until the shop's unfinished deals are made.
func _queue_ticks(bid: int, kind: String) -> int:
	var q := 0
	for i in deals_n():
		var b := i * DC
		if dl[b + D_BID] != bid or dl[b + D_STATE] != MAKING:
			continue
		var row := _row_for(kind, dl[b + D_ITEM])
		if row.is_empty():
			row = _recipe_any(dl[b + D_ITEM])
		if row.is_empty():
			continue
		q += (dl[b + D_COUNT] - dl[b + D_MADE]) * _unit_ticks(bid, row)
	return q

func _cart_ticks(bid: int) -> int:
	var dist := int(host.am_dist(bid))
	if dist < 0:
		return CART_MAX
	return mini(CART_BASE + CART_PER_TILE * dist, CART_MAX)

func _inputs_day(bid: int, item: int) -> int:
	return 0 if bool(host.am_has_inputs(bid, item)) else DAY

func _cur() -> int:
	var h = host
	return 1 if h != null and bool(h.am_money()) else 0

## The price each a maker would ask for item right now (UI building panel); -1 when it can't make it.
func quote(bid: int, item: int) -> int:
	var h = host
	var mi := _maker_idx(bid)
	if h == null or mi < 0:
		return -1
	var row := _row_for(String(h.am_kind(bid)), item)
	if row.is_empty():
		return -1
	return _priced(_cost_each(bid, row), _margin_eff(mi, _open_deals(bid)), int(h.am_grade(bid)))

# --- the want list (3.6.3) ------------------------------------------------------------------------------------

## want = max(0, kit gaps + keep-N targets + unfilled request counts - armoury stock - incoming deals), per item.
func _want_fresh() -> void:
	var h = host
	if h == null:
		want.fill(0)
		return
	var now := int(h.am_now())
	if want_tick == now:
		return
	want_tick = now
	want.fill(0)
	var gaps = h.am_kit_gaps()
	if gaps is PackedInt32Array or gaps is Array:
		for i in mini(gaps.size(), ARMS_N):
			want[i] += maxi(0, int(gaps[i]))
	var arms = h.am_arms()
	if arms != null:
		for qi in int(arms.qn):
			var it: int = arms.q[qi * ArmsScr.QCOLS + ArmsScr.QC_ITEM]
			want[it] += int(arms.q[qi * ArmsScr.QCOLS + ArmsScr.QC_KEEP])
		for i in ARMS_N:
			want[i] -= int(arms.total(i))
	for i in requests_n():
		want[rq[i * RC + R_ITEM]] += rq[i * RC + R_COUNT]
	for i in deals_n():
		want[dl[i * DC + D_ITEM]] -= dl[i * DC + D_COUNT]
	for i in ARMS_N:
		if want[i] < 0:
			want[i] = 0

func want_list() -> PackedInt32Array:
	_want_fresh()
	return want.duplicate()

func _dirty() -> void:
	want_tick = -1

## 3.6.1: value of requests that closed with no private bid in the last 2 days (NO_MAKER / BUSY / TOO_SLOW) plus
## half the want list's value, over the items `kind` can make (recipe tech unlocked).
func demand_vp(kind: String) -> int:
	var h = host
	if h == null:
		return 0
	var now := int(h.am_now())
	var v := 0
	for i in ms.size() / XC:
		var b := i * XC
		var rs: int = ms[b + X_REASON]
		if now - ms[b + X_TICK] > DEMAND_WINDOW or rs < MISS_NO_MAKER or rs > MISS_TOO_SLOW:
			continue
		if not _row_for(kind, ms[b + X_ITEM]).is_empty():
			v += ms[b + X_VALUE]
	var half := 0
	_want_fresh()
	for row in _rows(kind):
		if not (row is Dictionary) or not bool(row.get("arms", false)):
			continue
		var it := int(row.get("out", -1))
		if not ArmsScr.valid_item(it) or want[it] <= 0 or not _tech_ok(row):
			continue
		half += want[it] * maxi(1, _inputs_cycle(row) / _row_n(row))
	return v + half / 2

# --- makers ---------------------------------------------------------------------------------------------------

## Registers a private arms shop (owner household >= 0, an arms kind). Idempotent. false when refused or full.
func add_maker(bid: int) -> bool:
	if _maker_idx(bid) >= 0:
		return true
	var h = host
	if h == null or int(h.am_owner(bid)) < 0 or not _is_arms_kind(String(h.am_kind(bid))):
		return false
	if makers_n() >= MAKERS_MAX:
		return false
	var row := PackedInt32Array(M_DEF)
	row[M_BID] = bid
	row[M_IDLE] = int(h.am_now())
	# keep ascending bid order
	var at := makers_n()
	for i in makers_n():
		if mk[i * MC + M_BID] > bid:
			at = i
			break
	var out := mk.slice(0, at * MC)
	out.append_array(row)
	out.append_array(mk.slice(at * MC))
	mk = out
	return true

## The shop is gone (destroyed, sold to the state, family gone): its held stock is lost, its offers and bids are
## withdrawn, deals not yet on a cart are cancelled. A deal already on the cart still arrives.
func remove_maker(bid: int) -> void:
	var i := offers_n() - 1
	while i >= 0:
		if of[i * OC + O_BID] == bid:
			of = _cut(of, i, OC)
		i -= 1
	i = bids_n() - 1
	while i >= 0:
		if bd[i * BC + B_BID] == bid:
			bd = _cut(bd, i, BC)
		i -= 1
	i = deals_n() - 1
	while i >= 0:
		if dl[i * DC + D_BID] == bid and dl[i * DC + D_STATE] != CART:
			dl = _cut(dl, i, DC)
		i -= 1
	var mi := _maker_idx(bid)
	if mi >= 0:
		mk = _cut(mk, mi, MC)
	_dirty()

func _held_total(mi: int) -> int:
	var b := mi * MC
	return mk[b + M_H0] + mk[b + M_H0 + 1] + mk[b + M_H0 + 2]

## Adds units to the maker's held stock; false (units lost) when it already holds a different item.
func _hold(mi: int, item: int, grade: int, n: int) -> bool:
	if mi < 0 or n <= 0:
		return false
	var b := mi * MC
	if _held_total(mi) > 0 and mk[b + M_HITEM] != item:
		return false
	mk[b + M_HITEM] = item
	mk[b + M_H0 + clampi(grade, 0, 2)] += n
	return true

func _set_idle_if_free(bid: int, now: int) -> void:
	var mi := _maker_idx(bid)
	if mi >= 0 and mk[mi * MC + M_IDLE] < 0 and _open_deals(bid) == 0:
		mk[mi * MC + M_IDLE] = now
		_idle_due = 0

# --- the household review: offers and bids (3.6.3, 3.6.4) ----------------------------------------------------

func maker_review(bid: int) -> void:
	var h = host
	if h == null:
		return
	var mi := _maker_idx(bid)
	if mi < 0:
		if not add_maker(bid):
			return
		mi = _maker_idx(bid)
	elif int(h.am_owner(bid)) < 0:
		remove_maker(bid)
		return
	if int(h.am_staffed(bid)) <= 0:
		return
	var now := int(h.am_now())
	var kind := String(h.am_kind(bid))
	var open := _open_deals(bid)
	if open >= MAKER_DEALS_MAX:
		return
	var q := _queue_ticks(bid, kind)
	_try_offer(mi, bid, kind, open, q, now)
	if not rq.is_empty():
		_try_bids(mi, bid, kind, open, q, now)

func _offered(item: int) -> int:
	var n := 0
	for i in offers_n():
		if of[i * OC + O_ITEM] == item:
			n += of[i * OC + O_COUNT]
	return n

func _try_offer(mi: int, bid: int, kind: String, open: int, q: int, now: int) -> void:
	if offers_n() >= OFFERS_MAX or now < mk[mi * MC + M_COOL] or q > DAY:
		return
	if _find(of, OC, O_BID, bid) >= 0:
		return
	var h = host
	var cur := _cur()
	var row := PackedInt32Array(O_DEF)
	if _held_total(mi) > 0:
		# 1. held stock first, at the minimum margin, ready when the cart arrives
		var it: int = mk[mi * MC + M_HITEM]
		var hr := _row_for(kind, it)
		if hr.is_empty():
			hr = _recipe_any(it)
		var g := 0
		for gg in 3:
			if mk[mi * MC + M_H0 + gg] > 0:
				g = gg
		var cost := _cost_each(bid, hr) if not hr.is_empty() else 1
		row[O_ITEM] = it
		row[O_COUNT] = _held_total(mi)
		row[O_GRADE] = g
		row[O_PRICE] = _priced(cost, MARGIN_MIN, g)
		row[O_READY] = now + _cart_ticks(bid)
		row[O_HELD] = 1
	else:
		_want_fresh()
		var best := -1
		var bw := 0
		var brow := {}
		for r in _rows(kind):
			if not (r is Dictionary) or not bool(r.get("arms", false)):
				continue
			var it := int(r.get("out", -1))
			if not ArmsScr.valid_item(it) or not _tech_ok(r):
				continue
			var w := want[it] - _offered(it)
			if w > bw or (w == bw and w > 0 and it < best):
				best = it
				bw = w
				brow = r
		var count := 0
		if best < 0:
			# 3. nothing wanted: an idle (1 full day) shop offers the ammo the army burns most
			var idle: int = mk[mi * MC + M_IDLE]
			if idle < 0 or now - idle < DAY:
				return
			var burn := 0
			for r in _rows(kind):
				if not (r is Dictionary) or not bool(r.get("arms", false)):
					continue
				var it := int(r.get("out", -1))
				if not ArmsScr.is_ammo(it) or not _tech_ok(r):
					continue
				var bu := int(h.am_burn(it))
				if bu > burn or (bu == burn and bu > 0 and it < best):
					best = it
					burn = bu
					brow = r
			if best < 0:
				return
			count = OFFER_SPAN / _unit_ticks(bid, brow)
		else:
			# 2. the most wanted item it can make, at most 2 days of work
			count = mini(bw, OFFER_SPAN / _unit_ticks(bid, brow))
		count = clampi(count, 1, COUNT_MAX)
		var g := clampi(int(h.am_grade(bid)), 0, 2)
		if ArmsScr.is_ammo(best):
			g = 0
		row[O_ITEM] = best
		row[O_COUNT] = count
		row[O_GRADE] = g
		row[O_PRICE] = _priced(_cost_each(bid, brow), _margin_eff(mi, open), g)
		row[O_READY] = now + q + count * _unit_ticks(bid, brow) + _inputs_day(bid, best) + _cart_ticks(bid)
	row[O_ID] = _new_id()
	row[O_BID] = bid
	row[O_EXPIRES] = now + OFFER_LIFE
	row[O_CUR] = cur
	of.append_array(row)
	_news("Family %d offers %d %s" % [int(h.am_owner(bid)), row[O_COUNT], ArmsScr.item_name(row[O_ITEM]).to_lower()])

## Fills _t_price / _t_ready / _t_grade; returns MISS_NONE when the maker can bid, else why not.
func _bid_terms(mi: int, bid: int, kind: String, open: int, q: int, ri: int, now: int) -> int:
	var h = host
	var item: int = rq[ri * RC + R_ITEM]
	var row := _row_for(kind, item)
	if row.is_empty() or int(h.am_staffed(bid)) <= 0:
		return MISS_NO_MAKER
	if open >= MAKER_DEALS_MAX:
		return MISS_BUSY
	var count: int = rq[ri * RC + R_COUNT]
	_t_ready = now + q + count * _unit_ticks(bid, row) + _inputs_day(bid, item) + _cart_ticks(bid)
	if _t_ready > rq[ri * RC + R_DUE]:
		return MISS_TOO_SLOW
	_t_grade = 0 if ArmsScr.is_ammo(item) else clampi(int(h.am_grade(bid)), 0, 2)
	_t_price = _priced(_cost_each(bid, row), _margin_eff(mi, open), _t_grade)
	var mx: int = rq[ri * RC + R_MAX]
	if mx > 0 and _t_price > mx:
		return MISS_PRICE
	return MISS_NONE

## True when bid row a ranks before (b_price, b_ready, b_bid): lower price, then earlier ready, then lower bid.
static func _better(ap: int, ar: int, ab: int, bp: int, br: int, bb: int) -> bool:
	if ap != bp:
		return ap < bp
	if ar != br:
		return ar < br
	return ab < bb

func _try_bids(mi: int, bid: int, kind: String, open: int, q: int, now: int) -> void:
	var cur := _cur()
	for ri in requests_n():
		var rid: int = rq[ri * RC + R_ID]
		var kept := 0
		var worst := -1
		var mine := false
		for bi in bids_n():
			var b := bi * BC
			if bd[b + B_REQ] != rid:
				continue
			if bd[b + B_BID] == bid:
				mine = true
				break
			kept += 1
			if worst < 0 or _better(bd[worst * BC + B_PRICE], bd[worst * BC + B_READY], bd[worst * BC + B_BID],
					bd[b + B_PRICE], bd[b + B_READY], bd[b + B_BID]):
				worst = bi
		if mine or _bid_terms(mi, bid, kind, open, q, ri, now) != MISS_NONE:
			continue
		var row := PackedInt32Array([rid, bid, _t_price, _t_ready, _t_grade, cur])
		if kept < BIDS_MAX:
			# insert after the request's last bid (keeps ascending request id order)
			var at := bids_n()
			for bi in bids_n():
				if bd[bi * BC + B_REQ] > rid:
					at = bi
					break
			var out := bd.slice(0, at * BC)
			out.append_array(row)
			out.append_array(bd.slice(at * BC))
			bd = out
		elif _better(_t_price, _t_ready, bid, bd[worst * BC + B_PRICE], bd[worst * BC + B_READY], bd[worst * BC + B_BID]):
			for c in BC:
				bd[worst * BC + c] = row[c]

## The request's bid indices in view order (price, ready, bid). At most BIDS_MAX.
func _bid_rows(rid: int) -> PackedInt32Array:
	var idx := PackedInt32Array()
	for bi in bids_n():
		if bd[bi * BC + B_REQ] != rid:
			continue
		var at := idx.size()
		for k in idx.size():
			var o := idx[k] * BC
			if _better(bd[bi * BC + B_PRICE], bd[bi * BC + B_READY], bd[bi * BC + B_BID], bd[o + B_PRICE], bd[o + B_READY], bd[o + B_BID]):
				at = k
				break
		idx.insert(at, bi)
	return idx

# --- offers: accept / decline -----------------------------------------------------------------------------------

func offer_open(id: int) -> bool:
	return _offer_idx(id) >= 0

func accept(offer_id: int) -> bool:
	var oi := _offer_idx(offer_id)
	if oi < 0 or deals_n() >= DEALS_MAX:
		return false
	var b := oi * OC
	var bid: int = of[b + O_BID]
	var mi := _maker_idx(bid)
	if mi < 0:
		of = _cut(of, oi, OC)
		return false
	var did := _new_deal(bid, of[b + O_ITEM], of[b + O_COUNT], of[b + O_GRADE], of[b + O_PRICE], of[b + O_READY], of[b + O_CUR])
	if of[b + O_HELD] == 1:
		var db := _deal_idx(did) * DC
		var mb := mi * MC
		var n := 0
		for g in 3:
			dl[db + D_M0 + g] = mk[mb + M_H0 + g]
			n += mk[mb + M_H0 + g]
			mk[mb + M_H0 + g] = 0
		mk[mb + M_HITEM] = -1
		dl[db + D_COUNT] = n
		dl[db + D_MADE] = n
		dl[db + D_STATE] = HELD
		_mv = true
	_margin_add(bid, MARGIN_STEP)
	of = _cut(of, _offer_idx(offer_id), OC)
	_dirty()
	return true

func decline(offer_id: int) -> bool:
	var oi := _offer_idx(offer_id)
	if oi < 0:
		return false
	var bid: int = of[oi * OC + O_BID]
	_margin_add(bid, -MARGIN_STEP)
	var mi := _maker_idx(bid)
	var h = host
	if mi >= 0 and h != null:
		mk[mi * MC + M_COOL] = int(h.am_now()) + DECLINE_COOLDOWN
	of = _cut(of, oi, OC)
	return true

func _new_deal(bid: int, item: int, count: int, grade: int, price: int, ready: int, cur: int) -> int:
	var row := PackedInt32Array(D_DEF)
	row[D_ID] = _new_id()
	row[D_BID] = bid
	row[D_ITEM] = item
	row[D_COUNT] = count
	row[D_GRADE] = grade
	row[D_PRICE] = price
	row[D_DUE] = end_of_day(ready)
	row[D_CUR] = cur
	row[D_STATE] = MAKING
	dl.append_array(row)
	var mi := _maker_idx(bid)
	if mi >= 0:
		mk[mi * MC + M_IDLE] = -1
	return row[D_ID]

# --- requests: post / cancel / pick / auto ----------------------------------------------------------------------

func request_open(id: int) -> bool:
	return _req_idx(id) >= 0

## "" when a post would be accepted, else a short reason.
func can_post(item: int, count: int, due_day: int) -> String:
	var h = host
	if h == null:
		return "no colony"
	if not ArmsScr.valid_item(item):
		return "bad item"
	if count < 1 or count > COUNT_MAX:
		return "count must be 1-999"
	if due_day <= day_of(int(h.am_now())):
		return "latest day must be after today"
	if due_day > day_of(int(h.am_now())) + DUE_DAYS_MAX:
		return E_DUE_FAR
	if requests_n() >= REQUESTS_MAX:
		return "at most 8 open requests"
	if _recipe_any(item).is_empty():
		return "not researched"
	return ""

func post(item: int, count: int, due_day: int, max_price: int = 0, auto: bool = true) -> int:
	if can_post(item, count, due_day) != "":
		return -1
	var row := PackedInt32Array(R_DEF)
	row[R_ID] = _new_id()
	row[R_ITEM] = item
	row[R_COUNT] = count
	row[R_DUE] = due_day * DAY + DAY - 1
	row[R_MAX] = clampi(max_price, 0, PRICE_MAX)
	row[R_AUTO] = 1 if auto else 0
	row[R_POSTED] = int(host.am_now())
	rq.append_array(row)
	_dirty()
	return row[R_ID]

func _drop_request(ri: int) -> void:
	var rid: int = rq[ri * RC + R_ID]
	var i := bids_n() - 1
	while i >= 0:
		if bd[i * BC + B_REQ] == rid:
			bd = _cut(bd, i, BC)
		i -= 1
	rq = _cut(rq, ri, RC)
	_dirty()

func cancel(request_id: int) -> bool:
	var ri := _req_idx(request_id)
	if ri < 0:
		return false
	_drop_request(ri)
	return true

func set_auto(request_id: int, on: bool) -> bool:
	var ri := _req_idx(request_id)
	if ri < 0:
		return false
	rq[ri * RC + R_AUTO] = 1 if on else 0
	_rq_due = 0
	return true

func can_pick(request_id: int, row: int) -> bool:
	var ri := _req_idx(request_id)
	if ri < 0:
		return false
	if row == -1:
		var h = host
		return h != null and int(h.am_public_ready(rq[ri * RC + R_ITEM], rq[ri * RC + R_COUNT])) >= 0 \
			and h.am_arms() != null and int(h.am_arms().qn) < ArmsScr.QUEUE_CAP
	return row >= 0 and row < _bid_rows(request_id).size() and deals_n() < DEALS_MAX

func pick(request_id: int, row: int) -> bool:
	if not can_pick(request_id, row):
		return false
	var ri := _req_idx(request_id)
	var rows := _bid_rows(request_id)
	if row == -1:
		host.am_arms().queue_add(rq[ri * RC + R_ITEM], rq[ri * RC + R_COUNT], 0)
		for k in rows.size():
			_margin_add(bd[rows[k] * BC + B_BID], -MARGIN_STEP)
	else:
		var b := rows[row] * BC
		_new_deal(bd[b + B_BID], rq[ri * RC + R_ITEM], rq[ri * RC + R_COUNT], bd[b + B_GRADE], bd[b + B_PRICE], bd[b + B_READY], bd[b + B_CUR])
		for k in rows.size():
			_margin_add(bd[rows[k] * BC + B_BID], MARGIN_STEP if k == row else -MARGIN_STEP)
	_drop_request(ri)
	return true

## Auto (cheapest on time): lowest price each among on-time rows; ties earlier ready, then lower building id; the
## public row competes at its material cost with building id -1.
func _auto_pick(ri: int) -> bool:
	var rid: int = rq[ri * RC + R_ID]
	var due: int = rq[ri * RC + R_DUE]
	var rows := _bid_rows(rid)
	var best := -2
	var bp := 0
	var br := 0
	var bb := 0
	for k in rows.size():
		var b := rows[k] * BC
		if bd[b + B_READY] > due:
			continue
		if best == -2 or _better(bd[b + B_PRICE], bd[b + B_READY], bd[b + B_BID], bp, br, bb):
			best = k
			bp = bd[b + B_PRICE]
			br = bd[b + B_READY]
			bb = bd[b + B_BID]
	var item: int = rq[ri * RC + R_ITEM]
	var pr := int(host.am_public_ready(item, rq[ri * RC + R_COUNT]))
	if pr >= 0 and pr <= due:
		var mc := material_cost(item)
		if mc > 0 and (best == -2 or _better(mc, pr, -1, bp, br, bb)):
			best = -1
	if best == -2:
		return false
	return pick(rid, best)

## Why nobody bid: the reason of the maker that came closest (MISS_PRICE > TOO_SLOW > BUSY > NO_MAKER).
func _miss_reason(ri: int, now: int) -> int:
	var h = host
	var best := MISS_NO_MAKER
	for mi in makers_n():
		var bid: int = mk[mi * MC + M_BID]
		var kind := String(h.am_kind(bid))
		var why := _bid_terms(mi, bid, kind, _open_deals(bid), _queue_ticks(bid, kind), ri, now)
		if why > best:
			best = why
	return best

# --- industry hooks (L12) ---------------------------------------------------------------------------------------

func next_job(bid: int) -> int:
	for i in deals_n():
		var b := i * DC
		if dl[b + D_BID] == bid and dl[b + D_STATE] == MAKING and dl[b + D_MADE] < dl[b + D_COUNT]:
			return dl[b + D_ITEM]
	return -1

func made(bid: int, item: int, grade: int, n: int) -> int:
	if n <= 0 or not ArmsScr.valid_item(item):
		return 0
	var g := 0 if ArmsScr.is_ammo(item) else clampi(grade, 0, 2)
	var left := n
	for i in deals_n():
		if left <= 0:
			break
		var b := i * DC
		if dl[b + D_BID] != bid or dl[b + D_ITEM] != item or dl[b + D_STATE] != MAKING:
			continue
		var put := mini(left, dl[b + D_COUNT] - dl[b + D_MADE])
		if put <= 0:
			continue
		dl[b + D_MADE] += put
		dl[b + D_M0 + g] += put
		left -= put
		if dl[b + D_MADE] >= dl[b + D_COUNT]:
			dl[b + D_STATE] = HELD
			_mv = true
	if left > 0:
		_hold(_maker_idx(bid), item, g, left)
	return n - left

# --- deals: cancel, loot ------------------------------------------------------------------------------------------

func deal_exists(id: int) -> bool:
	return _deal_idx(id) >= 0

## Free before the maker starts (nothing made yet), or once 2 days late (payment waits excluded). Never on the cart.
func can_cancel_deal(id: int) -> bool:
	var di := _deal_idx(id)
	var h = host
	if di < 0 or h == null:
		return false
	var b := di * DC
	if dl[b + D_STATE] == CART:
		return false
	if dl[b + D_STATE] == MAKING and dl[b + D_MADE] == 0:
		return true
	return int(h.am_now()) - _waited(di, int(h.am_now())) > dl[b + D_DUE] + CANCEL_LATE

func cancel_deal(id: int) -> bool:
	if not can_cancel_deal(id):
		return false
	var di := _deal_idx(id)
	var b := di * DC
	var bid: int = dl[b + D_BID]
	var mi := _maker_idx(bid)
	var lost := 0
	for g in 3:
		var n: int = dl[b + D_M0 + g]
		if n > 0 and not _hold(mi, dl[b + D_ITEM], g, n):
			lost += n
	if lost > 0:
		_news("Family %d scrapped %d %s (cancelled deal)" % [int(host.am_owner(bid)), lost, ArmsScr.item_name(dl[b + D_ITEM]).to_lower()])
	dl = _cut(dl, di, DC)
	_set_idle_if_free(bid, int(host.am_now()))
	_dirty()
	return true

func loot(bid: int) -> Array:
	var out: Array = []
	var mi := _maker_idx(bid)
	if mi >= 0 and _held_total(mi) > 0:
		var mb := mi * MC
		for g in 3:
			if mk[mb + M_H0 + g] > 0:
				out.append([mk[mb + M_HITEM], g, mk[mb + M_H0 + g]])
				mk[mb + M_H0 + g] = 0
		mk[mb + M_HITEM] = -1
	for i in deals_n():
		var b := i * DC
		if dl[b + D_BID] != bid or dl[b + D_STATE] == CART or dl[b + D_MADE] == 0:
			continue
		for g in 3:
			if dl[b + D_M0 + g] > 0:
				out.append([dl[b + D_ITEM], g, dl[b + D_M0 + g]])
				dl[b + D_M0 + g] = 0
		dl[b + D_MADE] = 0
		dl[b + D_STATE] = MAKING
		dl[b + D_WFROM] = -1
		dl[b + D_SHORT] = 0
	return out

# --- payment (3.6.6) --------------------------------------------------------------------------------------------

func _waited(di: int, now: int) -> int:
	var b := di * DC
	var w: int = dl[b + D_WAIT]
	if dl[b + D_STATE] == HELD and dl[b + D_WFROM] >= 0:
		w += now - dl[b + D_WFROM]
	return w

## Units at their actual grade, each capped at the promised grade's price; 25 % less when late.
func _pay_amount(di: int, late: bool) -> int:
	var b := di * DC
	var pe: int = dl[b + D_PRICE]
	var den := 10000 + int(GRADE_PREM_BP[clampi(dl[b + D_GRADE], 0, 2)])
	var s := 0
	for g in 3:
		s += dl[b + D_M0 + g] * mini(pe, pe * (10000 + int(GRADE_PREM_BP[g])) / den)
	if late:
		s = s * LATE_PAY_BP / 10000
	return s

## Pays (when apply) or checks; returns 0 when paid / payable, else how much is short (>= 1).
## Barter: the household's wants first (highest value first), then food, then Defs.Res order, from the spendable
## public stockpile at the current prices; a remainder under one unit of the cheapest good becomes the maker's
## credit. Money: all or nothing from the treasury.
func _pay(di: int, amt: int, apply: bool) -> int:
	var h = host
	var b := di * DC
	var bid: int = dl[b + D_BID]
	var hid := int(h.am_owner(bid))
	var mi := _maker_idx(bid)
	var credit: int = mk[mi * MC + M_CREDIT] if mi >= 0 else 0
	if hid < 0:
		return 0      # the family is gone: the cart still delivers, nobody to pay
	if bool(h.am_money()):
		var due := amt
		if dl[b + D_CUR] == 0:
			due = int(h.am_vp_to_money(amt))
		if credit > 0:
			due += int(h.am_vp_to_money(credit))
		var have := int(h.am_treasury())
		if have < due:
			return maxi(1, due - have)
		if apply:
			if due > 0:
				h.am_pay_money(bid, hid, due)
			if mi >= 0:
				mk[mi * MC + M_CREDIT] = 0
		return 0
	var res_n := Defs.RES_COUNT
	if _plan.size() != res_n:
		_plan.resize(res_n)
	_plan.fill(0)
	var rem := amt + credit
	var seen := 0
	var minp := 0
	for r in res_n:
		var p := int(h.am_price(r))
		if p > 0 and (minp == 0 or p < minp):
			minp = p
	var order: Array = []
	var wants = h.am_wants(hid)
	if wants is Array or wants is PackedInt32Array:
		order.append_array(Array(wants))
	order.append(Defs.Res.FOOD)
	for r in res_n:
		order.append(r)
	for v in order:
		var r := int(v)
		if rem <= 0:
			break
		if r < 0 or r >= res_n or (seen >> r) & 1:
			continue
		seen |= 1 << r
		var p := int(h.am_price(r))
		if p <= 0:
			continue
		var n := mini(maxi(0, int(h.am_spendable(r))), rem / p)
		if n > 0:
			_plan[r] = n
			rem -= n * p
	if minp > 0 and rem >= minp:
		return rem
	if apply:
		for r in res_n:
			if _plan[r] > 0:
				h.am_transfer(hid, r, _plan[r])
		if mi >= 0:
			mk[mi * MC + M_CREDIT] = maxi(0, rem)
	return 0

# --- the slow tick (3.6.13) ----------------------------------------------------------------------------------------

func slow_tick(t: int) -> void:
	if t % SLOW_TICKS != SLOW_PHASE:
		return
	if mk.is_empty() and rq.is_empty() and dl.is_empty() and of.is_empty() and ms.is_empty():
		return
	var h = host
	if h == null:
		return
	# offers: expiry lowers the maker's margin
	# (v021-ladder: skipped while no offer is due and none was added or cut; see _of_due)
	var i := 0
	var nd := 0
	if t >= _of_due or of.size() != _of_n:
		_of_due = _NEVER
		nd = _NEVER
		i = offers_n() - 1
		while i >= 0:
			var e: int = of[i * OC + O_EXPIRES]
			if t >= e:
				_margin_add(of[i * OC + O_BID], -MARGIN_STEP)
				of = _cut(of, i, OC)
			elif e < nd:
				nd = e
			i -= 1
		_of_due = mini(_of_due, nd)
		_of_n = of.size()
	# requests: latest day passed, bid window close (miss record), auto pick
	# (v021-perf: the row count is a local, re-read after every helper call that could change rq)
	# (v021-ladder: skipped while no request is due and none was posted or cut; a request waiting on an auto pick is
	# due every slow tick, since a bid or the public stock can arrive at any time)
	if t >= _rq_due or rq.size() != _rq_n:
		_rq_due = _NEVER
		nd = _NEVER
		i = 0
		var n := requests_n()
		while i < n:
			var b := i * RC
			if t > rq[b + R_DUE]:
				_drop_request(i)
				n = requests_n()
				continue
			if rq[b + R_STATE] == 0 and t >= rq[b + R_POSTED] + BID_WINDOW:
				rq[b + R_STATE] = 1
				if _bid_rows(rq[b + R_ID]).is_empty():
					var why := _miss_reason(i, t)
					rq[b + R_MISS] = why
					_note_miss(t, rq[b + R_ITEM], rq[b + R_COUNT] * maxi(0, material_cost(rq[b + R_ITEM])), why)
				n = requests_n()
			if rq[b + R_STATE] == 1 and rq[b + R_AUTO] == 1:
				var picked := _auto_pick(i)
				n = requests_n()
				if picked:
					continue
				nd = 0
			elif rq[b + R_STATE] == 0:
				nd = mini(nd, mini(rq[b + R_POSTED] + BID_WINDOW, rq[b + R_DUE] + 1))
			else:
				nd = mini(nd, rq[b + R_DUE] + 1)
			i += 1
		_rq_due = mini(_rq_due, nd)
		_rq_n = rq.size()
	# makers whose family or building is gone (L5 should call remove_maker; this is the backstop)
	# v021-perf: a host with am_any_lost(rows, stride, offset) answers "would am_owner be < 0 for any maker?" in one
	# call; only then does the per-maker loop run, exactly as before (same calls, same order). Hosts without it
	# (tests' stubs) always take the loop.
	if not mk.is_empty() and (not h.has_method("am_any_lost") or bool(h.am_any_lost(mk, MC, M_BID))):
		i = makers_n() - 1
		while i >= 0:
			if int(h.am_owner(mk[i * MC + M_BID])) < 0:
				remove_maker(mk[i * MC + M_BID])
			i -= 1
	# deals: depart when payable, deliver on arrival. MAKING deals (most of them) need nothing here: one read and on.
	# (v021-perf: the row count is a local, re-read after every cut or helper call)
	# (v021-perf: _mv false and dl the size this pass last saw: no deal is HELD or CART, so the pass would change
	# nothing and is skipped. Every write of HELD sets _mv; CART is only reached from HELD, here.)
	if _mv or dl.size() != _mv_n:
		_mv = false
		_deals_pass(t)
		_mv_n = dl.size()
	# makers: a full idle day lowers the margin
	# (v021-ladder: skipped while no maker is due and none was added or cut; see _idle_due)
	if t >= _idle_due or mk.size() != _idle_n:
		_idle_due = _NEVER
		nd = _NEVER
		for mi in makers_n():
			var b := mi * MC
			var e: int = mk[b + M_IDLE]
			if e >= 0:
				if t - e >= DAY:
					mk[b + M_MARGIN] = clampi(mk[b + M_MARGIN] - MARGIN_STEP, MARGIN_MIN, MARGIN_MAX)
					e += DAY
					mk[b + M_IDLE] = e
				if e + DAY < nd:
					nd = e + DAY
		_idle_due = mini(_idle_due, nd)
		_idle_n = mk.size()
	# misses older than the demand window
	while not ms.is_empty() and t - ms[X_TICK] > DEMAND_WINDOW:
		ms = ms.slice(XC)

## The slow tick's deal pass (v021-perf: split out of slow_tick unchanged; it sets _mv for every HELD or CART deal).
func _deals_pass(t: int) -> void:
	var i := 0
	var n := deals_n()
	while i < n:
		var b := i * DC
		var st: int = dl[b + D_STATE]
		if st != HELD and st != CART:
			i += 1
			continue
		_mv = true
		if st == HELD:
			var bid: int = dl[b + D_BID]
			if _maker_idx(bid) < 0:
				dl = _cut(dl, i, DC)     # shop gone with the batch
				_dirty()
				n = deals_n()
				continue
			var arrive := t + _cart_ticks(bid)
			var late := arrive - _waited(i, t) > dl[b + D_DUE]
			var short := _pay(i, _pay_amount(i, late), false)
			if short == 0:
				dl[b + D_WAIT] = _waited(i, t)
				dl[b + D_WFROM] = -1
				dl[b + D_SHORT] = 0
				dl[b + D_STATE] = CART
				dl[b + D_CART] = arrive
			else:
				if dl[b + D_WFROM] < 0:
					dl[b + D_WFROM] = t
				dl[b + D_SHORT] = short
			n = deals_n()
		elif st == CART and t >= dl[b + D_CART]:
			var gone := _deliver(i, t)
			n = deals_n()
			if gone:
				continue
		i += 1

## Arrival: pay, then the units go into the armoury at their grades. false (kept, retried) when payment is short.
func _deliver(di: int, t: int) -> bool:
	var h = host
	var b := di * DC
	var late := dl[b + D_CART] - dl[b + D_WAIT] > dl[b + D_DUE]
	var amt := _pay_amount(di, late)
	var short := _pay(di, amt, true)
	if short > 0:
		if dl[b + D_WFROM] < 0:
			dl[b + D_WFROM] = t
		dl[b + D_SHORT] = short
		return false
	var arms = h.am_arms()
	var bid: int = dl[b + D_BID]
	var item: int = dl[b + D_ITEM]
	if arms != null:
		for g in 3:
			if dl[b + D_M0 + g] > 0:
				arms.add(item, g, dl[b + D_M0 + g])
	var mi := _maker_idx(bid)
	if mi >= 0:
		mk[mi * MC + (M_LATE if late else M_ON_TIME)] += 1
	var unit := "money" if bool(h.am_money()) else "vp"
	_news("Family %d delivered %d %s (%d Superior, %d Fine, %d Standard) %s: %d %s" % [int(h.am_owner(bid)),
		dl[b + D_COUNT], ArmsScr.item_name(item).to_lower(), dl[b + D_M0 + 2], dl[b + D_M0 + 1], dl[b + D_M0],
		"late" if late else "on time", amt, unit])
	dl = _cut(dl, di, DC)
	_set_idle_if_free(bid, t)
	_dirty()
	return true

func _note_miss(t: int, item: int, value: int, why: int) -> void:
	if ms.size() / XC >= MISS_CAP:
		ms = ms.slice(XC)
	ms.append_array(PackedInt32Array([t, item, clampi(value, 0, PRICE_MAX), why]))

# --- read-only views (L20) ----------------------------------------------------------------------------------------

func _hid(bid: int) -> int:
	var h = host
	return int(h.am_owner(bid)) if h != null else -1

func _record(bid: int) -> Array:
	var mi := _maker_idx(bid)
	if mi < 0:
		return [0, 0]
	return [mk[mi * MC + M_ON_TIME], mk[mi * MC + M_LATE]]

## Newest first.
func offers_view() -> Array:
	var out: Array = []
	var i := offers_n() - 1
	while i >= 0:
		var b := i * OC
		out.append({"id": of[b + O_ID], "bid": of[b + O_BID], "hid": _hid(of[b + O_BID]), "item": of[b + O_ITEM],
			"count": of[b + O_COUNT], "grade": of[b + O_GRADE], "price_each": of[b + O_PRICE],
			"total": of[b + O_PRICE] * of[b + O_COUNT], "ready_tick": of[b + O_READY], "ready_day": day_of(of[b + O_READY]),
			"expires_tick": of[b + O_EXPIRES], "held": of[b + O_HELD] == 1, "cur": of[b + O_CUR]})
		i -= 1
	return out

func requests_view() -> Array:
	var out: Array = []
	var h = host
	for i in requests_n():
		var b := i * RC
		var rid: int = rq[b + R_ID]
		var bids: Array = []
		var rows := _bid_rows(rid)
		for k in rows.size():
			var o := rows[k] * BC
			var rec := _record(bd[o + B_BID])
			bids.append({"row": k, "bid": bd[o + B_BID], "hid": _hid(bd[o + B_BID]), "price_each": bd[o + B_PRICE],
				"ready_tick": bd[o + B_READY], "ready_day": day_of(bd[o + B_READY]), "grade": bd[o + B_GRADE],
				"on_time": rec[0], "deliveries": rec[0] + rec[1], "cur": bd[o + B_CUR]})
		var pub := {}
		if h != null:
			var pr := int(h.am_public_ready(rq[b + R_ITEM], rq[b + R_COUNT]))
			if pr >= 0:
				pub = {"cost_each": material_cost(rq[b + R_ITEM]), "ready_tick": pr, "ready_day": day_of(pr)}
		out.append({"id": rid, "item": rq[b + R_ITEM], "count": rq[b + R_COUNT], "due_day": day_of(rq[b + R_DUE]),
			"max_price": rq[b + R_MAX], "auto": rq[b + R_AUTO] == 1, "posted_tick": rq[b + R_POSTED],
			"window_open": rq[b + R_STATE] == 0, "reason": rq[b + R_MISS], "bids": bids, "public": pub})
	return out

func _deal_dict(i: int, now: int) -> Dictionary:
	var b := i * DC
	return {"id": dl[b + D_ID], "bid": dl[b + D_BID], "hid": _hid(dl[b + D_BID]), "item": dl[b + D_ITEM],
		"count": dl[b + D_COUNT], "made": dl[b + D_MADE], "by_grade": [dl[b + D_M0], dl[b + D_M0 + 1], dl[b + D_M0 + 2]],
		"grade": dl[b + D_GRADE], "price_each": dl[b + D_PRICE], "due_day": day_of(dl[b + D_DUE]), "cur": dl[b + D_CUR],
		"state": dl[b + D_STATE], "cart_tick": dl[b + D_CART],
		"late": (dl[b + D_CART] if dl[b + D_STATE] == CART else now) - _waited(i, now) > dl[b + D_DUE],
		"waiting_pay": dl[b + D_WFROM] >= 0, "short": dl[b + D_SHORT], "can_cancel": can_cancel_deal(dl[b + D_ID])}

func deals_view() -> Array:
	var out: Array = []
	var h = host
	var now := int(h.am_now()) if h != null else 0
	for i in deals_n():
		out.append(_deal_dict(i, now))
	return out

## A shop's open deals (building panel; L19 posts their inputs as wants).
func deals_of(bid: int) -> Array:
	var out: Array = []
	var h = host
	var now := int(h.am_now()) if h != null else 0
	for i in deals_n():
		if dl[i * DC + D_BID] == bid:
			out.append(_deal_dict(i, now))
	return out

func maker_view(bid: int) -> Dictionary:
	var mi := _maker_idx(bid)
	if mi < 0:
		return {}
	var b := mi * MC
	return {"bid": bid, "margin_bp": mk[b + M_MARGIN], "on_time": mk[b + M_ON_TIME], "late": mk[b + M_LATE],
		"idle_since": mk[b + M_IDLE], "cooldown_until": mk[b + M_COOL], "credit": mk[b + M_CREDIT],
		"held_item": mk[b + M_HITEM], "held": [mk[b + M_H0], mk[b + M_H0 + 1], mk[b + M_H0 + 2]],
		"open_deals": _open_deals(bid)}

# --- save / hash (3.6.9) -------------------------------------------------------------------------------------------

func clear() -> void:
	_of_due = 0
	_rq_due = 0
	_idle_due = 0
	mk = PackedInt32Array()
	of = PackedInt32Array()
	rq = PackedInt32Array()
	bd = PackedInt32Array()
	dl = PackedInt32Array()
	ms = PackedInt32Array()
	next_id = 1
	want_tick = -1

static func _ints(a: PackedInt32Array) -> Array:
	var out: Array = []
	for v in a:
		out.append(int(v))
	return out

func to_save() -> Dictionary:
	if is_empty():
		return {}
	return {"v": SAVE_V, "id": next_id,
		"mc": MC, "m": _ints(mk), "oc": OC, "o": _ints(of), "rc": RC, "r": _ints(rq),
		"bc": BC, "b": _ints(bd), "dc": DC, "d": _ints(dl), "xc": XC, "x": _ints(ms)}

static func _load_rows(d: Dictionary, key: String, ckey: String, cols: int, defs: Array, cap: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var rows = d.get(key, [])
	var sc := int(d.get(ckey, cols))
	if sc <= 0 or not (rows is Array or rows is PackedInt32Array):
		return out
	var n := 0
	var p := 0
	while p + sc <= rows.size() and n < cap:
		for c in cols:
			out.append(int(rows[p + c]) if c < sc else int(defs[c]))
		p += sc
		n += 1
	return out

func from_save(d) -> void:
	clear()
	if not (d is Dictionary) or d.is_empty():
		return
	mk = _load_rows(d, "m", "mc", MC, M_DEF, MAKERS_MAX)
	of = _load_rows(d, "o", "oc", OC, O_DEF, OFFERS_MAX)
	rq = _load_rows(d, "r", "rc", RC, R_DEF, REQUESTS_MAX)
	bd = _load_rows(d, "b", "bc", BC, B_DEF, REQUESTS_MAX * BIDS_MAX)
	dl = _load_rows(d, "d", "dc", DC, D_DEF, DEALS_MAX)
	_mv = true
	ms = _load_rows(d, "x", "xc", XC, X_DEF, MISS_CAP)
	next_id = maxi(1, int(d.get("id", 1)))

func to_dict() -> Dictionary:
	return to_save()

func load_dict(d) -> void:
	from_save(d)

## EMPTY when is_empty(); else "AMK1", next_id, then each table as (row count, rows) in a fixed order.
func canonical() -> PackedInt32Array:
	var c := PackedInt32Array()
	if is_empty():
		return c
	c.append(HASH_TAG)
	c.append(next_id)
	for t in [mk, of, rq, bd, dl, ms]:
		c.append(t.size())
		c.append_array(t)
	return c
