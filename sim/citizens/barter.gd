extends RefCounted
## Self-running citizens: the market day clearing (CITIZENS_CONTRACT.md section 5, plan 1.5). Pure (no host),
## integer only, sliced.
##
## begin() takes n participants (id 0 = the public stall, a participant like any household) with, per good, an offer,
## a want and the participant's own value (n * RES, row-major by participant). A participant never trades a good
## with itself: offer and want of the same good are netted first. Then:
##   prices (in begin): market_vp[r] = BASE_VP[r] * clamp(wanted * BP / offered, MARKET_MIN_BP, MARKET_MAX_BP) / BP
##     (offered 0 -> the max, wanted 0 -> the min).
##   budgets (in begin): what each would sell if every good cleared at min(offered, wanted), shared by offer,
##     valued at market_vp. A buyer spends at most its budget.
##   passes (MARKET_PASSES x RES steps, one good per step, Defs.Res order): the good's remaining supply meets the
##     remaining demand (want, capped by budget left / market_vp); q = min(supply, demand) units are shared out to
##     sellers by offer and to buyers by demand, largest remainder, ties to the lower participant index.
##   settle (at most RES steps): a participant whose |value in - value out| exceeds the largest market_vp of a good
##     it traded (the lowest such index first) hands back units: if it got too much, a unit of its dearest bought
##     good returns to the seller of that good that gave the most net value (ties lower index); if it gave too much,
##     a unit of its dearest sold good comes back from the buyer of it that received the most. Each move undoes one
##     unit, so per-good sums stay 0, caps hold, and it ends. SETTLE_PER_STEP moves a step; the last allowed step
##     finishes. Total steps <= MAX_STEPS (MARKET_RES * MARKET_PASSES + SETTLE_STEPS + 1).
## The participants' own values are kept for phase 3 (reservation prices); this clearing prices at market_vp only.

const Defs = preload("res://sim/defs.gd")
const DefsCit = preload("res://sim/citizens/defs_cit.gd")

const RES := DefsCit.RES
## CPU (cit0): a settle move costs O(n + RES) (cached per-participant max vp); 4 a step keeps a 60-household
## market day near 0.1 ms a step. Was 256 moves a step at O(n * RES) each (tens of ms in one tick at 60 households).
const SETTLE_PER_STEP := 4
const SETTLE_STEPS := 240           # settle steps before the last one, which finishes whatever is left
const MAX_STEPS := DefsCit.MARKET_RES * DefsCit.MARKET_PASSES + SETTLE_STEPS + 1
const KEY_SPAN := 1 << 20           # _share's sort key: remainder * KEY_SPAN + (KEY_SPAN - 1 - index)

var _day := 0
var _n := 0
var _busy := false
var _phase := 0                     # 0 = passes, 1 = settle
var _pass := 0
var _r := 0
var _steps := 0
var _ids := PackedInt32Array()
var _offer := PackedInt64Array()    # netted
var _want := PackedInt64Array()     # netted
var _value := PackedInt64Array()
var _d := PackedInt64Array()        # + received, - given
var _vp := PackedInt64Array()       # RES
var _tot_off := PackedInt64Array()  # RES (netted)
var _tot_want := PackedInt64Array() # RES
var _budget := PackedInt64Array()   # n
var _spent := PackedInt64Array()    # n
var _imb := PackedInt64Array()      # n: value in - value out
var _short: Array = []
var _news := ""
# scratch
var _w := PackedInt64Array()        # supply per participant (this good)
var _w2 := PackedInt64Array()       # demand per participant (this good)
var _out := PackedInt64Array()
var _rem := PackedInt64Array()
var _key := PackedInt64Array()      # n: largest-remainder order (native sort, no allocation)
var _mvp := PackedInt64Array()      # n: largest market_vp of a good the participant traded (cache for _violator)

func _init() -> void:
	_vp.resize(RES)
	_vp.fill(0)
	_tot_off.resize(RES)
	_tot_off.fill(0)
	_tot_want.resize(RES)
	_tot_want.fill(0)

func begin(day: int, ids: PackedInt32Array, offer: PackedInt64Array, want: PackedInt64Array,
		value: PackedInt64Array) -> void:
	_day = day
	_n = ids.size()
	_ids = ids.duplicate()
	var m := _n * RES
	_offer.resize(m)
	_want.resize(m)
	_value.resize(m)
	_d.resize(m)
	_d.fill(0)
	for k in m:
		var o: int = maxi(0, offer[k]) if k < offer.size() else 0
		var w: int = maxi(0, want[k]) if k < want.size() else 0
		_offer[k] = maxi(0, o - w)
		_want[k] = maxi(0, w - o)
		_value[k] = value[k] if k < value.size() else 0
	_budget.resize(_n)
	_budget.fill(0)
	_spent.resize(_n)
	_spent.fill(0)
	_imb.resize(_n)
	_imb.fill(0)
	_w.resize(_n)
	_w2.resize(_n)
	_out.resize(_n)
	_rem.resize(_n)
	_key.resize(_n)
	_mvp.resize(_n)
	_mvp.fill(0)
	# Prices.
	for r in RES:
		var o_t := 0
		var w_t := 0
		for i in _n:
			o_t += _offer[i * RES + r]
			w_t += _want[i * RES + r]
		_tot_off[r] = o_t
		_tot_want[r] = w_t
		var ratio := DefsCit.MARKET_MAX_BP
		if o_t > 0:
			ratio = clampi(w_t * DefsCit.BP / o_t, DefsCit.MARKET_MIN_BP, DefsCit.MARKET_MAX_BP)
		elif w_t == 0:
			ratio = DefsCit.MARKET_MIN_BP
		_vp[r] = int(DefsCit.BASE_VP[r]) * ratio / DefsCit.BP
	# Budgets: expected sales at min(offered, wanted), shared by offer.
	for i in _n:
		var b := 0
		for r in RES:
			var o: int = _offer[i * RES + r]
			if o > 0 and _tot_off[r] > 0:
				var q: int = mini(_tot_off[r], _tot_want[r])
				b += _vp[r] * (o * q / _tot_off[r])
		_budget[i] = b
	# Shortage list: wanted > offered, largest deficit first, ties to the lower good.
	_short = []
	for r in RES:
		if _tot_want[r] > _tot_off[r]:
			_short.append([r, int(_tot_want[r]), int(_tot_off[r])])
	_short.sort_custom(_short_before)
	# Lane fs-fix-econ #10: the news names the families' market. "Food short: wanted 124, offered 0" read as the town
	# having no food while the HUD showed 127: those 127 are the public store's, which never trades here.
	_news = ""
	if not _short.is_empty():
		var parts := PackedStringArray()
		for e in _short.slice(0, 2):
			var row: Array = e
			parts.append("%s short (families wanted %d, offered %d)" % [Defs.RES_NAMES[int(row[0])], int(row[1]), int(row[2])])
		_news = "Family market: %s." % "; ".join(parts)
	_phase = 0
	_pass = 0
	_r = 0
	_steps = 0
	_busy = _n > 0

func _short_before(a: Array, b: Array) -> bool:
	var da: int = int(a[1]) - int(a[2])
	var db: int = int(b[1]) - int(b[2])
	if da != db:
		return da > db
	return int(a[0]) < int(b[0])

## One good of one pass, or one settle slice. True when the day is cleared (and on every call after).
func step() -> bool:
	if not _busy:
		return true
	_steps += 1
	if _phase == 0:
		_clear_good(_r)
		_r += 1
		if _r >= DefsCit.MARKET_RES:     # v0.2.4 LV-B: the level goods are not market goods yet
			_r = 0
			_pass += 1
			if _pass >= DefsCit.MARKET_PASSES:
				_phase = 1
		return false
	var limit := SETTLE_PER_STEP
	if _steps >= MAX_STEPS:
		limit = -1
	if _settle(limit):
		_busy = false
		return true
	return false

func busy() -> bool:
	return _busy

func delta() -> PackedInt64Array:
	return _d.duplicate()

func market_vp() -> PackedInt64Array:
	return _vp.duplicate()

func shortage() -> Array:
	return _short.duplicate(true)

func news() -> String:
	return _news

func steps_taken() -> int:
	return _steps

# --- Clearing -------------------------------------------------------------------------------------------------------

func _clear_good(r: int) -> void:
	var vp: int = _vp[r]
	if vp <= 0:
		return
	var sup := 0
	var dem := 0
	for i in _n:
		var k := i * RES + r
		var s := 0
		if _offer[k] > 0:
			s = _offer[k] + _d[k]          # offer minus what it already gave (_d <= 0 for a seller)
		_w[i] = s
		sup += s
		var w := 0
		if _want[k] > 0:
			w = mini(_want[k] - _d[k], maxi(0, _budget[i] - _spent[i]) / vp)
		_w2[i] = w
		dem += w
	var q := mini(sup, dem)
	if q <= 0:
		return
	_share(_w, sup, q)
	for i in _n:
		var g: int = _out[i]
		if g > 0:
			_d[i * RES + r] -= g
			_imb[i] -= g * vp
			if vp > _mvp[i]:
				_mvp[i] = vp     # passes only move a trader further from 0 (offer and want are netted)
	_share(_w2, dem, q)
	for i in _n:
		var t: int = _out[i]
		if t > 0:
			_d[i * RES + r] += t
			_spent[i] += t * vp
			_imb[i] += t * vp
			if vp > _mvp[i]:
				_mvp[i] = vp

## Shares q (<= total) over the weights wt (one of the scratch arrays, read only) into _out by largest
## remainder, ties to the lower index. Each share is <= its weight.
## CPU (cit0): the leftover units go by one native sort of (remainder, lower index) keys instead of a rescan per
## unit (O(n^2), ~1 ms at 60 households); same order: largest remainder first, ties to the lower index, rem > 0 only.
func _share(wt: PackedInt64Array, total: int, q: int) -> void:
	var given := 0
	for i in _n:
		var num: int = q * wt[i]
		_out[i] = num / total
		var rem: int = num % total
		_rem[i] = rem
		_key[i] = rem * KEY_SPAN + (KEY_SPAN - 1 - i) if rem > 0 else -1
		given += _out[i]
	var left := q - given
	if left <= 0:
		return
	_key.sort()
	var j := _n - 1
	while left > 0 and j >= 0 and _key[j] >= 0:
		var i: int = KEY_SPAN - 1 - (_key[j] % KEY_SPAN)
		_out[i] += 1
		left -= 1
		j -= 1

## Undoes single units until every participant is within one unit of balance. limit < 0 = no limit.
## True when settled.
func _settle(limit: int) -> bool:
	var moves := 0
	while limit < 0 or moves < limit:
		var v := _violator()
		if v < 0:
			return true
		if not _undo_one(v):
			return true     # cannot happen (a violator always traded); stop rather than loop
		moves += 1
	return _violator() < 0

func _max_vp(i: int) -> int:
	var m := 0
	for r in RES:
		if _d[i * RES + r] != 0 and _vp[r] > m:
			m = _vp[r]
	return m

func _violator() -> int:
	for i in _n:
		if absi(_imb[i]) > _mvp[i]:
			return i
	return -1

func _undo_one(i: int) -> bool:
	var over: bool = _imb[i] > 0      # received too much: give a bought unit back
	var r := -1
	var best_vp := -1
	for g in RES:
		var dv: int = _d[i * RES + g]
		if (over and dv > 0) or (not over and dv < 0):
			if _vp[g] > best_vp:
				best_vp = _vp[g]
				r = g
	if r < 0:
		return false
	var j := -1
	for p in _n:
		if p == i:
			continue
		var dp: int = _d[p * RES + r]
		if over and dp < 0:
			if j < 0 or _imb[p] < _imb[j]:
				j = p
		elif not over and dp > 0:
			if j < 0 or _imb[p] > _imb[j]:
				j = p
	if j < 0:
		return false
	var vp: int = _vp[r]
	if over:
		_d[i * RES + r] -= 1
		_imb[i] -= vp
		_spent[i] -= vp
		_d[j * RES + r] += 1
		_imb[j] += vp
	else:
		_d[i * RES + r] += 1
		_imb[i] += vp
		_d[j * RES + r] -= 1
		_imb[j] -= vp
		_spent[j] -= vp
	_mvp[i] = _max_vp(i)       # a good it no longer trades may have set its bound
	_mvp[j] = _max_vp(j)
	return true

# --- Save / hash ----------------------------------------------------------------------------------------------------

func to_save() -> Dictionary:
	return {"v": 1, "day": _day, "n": _n, "busy": 1 if _busy else 0, "phase": _phase, "pass": _pass, "r": _r,
		"steps": _steps, "ids": Array(_ids), "offer": Array(_offer), "want": Array(_want), "value": Array(_value),
		"d": Array(_d), "vp": Array(_vp), "toff": Array(_tot_off), "twant": Array(_tot_want),
		"budget": Array(_budget), "spent": Array(_spent), "imb": Array(_imb), "short": _short.duplicate(true),
		"news": _news}

func from_save(d: Dictionary) -> void:
	if d.is_empty():
		return
	_day = int(d.get("day", 0))
	_n = int(d.get("n", 0))
	_busy = int(d.get("busy", 0)) == 1
	_phase = int(d.get("phase", 0))
	_pass = int(d.get("pass", 0))
	_r = int(d.get("r", 0))
	_steps = int(d.get("steps", 0))
	_ids = PackedInt32Array()
	var ids: Array = d.get("ids", [])
	for v in ids:
		_ids.append(int(v))
	_offer = _i64(DefsCit.restride(d.get("offer", []), _n))     # v0.2.4 LV-B: v0.2.3 saves are n * 22
	_want = _i64(DefsCit.restride(d.get("want", []), _n))
	_value = _i64(DefsCit.restride(d.get("value", []), _n))
	_d = _i64(DefsCit.restride(d.get("d", []), _n))
	var vp := _i64(DefsCit.restride(d.get("vp", []), 1))
	if vp.size() == RES:
		_vp = vp
	var to := _i64(DefsCit.restride(d.get("toff", []), 1))
	if to.size() == RES:
		_tot_off = to
	var tw := _i64(DefsCit.restride(d.get("twant", []), 1))
	if tw.size() == RES:
		_tot_want = tw
	_budget = _i64(d.get("budget", []))
	_spent = _i64(d.get("spent", []))
	_imb = _i64(d.get("imb", []))
	_short = []
	var sh: Array = d.get("short", [])
	for e in sh:
		var row: Array = e
		if row.size() >= 3:
			_short.append([int(row[0]), int(row[1]), int(row[2])])
	_news = str(d.get("news", ""))
	var m := _n * RES
	if _ids.size() != _n or _offer.size() != m or _want.size() != m or _d.size() != m or _budget.size() != _n \
			or _spent.size() != _n or _imb.size() != _n:
		_busy = false
		_n = 0
		_d.resize(0)
	if _value.size() != m:
		_value.resize(m)
	_w.resize(_n)
	_w2.resize(_n)
	_out.resize(_n)
	_rem.resize(_n)
	_key.resize(_n)
	_mvp.resize(_n)
	for i in _n:
		_mvp[i] = _max_vp(i)

func _i64(a) -> PackedInt64Array:
	var out := PackedInt64Array()
	if a is Array:
		var arr: Array = a
		for v in arr:
			out.append(int(v))
	return out

## small-8: what the save keeps and canonical() does not show, for the live checkpoints alone (net/lockstep.gd _seat_more).
func rest_words() -> Array:
	return [_ids, _offer, _want, _value, _tot_off, _tot_want, _budget, _spent, _short, _news]

func canonical() -> Array:
	var out: Array = [_day, _n, 1 if _busy else 0, _phase, _pass, _r, _steps]
	out.append_array(Array(_vp))
	out.append_array(Array(_d))
	out.append_array(Array(_imb))
	return out
