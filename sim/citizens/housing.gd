## v0.2.1 housing (lane v021-H1): families build houses for themselves, to sell and to let (housing-plan.md §2, §4).
##
## The registry holds every SPARE house a family owns (a house that is not its own home): listed for sale or for
## rent, its price and daily rent, and the tenant family living in it. A family's own home is not a record here.
## Owned by households.gd (hh.housing; null while jobs are off and until the first record), so its save key and its
## canonical row exist only when it is non-empty: jobs off stays byte-identical (no key, no row).
##
## Rules: integers only; no RNG at all; every scan runs in ascending house id / household id (never Dictionary
## order). Rent and sale move claims only (citizens.transfer: stock unchanged). At most one owner and one tenant per
## house; a family is a tenant of at most one house; no family holds more than MAX_SPARE spares. Runs only inside a
## household review (choices.review -> review below), never per tick.
extends RefCounted

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const RES := DC.RES
const BP := DC.BP

const MAX_SPARE := 3          # no family holds more than 3 spare houses
const MARGIN_PCT := 20        # price = materials + labour, plus 20 %
const RENT_DIV := 30          # daily rent = price / 30
const MISS_NOTICE := 2        # missed rent days before a day's notice
const RENT_DAYS_MIN := 3      # a family moves into a let house only holding this many days' rent
const MAX_SETTLE_DAYS := 30   # rent days settled in one review at most (a long gap forgives the rest)
const BUILDER_LVL := 5        # a housebuilder needs a member at this Building level (has built before)
const SPEC_KIND := "house"    # what a housebuilder builds
const BUSINESS := "housebuilder"
const VACANT_MAX := 2         # no new housebuilder house while this many stand empty on the market

enum Mode { NONE, SALE, RENT }

# --- Registry (spare houses), ascending bid ------------------------------------------------------------------------
var bid := PackedInt32Array()
var owner := PackedInt32Array()
var tenant := PackedInt32Array()   # 0 = empty
var mode := PackedInt32Array()     # Mode
var price := PackedInt32Array()    # vp
var rent := PackedInt32Array()     # vp a day
var beds := PackedInt32Array()
var paid := PackedInt32Array()     # last game day the rent was settled
var missed := PackedInt32Array()   # rent days missed in a row
var notice := PackedInt32Array()   # game day the tenant was given notice (0 = none)
var spec := PackedByteArray()      # 1 = built as a housebuilder's house

# --- Home plans in flight, ascending hid (only while the family's home plan is open) ------------------------------
var p_hid := PackedInt32Array()
var p_old := PackedInt32Array()    # its home when the plan started
var p_spec := PackedByteArray()    # 1 = a housebuilder's house to sell or let (the family keeps its home)

var lv_price := true               # prices follow the building's level; false only while an older save loads

# --- Counters (canonical: they are state the test and the news read) ----------------------------------------------
var n_sold := 0
var n_let := 0
var n_evicted := 0
var n_spec := 0

func is_empty() -> bool:
	return bid.is_empty() and p_hid.is_empty() and n_sold == 0 and n_let == 0 and n_evicted == 0 and n_spec == 0

# === Read API (H3 art / UI; contract in handoffs/v021-H1.md) =======================================================

## Spare houses on the registry, ascending.
func houses() -> PackedInt32Array:
	return bid

func _find(b: int) -> int:
	var i: int = bid.bsearch(b)
	return i if i < bid.size() and bid[i] == b else -1

func has_house(b: int) -> bool:
	return _find(b) >= 0

func for_sale(b: int) -> bool:
	var i := _find(b)
	return i >= 0 and mode[i] == Mode.SALE

## Listed for rent and nobody lives there yet.
func for_rent(b: int) -> bool:
	var i := _find(b)
	return i >= 0 and mode[i] == Mode.RENT and tenant[i] == 0

func price_of(b: int) -> int:
	var i := _find(b)
	return price[i] if i >= 0 else 0

func rent_of(b: int) -> int:
	var i := _find(b)
	return rent[i] if i >= 0 else 0

func owner_of(b: int) -> int:
	var i := _find(b)
	return owner[i] if i >= 0 else 0

func tenant_of(b: int) -> int:
	var i := _find(b)
	return tenant[i] if i >= 0 else 0

func spares_of(h: int) -> int:
	var n := 0
	for i in bid.size():
		if owner[i] == h:
			n += 1
	return n

## Houses on the market nobody lives in (for sale or to let).
func vacant() -> int:
	var n := 0
	for i in bid.size():
		if tenant[i] == 0 and mode[i] != Mode.NONE:
			n += 1
	return n

## The house h rents (0 = none).
func rented_by(h: int) -> int:
	if h <= 0:
		return 0
	for i in bid.size():
		if tenant[i] == h:
			return bid[i]
	return 0

## h runs a housebuilder business: it holds a house it built to sell or let, or is building one.
func is_builder(h: int) -> bool:
	for i in bid.size():
		if owner[i] == h and spec[i] == 1:
			return true
	var j := _pfind(h)
	return j >= 0 and p_spec[j] == 1

## Price of a home kind: materials + labour (a crew of MAX_BUILDERS for the build's days at the going Building wage,
## in meals at food's base value), plus MARGIN_PCT.
static func price_for(c, kind: String) -> int:
	if not Defs.has_kind(kind):
		return 0
	return _price(c, DC.cost_vp(kind), int(Defs.bdef(kind).get("build", 0)))

## Price of the home `bd` (the host's cit_building): a brick townhouse or bigger at its own level's materials and work.
static func price_at(c, bd: Dictionary) -> int:
	var kind := str(bd.get("kind", ""))
	var lv := int(bd.get("lv", 0))
	if lv <= Levels.base_level(kind) or not Levels.valid_level(kind, lv):
		return price_for(c, kind)
	return _price(c, DC.goods_vp(Levels.cost(kind, lv)), Levels.work(kind, lv))

static func _price(c, goods: int, build: int) -> int:
	var days: int = maxi(1, (build + Defs.DAY_TICKS - 1) / Defs.DAY_TICKS)
	var wage: int = DC.CREW_PAY_DEFAULT
	if c != null and c.jobs != null and c.jobs.going.size() > DC.SK_BUILD:
		wage = int(c.jobs.going[DC.SK_BUILD])
	var meal_vp: int = int(DC.BASE_VP[Defs.Res.FOOD]) / maxi(1, int(Defs.MEAL_VALUE[Defs.Res.FOOD]))
	var labour: int = days * wage * meal_vp * DC.MAX_BUILDERS
	return (goods + labour) * (100 + MARGIN_PCT) / 100

# === Writes for tests and the H3 UI ================================================================================

## Make bid (owned by h, not its home) a spare on the registry. False when refused (with no change).
func claim_spare(c, h: int, b: int, m: int) -> bool:
	if h <= 0 or not c.hh.is_alive(h) or _find(b) >= 0 or spares_of(h) >= MAX_SPARE or c.hh.home[h] == b:
		return false
	var bd: Dictionary = c.host.cit_building(b)
	if bd.is_empty() or int(bd.get("own", 0)) != h or not bool(bd.get("done", false)):
		return false
	var kind: String = str(bd.get("kind", ""))
	if not DC.is_home(kind) or _homed_by(c, b) != 0:
		return false
	_add(b, h, int(bd.get("beds", 0)), price_at(c, bd), 0, m, int(c.host.cit_day()))
	return true

## The owner changes a listing. A tenanted house stays let (a paying tenant cannot be evicted): only SALE (to the
## tenant) or RENT are accepted then.
func set_listing(_c, b: int, m: int) -> bool:
	var i := _find(b)
	if i < 0 or m < Mode.NONE or m > Mode.RENT:
		return false
	if tenant[i] != 0 and m == Mode.NONE:
		return false
	mode[i] = m
	return true

## Invariant check (tests): "" when every rule holds, else what broke.
func check(c) -> String:
	var hh = c.hh
	for i in bid.size():
		if i > 0 and bid[i] <= bid[i - 1]:
			return "registry out of order at %d" % bid[i]
		var bd: Dictionary = c.host.cit_building(bid[i])
		if bd.is_empty():
			return "house %d is gone but listed" % bid[i]
		if int(bd.get("own", 0)) != owner[i]:
			return "house %d: host owner %d, registry %d" % [bid[i], int(bd.get("own", 0)), owner[i]]
		if hh.home[owner[i]] == bid[i]:
			return "house %d is its owner's home and a spare" % bid[i]
		if tenant[i] != 0:
			if tenant[i] == owner[i]:
				return "house %d: owner is its tenant" % bid[i]
			if hh.home[tenant[i]] != bid[i]:
				return "house %d: tenant %d lives elsewhere" % [bid[i], tenant[i]]
			for k in range(i + 1, bid.size()):
				if tenant[k] == tenant[i]:
					return "family %d rents two houses" % tenant[i]
	var seen := {}
	for h in hh.ids():
		var b: int = hh.home[h]
		if b == 0:
			continue
		if seen.has(b):
			return "house %d is home to families %d and %d" % [b, seen[b], h]
		seen[b] = h
		if spares_of(h) > MAX_SPARE:
			return "family %d holds %d spares" % [h, spares_of(h)]
	return ""

# === Review (once per household review, from choices.review when jobs are on) ======================================

## Returns 1 when h's home changed (the caller snapshots again), else 0.
func review(c, ch, h: int, _tick: int) -> int:
	var day: int = int(c.host.cit_day())
	_validate(c, day)
	var moved := _plans(c, ch, h, day)
	_settle_rent(c, ch, h, day)
	_owner_listings(c, ch, h)
	if c.hh.plan_state[h] == DC.Plan.NONE:
		moved = maxi(moved, _seek(c, ch, h, day))
	return moved

## choices._start (jobs on): a home plan starts. Recorded only when the family had a home (its old home must be
## kept: the citizens facade makes it public when the new home is done).
func plan_started(h: int, old_home: int, is_spec: bool) -> void:
	if old_home <= 0:
		return
	var j := _pfind(h)
	if j < 0:
		j = p_hid.bsearch(h)
		p_hid.insert(j, h)
		p_old.insert(j, 0)
		p_spec.insert(j, 0)
	p_old[j] = old_home
	p_spec[j] = 1 if is_spec else 0

## Lane estate-fix: heir takes over the home family hid was building, and has a home itself. Meant to sell, or not better than
## that home: it is built to sell or let. False = the heir holds all the spare houses it may.
func plan_over(hid: int, heir: int, home: int, better: bool) -> bool:
	var j := _pfind(hid)
	var sell: bool = (j >= 0 and p_spec[j] == 1) or not better
	if sell and spares_of(heir) >= MAX_SPARE:
		return false
	plan_started(heir, home, sell)
	return true

## Hook 2 (citizens.on_building_done, jobs on, home kinds): true when house `b` just finished by family `h` is a
## housebuilder's house; it goes on the registry (listed at the family's next review) and the caller then skips the
## home switch, so the family keeps its old home. False = not a spec build, or the family is at MAX_SPARE (the
## caller does its usual switch; _plans then sorts it out as today).
func on_home_done(c, h: int, b: int) -> bool:
	var j := _pfind(h)
	if j < 0 or p_spec[j] != 1 or b <= 0 or _find(b) >= 0 or spares_of(h) >= MAX_SPARE:
		return false
	var bd: Dictionary = c.host.cit_building(b)
	if bd.is_empty() or int(bd.get("own", 0)) != h or not DC.is_home(str(bd.get("kind", ""))):
		return false
	_premove(j)
	var day: int = int(c.host.cit_day())
	_add(b, h, int(bd.get("beds", 0)), price_at(c, bd), 1, Mode.NONE, day)
	n_spec += 1
	c.note(h, "built a house to sell or let")
	c.log_line("Family %d built a house to sell or let" % c.hh.crest[h])
	return true

# --- Internals ----------------------------------------------------------------------------------------------------

func _pfind(h: int) -> int:
	var j: int = p_hid.bsearch(h)
	return j if j < p_hid.size() and p_hid[j] == h else -1

func _premove(j: int) -> void:
	p_hid.remove_at(j)
	p_old.remove_at(j)
	p_spec.remove_at(j)

func _add(b: int, h: int, nb: int, pr: int, sp: int, m: int, day: int) -> void:
	var i: int = bid.bsearch(b)
	bid.insert(i, b)
	owner.insert(i, h)
	tenant.insert(i, 0)
	mode.insert(i, m)
	price.insert(i, pr)
	rent.insert(i, maxi(1, pr / RENT_DIV))
	beds.insert(i, nb)
	paid.insert(i, day)
	missed.insert(i, 0)
	notice.insert(i, 0)
	spec.insert(i, sp)

## Lane level-nums: spare house b is at a new level: its beds and price follow. A tenant keeps the rent it agreed to;
## the next one pays the new rent (_owner_listings).
func on_level(c, b: int) -> void:
	var i := _find(b)
	if i < 0:
		return
	var bd: Dictionary = c.host.cit_building(b)
	if bd.is_empty():
		return
	beds[i] = int(bd.get("beds", 0))
	price[i] = price_at(c, bd)
	if tenant[i] == 0:
		rent[i] = maxi(1, price[i] / RENT_DIV)

## Once after loading a save from before `lv_price`: its grown spare houses still had their kind's first price.
func fix_old_prices(c) -> void:
	if lv_price:
		return
	lv_price = true
	for i in bid.size():
		var bd: Dictionary = c.host.cit_building(bid[i])
		if not bd.is_empty() and (int(bd.get("beds", 0)) != beds[i] or int(bd.get("lv", 0)) > Levels.base_level(str(bd.get("kind", "")))):
			on_level(c, bid[i])

func _remove(i: int) -> void:
	bid.remove_at(i)
	owner.remove_at(i)
	tenant.remove_at(i)
	mode.remove_at(i)
	price.remove_at(i)
	rent.remove_at(i)
	beds.remove_at(i)
	paid.remove_at(i)
	missed.remove_at(i)
	notice.remove_at(i)
	spec.remove_at(i)

## The household whose home is b (0 = none), ascending hid.
func _homed_by(c, b: int) -> int:
	for h in c.hh.ids():
		if c.hh.home[h] == b:
			return h
	return 0

func _set_home(c, h: int, b: int) -> void:
	c.hh.home[h] = b
	for aid in c.hh.members[h]:
		c.host.cit_set_home(aid, b)

## Drop records whose owner left, house is gone or changed hands outside housing; clear tenants who left.
func _validate(c, day: int) -> void:
	var hh = c.hh
	var i := bid.size() - 1
	while i >= 0:
		var bd: Dictionary = c.host.cit_building(bid[i])
		var own: int = int(bd.get("own", 0)) if not bd.is_empty() else 0
		if not bd.is_empty() and own == 0 and hh.is_alive(owner[i]) and hh.home[owner[i]] != bid[i]:
			# the facade makes a family's old home public when its new home is done (citizens.on_building_done):
			# a let house's tenant just moved into its own home; the landlord keeps the house (Hooks: v021-H1.md)
			c._set_owner(bid[i], owner[i])
			own = owner[i]
		var ok: bool = not bd.is_empty() and own == owner[i] and hh.is_alive(owner[i]) and hh.home[owner[i]] != bid[i]
		var t: int = tenant[i]
		if t != 0 and (not hh.is_alive(t) or hh.home[t] != bid[i]):
			tenant[i] = 0
			missed[i] = 0
			notice[i] = 0
			t = 0
		if not ok:
			if t != 0 and bd.is_empty():
				_set_home(c, t, 0)
				c.log_line("Family %d lost the house they rented" % hh.crest[t])
			_remove(i)
		elif t == 0 and paid[i] < day:
			paid[i] = day
		i -= 1
	var j := p_hid.size() - 1
	while j >= 0:
		if not hh.is_alive(p_hid[j]):
			_premove(j)
		j -= 1

## A home plan h started is over: the new home is done (keep the old one / the spec house), or it was dropped.
func _plans(c, ch, h: int, day: int) -> int:
	var j := _pfind(h)
	if j < 0 or c.hh.plan_state[h] != DC.Plan.NONE:
		return 0
	var hh = c.hh
	var old: int = p_old[j]
	var sp: int = p_spec[j]
	_premove(j)
	var now: int = hh.home[h]
	if now == old or now == 0:
		return 0                      # dropped (or lost): nothing was finished
	var nbd: Dictionary = c.host.cit_building(now)
	if nbd.is_empty() or not DC.is_home(str(nbd.get("kind", ""))):
		return 0
	var obd: Dictionary = c.host.cit_building(old)
	var oi := _find(old)
	if sp == 1:
		# a housebuilder's house: the family stays in its old home; the new house goes on the market
		if obd.is_empty():
			return 0
		if int(obd.get("own", 0)) == 0:
			c._set_owner(old, h)
		if int(c.host.cit_building(old).get("own", 0)) != h:
			return 0
		_set_home(c, h, old)
		if spares_of(h) < MAX_SPARE:
			_add(now, h, int(nbd.get("beds", 0)), price_at(c, nbd), 1, Mode.NONE, day)
			var i := _find(now)
			mode[i] = _pick_mode(ch, h, price[i])
			n_spec += 1
			c.note(h, "built a house to %s" % ("let" if mode[i] == Mode.RENT else "sell"))
			c.log_line("Family %d built a house to %s" % [hh.crest[h], "let" if mode[i] == Mode.RENT else "sell"])
		else:
			c._set_owner(now, 0)
		return 1
	if oi >= 0 and tenant[oi] == h:
		# it rented its old home: the landlord keeps the house (the facade just made it public)
		tenant[oi] = 0
		missed[oi] = 0
		notice[oi] = 0
		paid[oi] = day
		if not obd.is_empty() and int(obd.get("own", 0)) != owner[oi]:
			c._set_owner(old, owner[oi])
		c.log_line("Family %d moved out of the house they rented into their own" % hh.crest[h])
		return 1
	# it owned its old home: kept as a spare when it holds fewer than MAX_SPARE and nobody else lives there
	if not obd.is_empty() and int(obd.get("own", 0)) == 0 and oi < 0 and spares_of(h) < MAX_SPARE \
			and _homed_by(c, old) == 0 and bool(obd.get("done", false)):
		c._set_owner(old, h)
		var kind: String = str(obd.get("kind", ""))
		_add(old, h, int(obd.get("beds", 0)), price_at(c, obd), 0, Mode.NONE, day)
		var k := _find(old)
		mode[k] = _pick_mode(ch, h, price[k])
		c.note(h, "keeps its old %s to %s" % [kind, "let" if mode[k] == Mode.RENT else "sell"])
	return 1

## Goods h can pay with, in pay order: food (keeping FOOD_DAYS_FULL days of meals), then every other good ascending.
## Returns [r, units] pairs; their total value is left in _pay_total.
var _pay_total := 0
func _payable(c, ch, h: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var total := 0
	var keep_left: int = int(ch.need_2d) if ch != null and ch.hid == h else 0
	for r in Defs.FOOD_EAT_ORDER:
		var held: int = c.hh.claim(h, r)
		var mv: int = maxi(1, int(Defs.MEAL_VALUE[r]))
		var keep: int = mini(held, (keep_left + mv - 1) / mv)
		keep_left = maxi(0, keep_left - keep * mv)
		var n: int = held - keep
		if n > 0 and int(DC.BASE_VP[r]) > 0:
			out.append(r)
			out.append(n)
			total += n * int(DC.BASE_VP[r])
	for r in RES:
		if Defs.FOOD_EAT_ORDER.has(r) or int(DC.BASE_VP[r]) <= 0:
			continue
		var n2: int = c.hh.claim(h, r)
		if n2 > 0:
			out.append(r)
			out.append(n2)
			total += n2 * int(DC.BASE_VP[r])
	_pay_total = total
	return out

func _wealth(c, ch, h: int) -> int:
	_payable(c, ch, h)
	return _pay_total

## Pay vp from h to `to` in goods (claims move; stock unchanged). All or nothing. True when paid.
func _pay(c, ch, h: int, to: int, vp: int) -> bool:
	var goods := _payable(c, ch, h)
	if _pay_total < vp:
		return false
	var left := vp
	var k := 0
	while k < goods.size() and left > 0:
		var r: int = goods[k]
		var u: int = int(DC.BASE_VP[r])
		var n: int = mini(goods[k + 1], (left + u - 1) / u)
		var got: int = c.transfer(h, to, r, n)
		left -= got * u
		k += 2
	return true

## The owner's listing: a family holding the house's price in goods can wait for rent (it pays more after
## RENT_DIV days); a poorer one sells.
func _pick_mode(ch, h: int, pr: int) -> int:
	if ch == null or ch.hid != h or ch._c == null:
		return Mode.SALE
	return Mode.RENT if _wealth(ch._c, ch, h) >= pr else Mode.SALE

func _owner_listings(c, ch, h: int) -> void:
	var w := -1
	for i in bid.size():
		if owner[i] != h:
			continue
		if tenant[i] == 0:
			rent[i] = maxi(1, price[i] / RENT_DIV)   # level-nums: an empty house that grew is let at its new rent
		if mode[i] == Mode.NONE:
			mode[i] = _pick_mode(ch, h, price[i])
		elif tenant[i] != 0 and mode[i] == Mode.RENT:
			# an owner short of goods offers its let house to the tenant (plan §4: the renter may buy it)
			if w < 0:
				w = _wealth(c, ch, h)
			if w * 4 < price[i]:
				mode[i] = Mode.SALE

## The tenant pays each day's rent; MISS_NOTICE missed days bring a day's notice, then it leaves.
func _settle_rent(c, ch, h: int, day: int) -> void:
	var b := rented_by(h)
	if b == 0:
		return
	var i := _find(b)
	var hh = c.hh
	var days: int = mini(day - paid[i], MAX_SETTLE_DAYS)
	paid[i] = day
	for _d in days:
		if _pay(c, ch, h, owner[i], rent[i]):
			missed[i] = 0
			notice[i] = 0
		else:
			missed[i] += 1
	if missed[i] < MISS_NOTICE:
		return
	if notice[i] == 0:
		notice[i] = day
		c.note(h, "missed %d days' rent: a day's notice" % missed[i])
		c.host.cit_news("Family %d missed the rent on Family %d's house: a day's notice" % [hh.crest[h], hh.crest[owner[i]]])
	elif day > notice[i]:
		tenant[i] = 0
		missed[i] = 0
		notice[i] = 0
		_set_home(c, h, 0)
		n_evicted += 1
		c.note(h, "could not pay the rent and left the house")
		c.host.cit_news("Family %d could not pay the rent and left Family %d's house" % [hh.crest[h], hh.crest[owner[i]]])
		c.log_line("Family %d left the house they rented (rent unpaid)" % hh.crest[h])

## A family short of room buys (it holds the price, and not the goods to build its own) or rents (it holds a few
## days' rent); a renter may buy the house it rents when the landlord lists it for sale.
func _seek(c, ch, h: int, day: int) -> int:
	if ch == null or ch.hid != h:
		return 0
	var w := _wealth(c, ch, h)
	var cur: int = ch.home_bid
	var rb := rented_by(h)
	var ri := _find(rb) if rb != 0 else -1
	if ri >= 0 and mode[ri] == Mode.SALE and w >= price[ri]:
		return _buy(c, ch, h, ri, day)
	if cur != 0 and ch.beds >= ch.want:
		return 0
	# rich families with the goods for their own bigger home build it (cheaper than a margin)
	for kind in DC.HOME_KINDS:
		if int(Defs.bdef(kind).get("beds", 0)) > ch.beds and ch._unlocked(kind) and ch._holds_cost(kind):
			return 0
	var best := -1
	for i in bid.size():
		if mode[i] != Mode.SALE or tenant[i] != 0 or owner[i] == h or beds[i] <= ch.beds or price[i] > w:
			continue
		if best < 0 or price[i] < price[best]:
			best = i
	if best >= 0:
		return _buy(c, ch, h, best, day)
	if rb != 0:
		return 0
	for i in bid.size():
		if mode[i] != Mode.RENT or tenant[i] != 0 or owner[i] == h or beds[i] <= ch.beds:
			continue
		if rent[i] * RENT_DAYS_MIN > w:
			continue
		if best < 0 or rent[i] < rent[best]:
			best = i
	if best < 0:
		return 0
	return _let(c, ch, h, best, day)

## h moves into the let house at index i and pays the first day's rent at once.
func _let(c, ch, h: int, i: int, day: int) -> int:
	var hh = c.hh
	_leave_home(c, ch, h, day)
	tenant[i] = h
	paid[i] = day - 1
	missed[i] = 0
	notice[i] = 0
	_set_home(c, h, bid[i])
	n_let += 1
	c.note(h, "rents Family %d's house (%d a day)" % [hh.crest[owner[i]], rent[i]])
	c.log_line("Family %d rents a house from Family %d" % [hh.crest[h], hh.crest[owner[i]]])
	_settle_rent(c, ch, h, day)
	return 1

func _buy(c, ch, h: int, i: int, day: int) -> int:
	var hh = c.hh
	var b: int = bid[i]
	var o: int = owner[i]
	if not _pay(c, ch, h, o, price[i]):
		return 0
	var was_tenant: bool = tenant[i] == h
	_remove(i)
	if not was_tenant:
		_leave_home(c, ch, h, day)
	c._set_owner(b, h)
	_set_home(c, h, b)
	n_sold += 1
	c.note(h, "bought Family %d's house" % hh.crest[o])
	c.log_line("Family %d bought a house from Family %d" % [hh.crest[h], hh.crest[o]])
	return 1

## h leaves its current home for another: a rented one goes back on the market, an owned one becomes a spare (or a
## public home when it already holds MAX_SPARE).
func _leave_home(c, ch, h: int, day: int) -> void:
	var old: int = c.hh.home[h]
	if old == 0:
		return
	var oi := _find(old)
	if oi >= 0 and tenant[oi] == h:
		tenant[oi] = 0
		missed[oi] = 0
		notice[oi] = 0
		paid[oi] = day
		return
	var obd: Dictionary = c.host.cit_building(old)
	if obd.is_empty() or int(obd.get("own", 0)) != h:
		return
	c.hh.home[h] = 0                  # (so the claim below sees no home)
	if spares_of(h) < MAX_SPARE and oi < 0:
		var kind: String = str(obd.get("kind", ""))
		_add(old, h, int(obd.get("beds", 0)), price_at(c, obd), 0, Mode.NONE, day)
		var k := _find(old)
		mode[k] = _pick_mode(ch, h, price[k])
	else:
		c._set_owner(old, 0)
		c.log_line("Family %d's old home becomes a public home" % c.hh.crest[h])

## Lane births (weddings.gd): households keep and gone are one now, they live in `stay` and left `left` (0 = none).
## What gone let or had for sale is keep's; a house they rented and left is empty; the house they live in, or left to
## the public, is no spare of theirs. A record whose house changed hands since the charter goes.
func on_wedding(c, keep: int, gone: int, stay: int, left: int) -> void:
	var j := _pfind(gone)
	if j >= 0:
		_premove(j)
	for i in range(bid.size() - 1, -1, -1):
		if owner[i] == gone:
			owner[i] = keep
		if tenant[i] == keep or tenant[i] == gone:
			tenant[i] = keep if bid[i] == stay else 0
			missed[i] = 0
			notice[i] = 0
			paid[i] = int(c.host.cit_day())
		if owner[i] == keep and (bid[i] == stay or bid[i] == left or int(c.host.cit_building(bid[i]).get("own", 0)) != keep):
			_remove(i)
	for want_empty: bool in [true, false]:       # over the most a family may hold: empty ones first, to the public
		for i in range(bid.size() - 1, -1, -1):
			if owner[i] == keep and (tenant[i] == 0 or not want_empty) and spares_of(keep) > MAX_SPARE:
				if tenant[i] == 0:
					c._set_owner(bid[i], 0)
				_remove(i)

## Lane estate-fix: family hid is no more (no wedding: on_wedding does those), and its number may go to newcomers today.
## What it let is its heir's, tenant, price and
## all (with no heir, or one that holds enough spares, it is off the list); a house it rented is empty, and its home plan
## is forgotten.
func on_family_end(c, hid: int, heir: int) -> void:
	var j := _pfind(hid)
	if j >= 0:
		_premove(j)
	for i in range(bid.size() - 1, -1, -1):
		if tenant[i] == hid:
			tenant[i] = 0
			missed[i] = 0
			notice[i] = 0
		if owner[i] == hid:
			if heir > 0 and spares_of(heir) < MAX_SPARE and c.hh.home[heir] != bid[i] \
					and int(c.host.cit_building(bid[i]).get("own", 0)) == heir:
				owner[i] = heir
			else:
				_remove(i)

# === Save / canonical ===============================================================================================

func to_save() -> Dictionary:
	return {"bid": Array(bid), "owner": Array(owner), "tenant": Array(tenant), "mode": Array(mode),
		"price": Array(price), "rent": Array(rent), "beds": Array(beds), "paid": Array(paid), "missed": Array(missed),
		"notice": Array(notice), "spec": Array(spec), "p_hid": Array(p_hid), "p_old": Array(p_old),
		"p_spec": Array(p_spec), "n": [n_sold, n_let, n_evicted, n_spec], "lv_price": 1}   # missing = an older save, see fix_old_prices

func from_save(d: Dictionary) -> void:
	lv_price = int(d.get("lv_price", 0)) == 1
	bid = _i32(d.get("bid", []))
	owner = _i32(d.get("owner", []))
	tenant = _i32(d.get("tenant", []))
	mode = _i32(d.get("mode", []))
	price = _i32(d.get("price", []))
	rent = _i32(d.get("rent", []))
	beds = _i32(d.get("beds", []))
	paid = _i32(d.get("paid", []))
	missed = _i32(d.get("missed", []))
	notice = _i32(d.get("notice", []))
	spec = _u8(d.get("spec", []))
	p_hid = _i32(d.get("p_hid", []))
	p_old = _i32(d.get("p_old", []))
	p_spec = _u8(d.get("p_spec", []))
	var n: Array = d.get("n", [0, 0, 0, 0])
	n_sold = int(n[0]) if n.size() > 0 else 0
	n_let = int(n[1]) if n.size() > 1 else 0
	n_evicted = int(n[2]) if n.size() > 2 else 0
	n_spec = int(n[3]) if n.size() > 3 else 0

static func _i32(a) -> PackedInt32Array:
	var out := PackedInt32Array()
	if a is Array:
		for x in a:
			out.append(int(x))
	return out

static func _u8(a) -> PackedByteArray:
	var out := PackedByteArray()
	if a is Array:
		for x in a:
			out.append(int(x))
	return out

func canonical() -> Array:
	var out: Array = ["housing", n_sold, n_let, n_evicted, n_spec]
	for i in bid.size():
		out.append_array([bid[i], owner[i], tenant[i], mode[i], price[i], rent[i], beds[i], paid[i], missed[i],
			notice[i], spec[i]])
	out.append("plans")
	for j in p_hid.size():
		out.append_array([p_hid[j], p_old[j], p_spec[j]])
	return out
