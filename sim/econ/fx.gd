extends "res://sim/econ/econ_module.gd"
## L5 (finance) owns this file. Exchange rates between our currency and other planets' / civilisations' currencies
## (DESIGN "Currency", model 10). Stage 4 has exactly one currency, so the registry is empty and every rate is par;
## this is the real stage-6 plug: a registry of foreign currencies fed by each civilisation's macro-lite, and a daily
## rate that moves toward a cause-driven target, never noise:
##   ppp    = base_rate x (our CPI / our CPI at registration) / (their CPI / their CPI at registration)
##   real   = (our policy rate - our inflation) - (their rate - their inflation)          bp
##   target = ppp x (BP - K_REAL x real / BP) / BP   (adjustment clamped to +-REAL_MAX)
##   rate   = step_toward(rate, target, STEP_BP per day)
## Signs: higher prices here weaken our currency (more of ours per unit of theirs); a higher real rate here
## strengthens it. Trade-balance terms (model 10, K_CA) join when stage 6 has trade flows.
## A rate is "units of our currency per unit of theirs" in bp (10000 = par).

# --- tunables (move to defs_econ)
const MAX_CUR := 8                 # registry slots (= the ledger's ACC_FX + k accounts)
const STEP_BP := 100               # a rate moves at most 1 %/day
const K_REAL := 10000              # 100 bp of real-rate gap moves the target 1 %
const REAL_MAX := 3000             # the real-rate term moves the target at most +-30 %
const RATE_MIN := 1                # a rate never reaches zero

var ids: Array = []                # String ids ("terra"), registration order
var names: Array = []
var syms: Array = []
var rate := PackedInt64Array()     # current rate, bp
var base := PackedInt64Array()     # rate at registration, bp
var c0_us := PackedInt64Array()    # our CPI at registration
var c0_them := PackedInt64Array()  # their CPI at registration
var cpi_them := PackedInt64Array() # their CPI now (their macro-lite feeds it)
var pol_them := PackedInt64Array() # their policy rate, bp
var inf_them := PackedInt64Array() # their inflation, bp/yr

const _ARR := ["rate", "base", "c0_us", "c0_them", "cpi_them", "pol_them", "inf_them"]

func reset() -> void:
	ids = []
	names = []
	syms = []
	for f in _ARR:
		set(f, PackedInt64Array())

## Units of our currency per unit of `other`, in bp (10000 = par). Unknown currency: par.
func rate_bp(other: String) -> int:
	var i := ids.find(other)
	return rate[i] if i >= 0 else DE.BP

## Value in our mills of `mills` of currency `other`.
func convert(mills: int, other: String) -> int:
	return F.muldiv(mills, rate_bp(other), DE.BP)

## Registered currency ids, registration order.
func currency_ids() -> Array:
	return ids.duplicate()

## Stage 6: a civilisation's currency joins the market at rate0_bp, with its price level, policy rate and inflation.
## Returns "" or a refusal.
func register(id: String, p_name: String, p_symbol: String, rate0_bp: int, cpi: int, pol_bp: int, infl_bp: int) -> String:
	if id == "":
		return "A currency needs an id."
	if ids.has(id):
		return "%s is already traded." % p_name
	if ids.size() >= MAX_CUR:
		return "No room for another currency."
	if rate0_bp <= 0 or cpi <= 0:
		return "A currency needs a positive rate and price level."
	ids.append(id)
	names.append(p_name)
	syms.append(p_symbol)
	rate.append(rate0_bp)
	base.append(rate0_bp)
	c0_us.append(_our_cpi())
	c0_them.append(cpi)
	cpi_them.append(cpi)
	pol_them.append(pol_bp)
	inf_them.append(infl_bp)
	return ""

## Stage 6: the other civilisation's macro-lite reports its price level, policy rate and inflation (daily).
func set_macro(id: String, cpi: int, pol_bp: int, infl_bp: int) -> String:
	var i := ids.find(id)
	if i < 0:
		return "Unknown currency."
	cpi_them[i] = maxi(1, cpi)
	pol_them[i] = pol_bp
	inf_them[i] = infl_bp
	return ""

func _our_cpi() -> int:
	var e = econ()
	var c: int = e.indicator(DE.Ind.CPI) if e != null else 0
	return c if c > 0 else DE.INDEX_BASE

## Target rate of slot i today (PPP x real-rate term).
func target_bp(i: int) -> int:
	var e = econ()
	var ppp := F.muldiv(F.muldiv(base[i], _our_cpi(), maxi(1, c0_us[i])), c0_them[i], maxi(1, cpi_them[i]))
	var ours: int = e.bank.rate_bp() - e.indicator(DE.Ind.INFL_BP)
	var real := ours - (pol_them[i] - inf_them[i])
	var adj := clampi(F.mulbp(real, K_REAL), -REAL_MAX, REAL_MAX)
	return maxi(RATE_MIN, F.mulbp(ppp, DE.BP - adj))

## Slot 7 at day end: every rate takes one bounded step toward its target. Nothing registered at stage 4.
func day(_d: int) -> void:
	for i in ids.size():
		rate[i] = maxi(RATE_MIN, F.step_toward(rate[i], target_bp(i), STEP_BP))

func to_dict() -> Dictionary:
	var d := {"ids": ids.duplicate(), "names": names.duplicate(), "syms": syms.duplicate()}
	for f in _ARR:
		d[f] = F.unpack(get(f))
	return d

func from_dict(d: Dictionary) -> void:
	reset()
	for v in d.get("ids", []):
		ids.append(String(v))
	for v in d.get("names", []):
		names.append(String(v))
	for v in d.get("syms", []):
		syms.append(String(v))
	for f in _ARR:
		set(f, F.pack(d.get(f, []), ids.size()))

func snapshot_part() -> Dictionary:
	var rows: Array = []
	for i in ids.size():
		rows.append({"id": ids[i], "name": names[i], "symbol": syms[i], "rate_bp": rate[i], "target_bp": target_bp(i)})
	return {"rates": rows}
