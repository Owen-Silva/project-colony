extends "res://sim/econ/econ_module.gd"
## L4 (state) owns this file. STUB from L1: binding signatures, lever storage, charter defaults, trivial phase bodies.
## Budget, taxes, public payroll, benefits, the state trading office and the debt (model 3.4, 4.6). The treasury is
## ledger.bal(ACC_GOV); government debt is ledger.loan(ACC_GOV) (bonds held by the bank).

const Defs = preload("res://sim/defs.gd")

var tax := PackedInt64Array()        # bp by DE.TAX_WHICH (income, profit, sales, land)
var tax_cls := PackedInt64Array()    # income tax bp per class (progressive schedule)
var benefit := 0                     # mills/day per unemployed
var min_wage := 0                    # mills/day, labour class; 0 = off
var pub_wage := PackedInt64Array()   # mills/day per class for public jobs
var reserve := PackedInt64Array()    # per Defs resource: the state office keeps this much in colony stock
var subsidy := PackedInt64Array()    # bp per good
var pub_jobs: Array = []             # [bldg_id, sector_index, lab, skl, pro] per public building, id order

func reset() -> void:
	tax = F.pack(DE.TAX_START_BP)
	tax_cls = F.pack(DE.TAX_INCOME_CLS_START_BP)
	benefit = 0
	min_wage = 0
	pub_wage = F.zeros(DE.CLS_COUNT)
	reserve = F.zeros(Defs.RES_COUNT)
	subsidy = F.zeros(DE.G)
	pub_jobs = []

## Charter: public jobs from the stage 1-3 buildings, public wages = market wage guess, benefit ON (DESIGN default).
func charter_init(inp: Dictionary) -> void:
	pub_jobs = inp.get("pub_jobs", []).duplicate(true)
	for c in DE.CLS_COUNT:
		pub_wage[c] = DE.WAGE_LAB_START * int(DE.CLS_WAGE_MULT_BP[c]) / DE.BP
	benefit = F.mulbp(DE.WAGE_LAB_START, DE.BENEFIT_START_BP)
	var rs: Array = inp.get("reserve", [])
	for r in Defs.RES_COUNT:
		reserve[r] = int(rs[r]) if r < rs.size() else 0

## Daily cost of every public job at the public wages (mills/day).
func public_payroll_day() -> int:
	var total := 0
	for row in pub_jobs:
		for c in DE.WORK_CLS:
			total += int(row[2 + c]) * pub_wage[c]
	return total

## Pay amt from the treasury (may overdraw; debt policy is L4's). Returns amt.
func pay(to_acct: int, amt: int, tag: int, cause: int) -> int:
	return econ().ledger.transfer(DE.ACC_GOV, to_acct, amt, tag, cause)

## Collect up to amt into the treasury from an account (never overdraws the payer). Returns collected.
func collect(from_acct: int, amt: int, tag: int, cause: int) -> int:
	return econ().ledger.pay_upto(from_acct, DE.ACC_GOV, amt, tag, cause)

## Revenue under a tag so far this year (mills).
func revenue(tag: int) -> int:
	return econ().ledger.flow(tag, DE.PER_YEAR)

## State trading office (model 3.5). STUB: trades nothing.
func state_stock_sell(_g: int, _qty: int) -> int:
	return 0

func state_stock_buy(_g: int, _qty: int) -> int:
	return 0

func set_tax(which: String, cls: int, bp: int) -> void:
	var i := DE.TAX_WHICH.find(which)
	if i < 0:
		return
	var old: int
	if i == 0 and cls >= 0 and cls < DE.CLS_COUNT:
		old = tax_cls[cls]
		tax_cls[cls] = bp
	else:
		old = tax[i]
		tax[i] = bp
	if old != bp:
		econ().news.log(DE.NewsKind.TAX_CHANGE, i, DE.Cause.POLICY, bp - old, old, bp)

func set_benefit(n: int) -> void:
	benefit = maxi(0, n)

func set_min_wage(n: int) -> void:
	min_wage = maxi(0, n)

func set_pub_wage(cls: int, n: int) -> void:
	if cls >= 0 and cls < DE.CLS_COUNT:
		pub_wage[cls] = maxi(0, n)

## Jobs at public building bldg: n split by the building's class mix. STUB: stored only.
func set_jobs(bldg: int, n: int) -> void:
	for row in pub_jobs:
		if int(row[0]) == bldg:
			var si := int(row[1])
			var mix: Array = DE.SECTORS[si].cls_bp if si >= 0 else DE.PUBLIC_DEFAULT_CLS_BP
			var split := F.alloc_largest_remainder(maxi(0, n), F.pack(mix))
			for c in DE.WORK_CLS:
				row[2 + c] = split[c]

func set_reserve(r: int, n: int) -> void:
	if r >= 0 and r < reserve.size():
		reserve[r] = maxi(0, n)

func set_subsidy(g: int, bp: int) -> void:
	if g >= 0 and g < DE.G:
		subsidy[g] = clampi(bp, 0, DE.SUBSIDY_MAX_BP)

func privatize(_bldg: int) -> String:
	return "Privatisation is not built yet."

func nationalize(_fid: int) -> String:
	return "Nationalisation is not built yet."

## Slot 5 at day end: public payroll, benefits, taxes. STUB: nothing moves.
func day_payroll_tax(_d: int) -> void:
	pass

## Slot 7 at day end: budget close, bond issue/repay. STUB: nothing.
func day_close(_d: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"tax": F.unpack(tax), "tax_cls": F.unpack(tax_cls), "benefit": benefit, "min_wage": min_wage,
		"pub_wage": F.unpack(pub_wage), "reserve": F.unpack(reserve), "subsidy": F.unpack(subsidy),
		"pub_jobs": pub_jobs.duplicate(true)}

func from_dict(d: Dictionary) -> void:
	reset()
	tax = F.pack(d.get("tax", F.unpack(tax)), DE.TAX_WHICH.size())
	tax_cls = F.pack(d.get("tax_cls", F.unpack(tax_cls)), DE.CLS_COUNT)
	benefit = int(d.get("benefit", 0))
	min_wage = int(d.get("min_wage", 0))
	pub_wage = F.pack(d.get("pub_wage", []), DE.CLS_COUNT)
	reserve = F.pack(d.get("reserve", []), Defs.RES_COUNT)
	subsidy = F.pack(d.get("subsidy", []), DE.G)
	pub_jobs = d.get("pub_jobs", []).duplicate(true)

func snapshot_part() -> Dictionary:
	var e = econ()
	return {"tax": {"income": tax[0], "profit": tax[1], "sales": tax[2], "land": tax[3], "income_cls": tax_cls.duplicate()},
		"benefit": benefit, "min_wage": min_wage, "pub_wage": pub_wage.duplicate(),
		"cash": e.ledger.bal(DE.ACC_GOV), "debt": e.ledger.loan(DE.ACC_GOV), "payroll_day": public_payroll_day()}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). STUB bodies; L4a fills them.
## Effective tax rate, bp. which in DE.TAX_WHICH; cls -1 = the headline rate, 0..3 = that class's income rate.
## (L2's market already calls tax_bp("sales", -1) when present.)
func tax_bp(which: String, cls: int) -> int:
	var i := DE.TAX_WHICH.find(which)
	if i < 0:
		return 0
	if i == 0 and cls >= 0 and cls < DE.CLS_COUNT:
		return tax_cls[cls]
	return tax[i]

## Minimum wage in force today, mills/day (L2's labour calls it when present). 0 = off.
func min_wage_now() -> int:
	return min_wage

## This year's and last year's budget for the UI: {"rev": {tag_id: int}, "spend": {tag_id: int}, "rev_prev", "spend_prev",
## "balance", "debt", "interest"} (mills).
func budget() -> Dictionary:
	return {}

## Why the treasury moved: [{cause, pct_bp, evidence}], top 3.
func why_treasury() -> Array:
	return []
