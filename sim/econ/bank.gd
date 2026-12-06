extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file. STUB from L1: binding signatures, trivial bodies.
## National Bank (model 3.4, 4.6, 4.7): policy rate (manual or Taylor), credit conditions, spreads, interest,
## lending through ledger.lend (the only way money is created after the charter). Bank equity is derived from
## ledger.bal(ACC_BANK), loans and ledger.written_off_total (ECON_CONTRACT 9).

var rate := DE.RATE_START_BP         # policy rate, bp per year
var auto := false                    # Taylor mode
var credit_cond := DE.BP             # lending standard bp 3000..12000

func reset() -> void:
	rate = DE.RATE_START_BP
	auto = false
	credit_cond = DE.BP

func rate_bp() -> int:
	return rate

func set_rate(bp: int) -> void:
	var old := rate
	rate = clampi(bp, 0, DE.RATE_MAX_BP)
	if rate != old:
		econ().news.log(DE.NewsKind.RATE_CHANGE, 0, DE.Cause.POLICY, rate - old, old, rate)

func set_rate_auto(on: bool) -> void:
	auto = on

## Lend amt to account acct (credit standards are L3's). STUB: lends unconditionally through the ledger.
func lend_to(acct: int, amt: int, cause: int) -> int:
	return econ().ledger.lend(acct, amt, cause)

func loans_gov() -> int:
	return econ().ledger.loan(DE.ACC_GOV)

## Loans to firms = all loans minus those of the fixed accounts (government, households ...).
func loans_firm() -> int:
	var lg = econ().ledger
	var fixed := 0
	for a in DE.ACC_FIXED:
		fixed += lg.loan(a)
	return lg.loans_total - fixed

## Slot 4 at quarter end: the rate meeting (Taylor when auto). STUB: nothing.
func quarter_meeting(_q: int) -> void:
	pass

## Slot 7 at day end: interest accrual, credit conditions. STUB: nothing.
func day_close(_d: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"rate": rate, "auto": auto, "credit_cond": credit_cond}

func from_dict(d: Dictionary) -> void:
	reset()
	rate = int(d.get("rate", rate))
	auto = bool(d.get("auto", false))
	credit_cond = int(d.get("credit_cond", credit_cond))

func snapshot_part() -> Dictionary:
	return {"rate_bp": rate, "auto": auto, "credit_cond": credit_cond}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). STUB bodies; L3b fills them.
## Annual loan rate this borrower would pay now (policy rate + spread / gov premium), bp.
func loan_rate_bp(_acct: int) -> int:
	return rate

## How much more the bank would lend this borrower now, mills (0 = no credit).
func credit_limit(_acct: int) -> int:
	return 0

## Bank equity, mills (derived: bal(BANK) - written-off losses not yet absorbed; see ECON_CONTRACT 9).
func equity() -> int:
	return econ().ledger.bal(DE.ACC_BANK)

## Lending standard, bp 3000..12000 (10000 = normal).
func credit_cond_bp() -> int:
	return credit_cond

## Why the policy rate / credit conditions are where they are: [{cause, pct_bp, evidence}], top 3.
func why_rate() -> Array:
	return []
