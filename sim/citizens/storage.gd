## v0.2.2 personal storage (lane v022-storage): families build storage for their own goods and rent spare room out;
## a family short of room rents the cheapest space in reach (storage-plan.md defaults 1-6).
##
## The registry holds every family-owned store (a finished storage / warehouse a family owns) and every public store
## Owen lists "For rent", plus the leases on them. A family's goods are its claims (households.claims): its home pantry
## (DC.PANTRY) holds the first of them, its own stores the next (ascending store id), its leased space the next; the
## rest sit in the public stockpile, still its own. Space is an accounting of those claims: stock never moves here.
## Owned by households.gd (hh.stores; null while jobs are off and until first used), so its save key and canonical row
## exist only when it is non-empty: jobs off stays byte-identical (no key, no row).
##
## Rules: integers only; no RNG at all; every scan runs in ascending store id / household id (never Dictionary order).
## Rent moves claims only (citizens.transfer: stock unchanged), in goods (food first, keeping two days of meals). Rates
## are milli-value-points per unit-day. Runs only inside a household review (choices.review -> review below) and a
## day's pricing pass, never per tick. After the charter every good is the town's: leases end (on_charter).
extends RefCounted

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Housing = preload("res://sim/citizens/housing.gd")
const Levels = preload("res://sim/levels.gd")

const RES := DC.RES
const KIND := "storage"       # what a family builds for its own goods
const RENT_DIV := 30          # default rent: the build price spread over its room and 30 days
const MILLI := 1000           # rates are milli-vp per unit-day
const LIST_MIN := 20          # an owner lists a store once this much room is free ...
const UNLIST_UNDER := 10      # ... and takes the listing down under this
const RENT_MIN := 20          # a family rents once this many of its goods sit outside its own room
const RENT_STEP := 10         # leases are taken (and given back) in steps of 10 units
const RELEASE_SLACK := 30     # a lease shrinks once this much of it stands unused
const BUILD_MIN := 150        # a family builds its own store once this many goods sit outside its room
const REACH := 40             # tiles from home a family will carry goods to rented space
const MAX_LEASES := 3         # leases one family holds at most
const MISS_NOTICE := 2        # missed rent days before a day's notice
const RENT_DAYS_MIN := 3      # a family takes a lease only holding this many days' rent
const MAX_SETTLE_DAYS := 30   # rent days settled in one review at most (a long gap forgives the rest)
const HOT_PCT := 80           # a store this full raises its rent STEP_PCT a day ...
const IDLE_DAYS := 3          # ... one listed with no renter this many days cuts it STEP_PCT
const STEP_PCT := 10
const MAX_MULT := 3           # rent stays between half and 3x its default
const NEAR_EXTRA := 16        # haulers: an own / rented store up to 16 tiles further than the nearest still wins

# Stores, ascending bid.
var bid := PackedInt32Array()
var owner := PackedInt32Array()    # household id; 0 = public (listed by Owen; rent goes to the public stockpile)
var cap := PackedInt32Array()      # goods it holds at its own level (level-nums: on_level keeps it right)
var mode := PackedInt32Array()     # 1 = listed for rent
var rate := PackedInt32Array()     # milli-vp per unit-day now
var base := PackedInt32Array()     # its default rate
var idle := PackedInt32Array()     # days listed in a row with no renter
var sx := PackedInt32Array()
var sy := PackedInt32Array()
var day := 0                       # last game day the pricing pass ran
var lv_room := true                # cap follows the building's level; false only while an older save loads

# Leases, ascending (bid, hid).
var l_bid := PackedInt32Array()
var l_hid := PackedInt32Array()
var l_units := PackedInt32Array()
var l_paid := PackedInt32Array()   # last game day settled
var l_missed := PackedInt32Array() # rent days missed in a row
var l_notice := PackedInt32Array() # game day notice was given (0 = none)
var l_carry := PackedInt32Array()  # milli-vp owed short of one whole vp

var n_built := 0                   # family stores registered
var n_leases := 0                  # leases taken
var n_ended := 0                   # leases ended for unpaid rent
var paid_vp := 0                   # rent paid, all time

var _pref := {}                    # derived (never saved / hashed): household -> its own + leased store ids
var _pref_dirty := true

func is_empty() -> bool:
	return bid.is_empty() and l_bid.is_empty() and n_built == 0 and n_leases == 0 and n_ended == 0

# === Read API (UI / art) ===========================================================================================

## Stores on the registry, ascending.
func stores() -> PackedInt32Array:
	return bid

func _find(b: int) -> int:
	var i: int = bid.bsearch(b)
	return i if i < bid.size() and bid[i] == b else -1

func has_store(b: int) -> bool:
	return _find(b) >= 0

func owner_of(b: int) -> int:
	var i := _find(b)
	return owner[i] if i >= 0 else 0

func cap_of(b: int) -> int:
	var i := _find(b)
	return cap[i] if i >= 0 else 0

func listed(b: int) -> bool:
	var i := _find(b)
	return i >= 0 and mode[i] == 1

## Milli-vp per unit-day.
func rate_of(b: int) -> int:
	var i := _find(b)
	return rate[i] if i >= 0 else 0

## Units let out of store b.
func let_of(b: int) -> int:
	var n := 0
	for k in l_bid.size():
		if l_bid[k] == b:
			n += l_units[k]
	return n

## [[hid, units], ...] renting in store b, ascending hid.
func leases_of(b: int) -> Array:
	var out: Array = []
	for k in l_bid.size():
		if l_bid[k] == b:
			out.append([l_hid[k], l_units[k]])
	return out

## Units h rents, all stores.
func leased_by(h: int) -> int:
	var n := 0
	for k in l_bid.size():
		if l_hid[k] == h:
			n += l_units[k]
	return n

## Goods h holds (all its claims).
static func load_of(c, h: int) -> int:
	var hh = c.hh
	if h <= 0 or not hh.is_alive(h):
		return 0
	var cl: PackedInt64Array = hh.claims     # read straight off the ledger (one lookup, not RES dynamic calls)
	var o: int = h * RES
	var n := 0
	for r in RES:
		var v: int = cl[o + r]
		if v > 0:
			n += v
	return n

## Room h's home pantry gives (owned or rented home).
static func pantry_of(c, h: int) -> int:
	if h <= 0 or not c.hh.is_alive(h):
		return 0
	var b: int = c.hh.home[h]
	return int(DC.PANTRY.get(_kind(c, b), 0)) if b > 0 else 0

static func _kind(c, b: int) -> String:
	if b > 0 and b < c._bkind.size() and c._bkind[b] != "":
		return c._bkind[b]
	return str(c.host.cit_building_pos(b).get("kind", "")) if b > 0 else ""

## h's goods over its pantry.
static func excess_of(c, h: int) -> int:
	return maxi(0, load_of(c, h) - pantry_of(c, h))

## Owner h's goods in each of its stores, filled ascending: {bid: units}. `ex` = its goods over the pantry (-1 = work it out).
func owner_use(c, h: int, ex: int = -1) -> Dictionary:
	var out := {}
	var left: int = excess_of(c, h) if ex < 0 else ex
	for i in bid.size():
		if owner[i] != h or h <= 0:
			continue
		var u: int = mini(left, maxi(0, cap[i] - let_of(bid[i])))
		out[bid[i]] = u
		left -= u
	return out

## Units used in store b: let out plus its owner's own goods.
func used_of(c, b: int) -> int:
	var i := _find(b)
	if i < 0:
		return 0
	var u := let_of(b)
	if owner[i] > 0:
		u += int(owner_use(c, owner[i]).get(b, 0))
	return u

func free_of(c, b: int) -> int:
	var i := _find(b)
	return maxi(0, cap[i] - used_of(c, b)) if i >= 0 else 0

## Listed and with room to let.
func for_rent(c, b: int) -> bool:
	return listed(b) and free_of(c, b) >= RENT_STEP

## h's goods with no room: over its pantry, own stores and leased space (they sit in the public stockpile).
func outside_of(c, h: int) -> int:
	var ex := excess_of(c, h)
	if bid.is_empty() and l_bid.is_empty():
		return ex           # no own store, no lease: all of it sits outside (same as below, without the walk)
	var own := 0
	for u in owner_use(c, h, ex).values():
		own += int(u)
	return maxi(0, ex - own - leased_by(h))

## Rent of store b's lets a day, in whole vp (rounded down).
func day_rent_of(b: int) -> int:
	var i := _find(b)
	return let_of(b) * rate[i] / MILLI if i >= 0 else 0

## All leases' rent a day, whole vp.
func day_rent_total() -> int:
	var m := 0
	for k in l_bid.size():
		var i := _find(l_bid[k])
		if i >= 0:
			m += l_units[k] * rate[i]
	return m / MILLI

## Rent h pays a day, whole vp.
func day_rent_by(h: int) -> int:
	var m := 0
	for k in l_bid.size():
		if l_hid[k] == h:
			var i := _find(l_bid[k])
			if i >= 0:
				m += l_units[k] * rate[i]
	return m / MILLI

## A unit-day of a new store of KIND, milli-vp: the rent level at which renting beats building one.
static func build_rate(c) -> int:
	var st: int = maxi(1, int(Defs.bdef(KIND).get("store", 1)))
	return maxi(1, Housing.price_for(c, KIND) * MILLI / st / RENT_DIV)

## Stores h keeps goods in (own, then leased; ascending each): the haulers' first choice (colony._nearest_storage).
func pref_of(h: int) -> PackedInt32Array:
	if _pref_dirty:
		_pref.clear()
		for i in bid.size():
			if owner[i] > 0:
				_pref_add(owner[i], bid[i])
		for k in l_bid.size():
			_pref_add(l_hid[k], l_bid[k])
		_pref_dirty = false
	return _pref.get(h, PackedInt32Array())

func _pref_add(h: int, b: int) -> void:
	var l: PackedInt32Array = _pref.get(h, PackedInt32Array())
	if not l.has(b):
		l.append(b)
	_pref[h] = l

# === Owen's command (default 5) =====================================================================================

## Owen lists (on) / unlists a public store's spare room for rent; the rent goes to the public stockpile. Unlisting
## keeps the running leases. Returns a refusal ("" = done).
func list_public(c, b: int, on: bool) -> String:
	if not c.jobs_on:
		return "Storage is rented out once families work jobs."
	if c.chartered:
		return "The town has a charter: every good is the town's now, so there is no storage to rent out."
	var p: Dictionary = c.host.cit_building_pos(b)
	if p.is_empty():
		return "That building is gone."
	var kind: String = str(p.get("kind", ""))
	if not _is_store_kind(kind):
		return "Only a storage building can be rented out."
	if not bool(p.get("done", false)):
		return "Finish building it first."
	var own: int = c._bown[b] - 1 if b < c._bown.size() and c._bown[b] > 0 else 0
	if own > 0:
		return "Family %d owns that store: only its owner can rent it out." % int(c.hh.crest[own])
	var i := _find(b)
	if on:
		if i < 0:
			_add(c, b, 0, kind)
			i = _find(b)
		if mode[i] == 0:
			mode[i] = 1
			idle[i] = 0
			c.log_line("The town rents out spare room in its %s" % kind)
	elif i >= 0 and mode[i] == 1:
		mode[i] = 0
		if let_of(b) == 0:
			_remove(i)
		c.log_line("The town stops renting out its %s" % kind)
	return ""

static func _is_store_kind(kind: String) -> bool:
	return Defs.has_kind(kind) and int(Defs.bdef(kind).get("store", 0)) > 0 and not DC.is_home(kind)

# === Review =========================================================================================================

## One household review (jobs on, before the charter). Returns 0 (nothing here changes the review's snapshot).
func review(c, ch, h: int, tick: int) -> int:
	var d: int = int(c.host.cit_day())
	_daily(c, d)
	if ch == null or ch.hid != h:
		return 0
	_register(c, ch, h)
	if bid.is_empty() and l_bid.is_empty():
		return 0            # no store, no lease: settle / listing / rent would do nothing (saves the per-review cost)
	_settle(c, ch, h, d)
	_owner_listing(c, h)
	_rent(c, ch, h, d, tick)
	return 0

## choices._choose_project: KIND when h should build its own store now ("" = not now): enough goods with no room,
## fed, holding the cost, no cheaper rent in reach, and no other family building one.
func build_kind(c, ch, h: int, tick: int) -> String:
	if ch == null or ch.hid != h or c.hh.home[h] == 0:
		return ""
	if ch._failed(KIND, tick) or c.hh.get_sat(h, DC.Tier.FOOD) < DC.FOOD_FIRST_BP:
		return ""           # (cheap checks first; all of these are pure, so the order changes no answer)
	var out := outside_of(c, h)
	if out < BUILD_MIN or not ch._holds_cost(KIND):
		return ""
	var best := _cheapest(c, h, ch.home_pos)
	if best >= 0 and rate[best] <= build_rate(c) and free_of(c, bid[best]) >= out:
		return ""
	var hh = c.hh
	for g in hh.ids():
		if g != h and hh.plan_state[g] != DC.Plan.NONE and hh.plan_kind[g] == KIND:
			return ""
	return KIND

## Once a game day (the first review of the day): drop stores and leases that ended, then price by demand.
func _daily(c, d: int) -> void:
	if d <= day:
		return
	day = d
	var hh = c.hh
	var i := bid.size() - 1
	while i >= 0:
		var b: int = bid[i]
		var p: Dictionary = c.host.cit_building_pos(b)
		var own: int = c._bown[b] - 1 if b < c._bown.size() and c._bown[b] > 0 else 0
		var ok: bool = not p.is_empty() and bool(p.get("done", false)) and own == owner[i] \
				and (owner[i] == 0 or hh.is_alive(owner[i]))
		if not ok:
			_end_leases(c, b, "the store is gone")
			_remove(i)
		i -= 1
	var k := l_bid.size() - 1
	while k >= 0:
		if not hh.is_alive(l_hid[k]):
			_lremove(k)
		k -= 1
	for j in bid.size():
		if mode[j] != 1:
			idle[j] = 0
			continue
		var lt := let_of(bid[j])
		if used_of(c, bid[j]) * 100 >= cap[j] * HOT_PCT:
			rate[j] = mini(base[j] * MAX_MULT, rate[j] * (100 + STEP_PCT) / 100 + 1)
			idle[j] = 0
		elif lt == 0:
			idle[j] += 1
			if idle[j] >= IDLE_DAYS:
				rate[j] = maxi(maxi(1, base[j] / 2), rate[j] * (100 - STEP_PCT) / 100)
				idle[j] = 0
		else:
			idle[j] = 0

## A family's finished own store joins the registry (also covers old saves and the town-full family depots).
func _register(c, ch, h: int) -> void:
	for j in ch.own_ids.size():
		if ch.own_done[j] == 1 and _is_store_kind(ch.own_kind[j]) and _find(ch.own_ids[j]) < 0:
			_add(c, ch.own_ids[j], h, ch.own_kind[j])
			n_built += 1
			c.note(h, "keeps its goods in its own %s" % ch.own_kind[j])

func _owner_listing(c, h: int) -> void:
	for i in bid.size():
		if owner[i] != h:
			continue
		var f := free_of(c, bid[i])
		if mode[i] == 0 and f >= LIST_MIN:
			mode[i] = 1
			idle[i] = 0
			c.note(h, "rents out spare room in its %s" % _kind(c, bid[i]))
		elif mode[i] == 1 and f < UNLIST_UNDER:
			mode[i] = 0

## The renter pays each lease's day; MISS_NOTICE missed days bring a day's notice, then the lease ends and its goods
## go to the public stockpile (still the renter's).
func _settle(c, ch, h: int, d: int) -> void:
	var hh = c.hh
	var k := l_bid.size() - 1
	while k >= 0:
		if l_hid[k] != h:
			k -= 1
			continue
		var i := _find(l_bid[k])
		var days: int = mini(d - l_paid[k], MAX_SETTLE_DAYS)
		l_paid[k] = maxi(l_paid[k], d)
		for _d in days:
			var day_m: int = l_units[k] * rate[i]
			var due: int = (l_carry[k] + day_m) / MILLI
			if due <= 0 or _pay(c, ch, h, owner[i], due):
				l_carry[k] = l_carry[k] + day_m - due * MILLI
				paid_vp += due
				l_missed[k] = 0
				l_notice[k] = 0
			else:
				l_missed[k] += 1
		if l_missed[k] >= MISS_NOTICE:
			var who := _owner_words(c, owner[i])
			if l_notice[k] == 0:
				l_notice[k] = d
				c.note(h, "missed %d days' storage rent: a day's notice" % l_missed[k])
				c.host.cit_news("Family %d missed the rent on its space in %s store: a day's notice" % [hh.crest[h], who])
			elif d > l_notice[k]:
				_lremove(k)
				n_ended += 1
				c.note(h, "could not pay the storage rent: its goods went to the public stockpile")
				c.host.cit_news("Family %d could not pay the rent on %s store: its goods go to the public stockpile, still theirs" \
						% [hh.crest[h], who])
				c.log_line("Family %d lost its rented storage (rent unpaid)" % hh.crest[h])
		k -= 1

static func _owner_words(c, o: int) -> String:
	return "Family %d's" % int(c.hh.crest[o]) if o > 0 and c.hh.is_alive(o) else "the town's"

## Rent room for goods with none (or give back what stands unused).
func _rent(c, ch, h: int, d: int, tick: int) -> void:
	if c.hh.home[h] == 0:
		return
	var ex := excess_of(c, h)
	var own := 0
	for u in owner_use(c, h, ex).values():
		own += int(u)
	var leased := leased_by(h)
	var out := ex - own - leased
	if out <= -RELEASE_SLACK:
		_release(h, (-out) / RENT_STEP * RENT_STEP)
		return
	if out < RENT_MIN:
		return
	var nl := 0
	for k in l_hid.size():
		nl += int(l_hid[k] == h)
	var best := _cheapest(c, h, ch.home_pos)
	if best < 0:
		return
	var b: int = bid[best]
	var has := _lfind(b, h) >= 0
	if nl >= MAX_LEASES and not has:
		return
	# renting beats building at or under a new store's unit-day cost; over it, only a family that cannot build rents
	if rate[best] > build_rate(c) and ch._holds_cost(KIND) and not ch._failed(KIND, tick):
		return
	var units: int = mini(free_of(c, b) / RENT_STEP * RENT_STEP, (out + RENT_STEP - 1) / RENT_STEP * RENT_STEP)
	if units <= 0:
		return
	var day_m: int = units * rate[best]
	if _wealth(c, ch, h) * MILLI < RENT_DAYS_MIN * maxi(MILLI, day_m):
		return
	var first: int = day_m / MILLI
	if first > 0 and not _pay(c, ch, h, owner[best], first):
		return
	paid_vp += first
	var k := _lfind(b, h)
	if k < 0:
		k = _ladd(b, h, d)
		n_leases += 1
	l_units[k] += units
	l_carry[k] += day_m - first * MILLI
	l_paid[k] = d
	c.note(h, "rents room for %d goods in %s store" % [units, _owner_words(c, owner[best])])
	c.log_line("Family %d rents room for %d goods in %s store" % [c.hh.crest[h], units, _owner_words(c, owner[best])])

## The cheapest listed store in reach with room to let, not h's own (-1 = none). Ties: the lower store id.
func _cheapest(c, h: int, at: Vector2i) -> int:
	var best := -1
	for i in bid.size():
		if mode[i] != 1 or owner[i] == h:
			continue
		var dx: int = absi(sx[i] - at.x)
		dx = mini(dx, Defs.WORLD_W - dx)
		if dx + absi(sy[i] - at.y) > REACH:
			continue
		if best >= 0 and rate[i] >= rate[best]:
			continue
		if free_of(c, bid[i]) < RENT_STEP:
			continue
		best = i
	return best

## Give back n units of h's leases, highest store first.
func _release(h: int, n: int) -> void:
	var k := l_bid.size() - 1
	while k >= 0 and n > 0:
		if l_hid[k] == h:
			var g: int = mini(n, l_units[k])
			l_units[k] -= g
			n -= g
			if l_units[k] <= 0:
				_lremove(k)
		k -= 1
	_pref_dirty = true

func _end_leases(c, b: int, why: String) -> void:
	var k := l_bid.size() - 1
	while k >= 0:
		if l_bid[k] == b:
			if c.hh.is_alive(l_hid[k]):
				c.note(l_hid[k], "lost its rented storage (%s): its goods went to the public stockpile" % why)
			_lremove(k)
		k -= 1

## The charter: every good is the town's, so every lease ends (stores stay owned; nothing is listed).
func on_charter(c) -> void:
	if l_bid.is_empty() and not mode.has(1):
		return
	l_bid = PackedInt32Array()
	l_hid = PackedInt32Array()
	l_units = PackedInt32Array()
	l_paid = PackedInt32Array()
	l_missed = PackedInt32Array()
	l_notice = PackedInt32Array()
	l_carry = PackedInt32Array()
	mode.fill(0)
	_pref_dirty = true
	c.log_line("Storage leases end: under the charter every good is the town's")

# === Pay (housing.gd's goods payment) ================================================================================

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

## Pay vp from h to `to` (0 = the public stockpile) in goods. All or nothing. True when paid.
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
		left -= c.transfer(h, to, r, n) * u
		k += 2
	return true

# === Records ========================================================================================================

func _add(c, b: int, h: int, kind: String) -> void:
	var kst: int = maxi(1, int(Defs.bdef(kind).get("store", 1)))
	var r0: int = maxi(1, Housing.price_for(c, kind) * MILLI / kst / RENT_DIV)
	var st: int = room_at(c, b, kst)
	var p: Dictionary = c.host.cit_building_pos(b)
	var i: int = bid.bsearch(b)
	bid.insert(i, b)
	owner.insert(i, h)
	cap.insert(i, st)
	mode.insert(i, 0)
	rate.insert(i, r0)
	base.insert(i, r0)
	idle.insert(i, 0)
	sx.insert(i, int(p.get("x", 0)))
	sy.insert(i, int(p.get("y", 0)))
	_pref_dirty = true

## Goods building b holds at its own level (`other` when there is no such store).
static func room_at(c, b: int, other: int) -> int:
	var bd: Dictionary = c.host.cit_building(b)
	var kind: String = str(bd.get("kind", ""))
	return maxi(1, int(Levels.def_at(kind, Levels.lv(bd)).get("store", 1))) if _is_store_kind(kind) else other

## Lane level-nums: store b changed level. Its room to let becomes its own level's; the rent per unit stays, so no
## running lease gets dearer overnight (demand moves it from there, _daily). With less room than is let out (a level
## taken away) the highest family's lease shrinks first; its goods stay its own, in the public stockpile.
func on_level(c, b: int) -> void:
	var i := _find(b)
	if i < 0:
		return
	cap[i] = room_at(c, b, cap[i])
	var over: int = let_of(b) - cap[i]
	var k := l_bid.size() - 1
	while k >= 0 and over > 0:
		if l_bid[k] == b:
			var g: int = mini(over, l_units[k])
			l_units[k] -= g
			over -= g
			if c.hh.is_alive(l_hid[k]):
				c.note(l_hid[k], "lost room for %d goods in %s store: it got smaller" % [g, _owner_words(c, owner[i])])
			if l_units[k] <= 0:
				_lremove(k)
		k -= 1

## Once after loading a save from before `lv_room` (its upgraded stores still count their first room).
func fix_old_rooms(c) -> void:
	if lv_room:
		return
	lv_room = true
	for i in bid.size():
		on_level(c, bid[i])

func _remove(i: int) -> void:
	bid.remove_at(i)
	owner.remove_at(i)
	cap.remove_at(i)
	mode.remove_at(i)
	rate.remove_at(i)
	base.remove_at(i)
	idle.remove_at(i)
	sx.remove_at(i)
	sy.remove_at(i)
	_pref_dirty = true

func _lfind(b: int, h: int) -> int:
	for k in l_bid.size():
		if l_bid[k] == b and l_hid[k] == h:
			return k
	return -1

func _ladd(b: int, h: int, d: int) -> int:
	var k := 0
	while k < l_bid.size() and (l_bid[k] < b or (l_bid[k] == b and l_hid[k] < h)):
		k += 1
	l_bid.insert(k, b)
	l_hid.insert(k, h)
	l_units.insert(k, 0)
	l_paid.insert(k, d)
	l_missed.insert(k, 0)
	l_notice.insert(k, 0)
	l_carry.insert(k, 0)
	_pref_dirty = true
	return k

func _lremove(k: int) -> void:
	l_bid.remove_at(k)
	l_hid.remove_at(k)
	l_units.remove_at(k)
	l_paid.remove_at(k)
	l_missed.remove_at(k)
	l_notice.remove_at(k)
	l_carry.remove_at(k)
	_pref_dirty = true

# === Save / canonical ===============================================================================================

func to_save() -> Dictionary:
	return {"bid": Array(bid), "owner": Array(owner), "cap": Array(cap), "mode": Array(mode), "rate": Array(rate),
		"base": Array(base), "idle": Array(idle), "sx": Array(sx), "sy": Array(sy), "day": day,
		"l_bid": Array(l_bid), "l_hid": Array(l_hid), "l_units": Array(l_units), "l_paid": Array(l_paid),
		"l_missed": Array(l_missed), "l_notice": Array(l_notice), "l_carry": Array(l_carry),
		"n": [n_built, n_leases, n_ended, paid_vp], "lv_room": 1}   # level-nums: missing = an older save, see fix_old_rooms

func from_save(d: Dictionary) -> void:
	bid = Housing._i32(d.get("bid", []))
	owner = Housing._i32(d.get("owner", []))
	cap = Housing._i32(d.get("cap", []))
	mode = Housing._i32(d.get("mode", []))
	rate = Housing._i32(d.get("rate", []))
	base = Housing._i32(d.get("base", []))
	idle = Housing._i32(d.get("idle", []))
	sx = Housing._i32(d.get("sx", []))
	sy = Housing._i32(d.get("sy", []))
	day = int(d.get("day", 0))
	lv_room = int(d.get("lv_room", 0)) == 1
	l_bid = Housing._i32(d.get("l_bid", []))
	l_hid = Housing._i32(d.get("l_hid", []))
	l_units = Housing._i32(d.get("l_units", []))
	l_paid = Housing._i32(d.get("l_paid", []))
	l_missed = Housing._i32(d.get("l_missed", []))
	l_notice = Housing._i32(d.get("l_notice", []))
	l_carry = Housing._i32(d.get("l_carry", []))
	var n: Array = d.get("n", [0, 0, 0, 0])
	n_built = int(n[0]) if n.size() > 0 else 0
	n_leases = int(n[1]) if n.size() > 1 else 0
	n_ended = int(n[2]) if n.size() > 2 else 0
	paid_vp = int(n[3]) if n.size() > 3 else 0
	_pref_dirty = true

func canonical() -> Array:
	var out: Array = ["stores", n_built, n_leases, n_ended, paid_vp, day]
	for i in bid.size():
		out.append_array([bid[i], owner[i], cap[i], mode[i], rate[i], base[i], idle[i], sx[i], sy[i]])
	out.append("leases")
	for k in l_bid.size():
		out.append_array([l_bid[k], l_hid[k], l_units[k], l_paid[k], l_missed[k], l_notice[k], l_carry[k]])
	return out
