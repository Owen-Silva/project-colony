extends RefCounted
## Double-entry money ledger (model section 2 "Money creation is explicit and ledgered").
## Every move is a posting (from, to, amount, tag, cause). Money is created ONLY by lend() and charter_grant(), destroyed
## ONLY by repay(); write_off() removes a loan claim (the bank's loss) and leaves the money where it is. So at all times:
##   money_supply() == charter_total + loans_total + written_off_total      (invariant I1, zero tolerance)
## Balances are the single source of truth for treasury, household deposits, firm cash and bank reserves;
## loan[acct] is that account's bank debt principal (firms and the government's bonds).

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")

var _bal := PackedInt64Array()
var _loan := PackedInt64Array()
var _open := PackedByteArray()       # 1 = account usable (fixed accounts always 1; firm accounts open/close)
var charter_total := 0
var written_off_total := 0
var loans_total := 0                 # derived (recomputed on load), kept incrementally
var _flow := PackedInt64Array()      # PER_COUNT * TAG_COUNT: money moved per tag per period
var now_h := 0                       # stamped on journal entries by the facade

## Journal: view/debug only. Not saved, not hashed, never read by sim logic (like Sim.events).
## Entry = [h, from, to, amt, tag, cause]; from/to -1 = the mint (lend/charter) or the burn (repay/write-off).
var journal := PackedInt64Array()
var _jhead := 0
var _jn := 0
const JF := 6

func _init() -> void:
	reset()

func reset() -> void:
	_bal = F.zeros(DE.ACC_FIXED)
	_loan = F.zeros(DE.ACC_FIXED)
	_open = PackedByteArray()
	_open.resize(DE.ACC_FIXED)
	_open.fill(1)
	charter_total = 0
	written_off_total = 0
	loans_total = 0
	_flow = F.zeros(DE.PER_COUNT * DE.TAG_COUNT)
	journal = F.zeros(DE.JOURNAL_CAP * JF)
	_jhead = 0
	_jn = 0

# --- Accounts ---------------------------------------------------------------------------------------------------

static func firm_acct(fid: int) -> int:
	return DE.ACC_FIRM + fid

static func hh_acct(c: int) -> int:
	return DE.ACC_HH + c

func count() -> int:
	return _bal.size()

func is_open(acct: int) -> bool:
	return acct >= 0 and acct < _open.size() and _open[acct] == 1

func bal(acct: int) -> int:
	return _bal[acct] if acct >= 0 and acct < _bal.size() else 0

func loan(acct: int) -> int:
	return _loan[acct] if acct >= 0 and acct < _loan.size() else 0

func _grow(n: int) -> void:
	var old := _bal.size()
	if n <= old:
		return
	var cap := maxi(n, old * 2)
	_bal.resize(cap)
	_loan.resize(cap)
	_open.resize(cap)
	for i in range(old, cap):
		_bal[i] = 0
		_loan[i] = 0
		_open[i] = 0

## Open the account of firm fid (free-list reuse is fine: a closed account is empty). Returns the account id or -1.
func open_firm(fid: int) -> int:
	var a := firm_acct(fid)
	_grow(a + 1)
	if _open[a] == 1:
		push_error("Ledger: firm account %d already open" % fid)
		return -1
	if _bal[a] != 0 or _loan[a] != 0:
		push_error("Ledger: reopening a non-empty account %d" % fid)
		return -1
	_open[a] = 1
	return a

## Close firm fid's account. It must be empty (cash moved out, loan repaid or written off) first.
func close_firm(fid: int) -> bool:
	var a := firm_acct(fid)
	if not is_open(a) or a < DE.ACC_FIXED:
		return false
	if _bal[a] != 0 or _loan[a] != 0:
		return false
	_open[a] = 0
	return true

# --- Postings ----------------------------------------------------------------------------------------------------

func _ok(acct: int) -> bool:
	if acct < 0 or acct >= _open.size() or _open[acct] != 1:
		push_error("Ledger: account %d is not open" % acct)
		return false
	return true

func _book(from: int, to: int, amt: int, tag: int, cause: int) -> void:
	_flow[DE.PER_DAY * DE.TAG_COUNT + tag] += amt
	_flow[DE.PER_QUARTER * DE.TAG_COUNT + tag] += amt
	_flow[DE.PER_YEAR * DE.TAG_COUNT + tag] += amt
	var j := _jhead * JF
	journal[j] = now_h
	journal[j + 1] = from
	journal[j + 2] = to
	journal[j + 3] = amt
	journal[j + 4] = tag
	journal[j + 5] = cause
	_jhead = (_jhead + 1) % DE.JOURNAL_CAP
	_jn = mini(_jn + 1, DE.JOURNAL_CAP)

## Move exactly amt (>= 0) from one account to another. Balances may go negative (DISTRESS firms, the foreign
## account, an overdrawn treasury); callers that must not overdraw use pay_upto. Returns amt (0 if refused).
func transfer(from: int, to: int, amt: int, tag: int, cause: int) -> int:
	if amt < 0:
		push_error("Ledger: negative transfer %d" % amt)
		return 0
	if amt == 0 or from == to:
		return 0
	if not _ok(from) or not _ok(to) or tag < 0 or tag >= DE.TAG_COUNT:
		return 0
	_bal[from] -= amt
	_bal[to] += amt
	_book(from, to, amt, tag, cause)
	return amt

## Move up to amt, never taking the payer below zero. Returns the amount moved.
func pay_upto(from: int, to: int, amt: int, tag: int, cause: int) -> int:
	if from < 0 or from >= _bal.size():
		return 0
	var x := mini(amt, maxi(0, _bal[from]))
	if x <= 0:
		return 0
	return transfer(from, to, x, tag, cause)

## MINT: the bank lends amt to borrower (money appears in the borrower's account; loan principal rises).
func lend(borrower: int, amt: int, cause: int) -> int:
	if amt <= 0 or not _ok(borrower):
		return 0
	_bal[borrower] += amt
	_loan[borrower] += amt
	loans_total += amt
	_book(-1, borrower, amt, DE.Tag.LEND, cause)
	return amt

## BURN: borrower repays up to amt of principal from its own positive balance. Returns the amount repaid.
func repay(borrower: int, amt: int, cause: int) -> int:
	if amt <= 0 or not _ok(borrower):
		return 0
	var x := mini(amt, mini(_loan[borrower], maxi(0, _bal[borrower])))
	if x <= 0:
		return 0
	_bal[borrower] -= x
	_loan[borrower] -= x
	loans_total -= x
	_book(borrower, -1, x, DE.Tag.REPAY, cause)
	return x

## The bank writes off up to amt of borrower's loan (a bankruptcy). Money stays in circulation; the bank's loss is
## counted in written_off_total. Returns the amount written off.
func write_off(borrower: int, amt: int, cause: int) -> int:
	if amt <= 0 or borrower < 0 or borrower >= _loan.size():
		return 0
	var x := mini(amt, _loan[borrower])
	if x <= 0:
		return 0
	_loan[borrower] -= x
	loans_total -= x
	written_off_total += x
	_book(borrower, -1, x, DE.Tag.WRITE_OFF, cause)
	return x

## MINT, once at the charter (logged): the colony's opening money.
func charter_grant(to: int, amt: int, cause: int) -> int:
	if amt <= 0 or not _ok(to):
		return 0
	_bal[to] += amt
	charter_total += amt
	_book(-1, to, amt, DE.Tag.CHARTER, cause)
	return amt

# --- Reading -------------------------------------------------------------------------------------------------------

func money_supply() -> int:
	return F.sum(_bal)

func flow(tag: int, period: int) -> int:
	return _flow[period * DE.TAG_COUNT + tag]

## Close a period: copy the running row into its "previous" row and zero it. The facade calls these at slot 7.
func roll(period: int) -> void:
	var base := period * DE.TAG_COUNT
	var prev := (period + 1) * DE.TAG_COUNT
	for k in DE.TAG_COUNT:
		_flow[prev + k] = _flow[base + k]
		_flow[base + k] = 0

## Last n journal entries, newest first, as dicts (view/debug).
func journal_tail(n: int) -> Array:
	var out: Array = []
	for i in mini(n, _jn):
		var slot := (_jhead - 1 - i + DE.JOURNAL_CAP) % DE.JOURNAL_CAP
		var j := slot * JF
		out.append({"h": journal[j], "from": journal[j + 1], "to": journal[j + 2], "amt": journal[j + 3],
			"tag": DE.TAG_IDS[journal[j + 4]], "cause": journal[j + 5]})
	return out

## I1 and the money limit. Returns failure strings ([] = OK).
func check() -> Array:
	var out: Array = []
	var ms := 0
	var ls := 0
	for i in _bal.size():
		var b := _bal[i]
		var l := _loan[i]
		ms += b
		ls += l
		if absi(b) >= DE.MONEY_LIMIT or absi(l) >= DE.MONEY_LIMIT:
			out.append("I1 money limit: account %d bal %d loan %d" % [i, b, l])
		if l < 0:
			out.append("I1 negative loan: account %d loan %d" % [i, l])
		if _open[i] == 0 and (b != 0 or l != 0):
			out.append("I1 closed account %d holds bal %d loan %d" % [i, b, l])
	if ls != loans_total:
		out.append("I1 loans_total %d != sum(loan) %d" % [loans_total, ls])
	if ms != charter_total + loans_total + written_off_total:
		out.append("I1 money %d != charter %d + loans %d + written off %d (diff %d)" % [ms, charter_total, loans_total,
			written_off_total, ms - charter_total - loans_total - written_off_total])
	if absi(ms) >= DE.MONEY_LIMIT or charter_total >= DE.MONEY_LIMIT or written_off_total >= DE.MONEY_LIMIT:
		out.append("I1 money limit: totals")
	return out

# --- Save ------------------------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var op: Array = []
	for i in _open.size():
		op.append(int(_open[i]))
	return {"bal": F.unpack(_bal), "loan": F.unpack(_loan), "open": op, "charter_total": charter_total,
		"written_off_total": written_off_total, "flow": F.unpack(_flow)}

func from_dict(d: Dictionary) -> void:
	reset()
	_bal = F.pack(d.get("bal", []))
	_loan = F.pack(d.get("loan", []), _bal.size())
	_open = PackedByteArray()
	_open.resize(_bal.size())
	var op: Array = d.get("open", [])
	for i in _bal.size():
		_open[i] = 1 if (i < DE.ACC_FIXED or (i < op.size() and int(op[i]) == 1)) else 0
	if _bal.size() < DE.ACC_FIXED:
		_grow(DE.ACC_FIXED)
		for i in DE.ACC_FIXED:
			_open[i] = 1
	charter_total = int(d.get("charter_total", 0))
	written_off_total = int(d.get("written_off_total", 0))
	_flow = F.pack(d.get("flow", []), DE.PER_COUNT * DE.TAG_COUNT)
	loans_total = F.sum(_loan)
