extends RefCounted
## Economy Command constructors, shape validators and the JSON int recast (ECON_CONTRACT 6).
## A command is {"type": "econ_<name>", "tick": t, ...}; it goes through sim.enqueue like every player action and is
## applied by econ.apply_command (validate -> lever ownership -> module call). The UI never writes econ state.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const Defs = preload("res://sim/defs.gd")

const INT_FIELDS := ["tick", "cls", "bp", "n", "bldg", "x", "y", "x2", "y2", "z", "pid", "cid", "fid", "cand", "by", "co", "line"]
const AUTO_MODES := ["cheapest", "best_value"]

static func charter(t: int) -> Dictionary:
	return {"type": "econ_charter", "tick": t}

static func set_tax(t: int, which: String, cls: int, bp: int) -> Dictionary:
	return {"type": "econ_set_tax", "tick": t, "which": which, "cls": cls, "bp": bp}

static func set_rate(t: int, bp: int) -> Dictionary:
	return {"type": "econ_set_rate", "tick": t, "bp": bp}

static func set_rate_auto(t: int, on: bool) -> Dictionary:
	return {"type": "econ_set_rate_auto", "tick": t, "on": on}

static func set_benefit(t: int, n: int) -> Dictionary:
	return {"type": "econ_set_benefit", "tick": t, "n": n}

static func set_min_wage(t: int, n: int) -> Dictionary:
	return {"type": "econ_set_min_wage", "tick": t, "n": n}

static func set_pub_wage(t: int, cls: int, n: int) -> Dictionary:
	return {"type": "econ_set_pub_wage", "tick": t, "cls": cls, "n": n}

static func set_jobs(t: int, bldg: int, n: int) -> Dictionary:
	return {"type": "econ_set_jobs", "tick": t, "bldg": bldg, "n": n}

static func zone_paint(t: int, x: int, y: int, x2: int, y2: int, z: int) -> Dictionary:
	return {"type": "econ_zone_paint", "tick": t, "x": x, "y": y, "x2": x2, "y2": y2, "z": z}

static func district_paint(t: int, x: int, y: int, x2: int, y2: int, on: bool) -> Dictionary:
	return {"type": "econ_district_paint", "tick": t, "x": x, "y": y, "x2": x2, "y2": y2, "on": on}

static func approve_project(t: int, pid: int, yes: bool) -> Dictionary:
	return {"type": "econ_approve_project", "tick": t, "pid": pid, "yes": yes}

static func post_contract(t: int, spec: Dictionary) -> Dictionary:
	return {"type": "econ_post_contract", "tick": t, "spec": spec.duplicate(true)}

static func award(t: int, cid: int, fid: int) -> Dictionary:
	return {"type": "econ_award", "tick": t, "cid": cid, "fid": fid}

static func auto_award(t: int, on: bool, mode: String = "cheapest") -> Dictionary:
	return {"type": "econ_auto_award", "tick": t, "on": on, "mode": mode}

static func cancel_contract(t: int, cid: int) -> Dictionary:
	return {"type": "econ_cancel_contract", "tick": t, "cid": cid}

static func privatize(t: int, bldg: int) -> Dictionary:
	return {"type": "econ_privatize", "tick": t, "bldg": bldg}

## Lane v021-govfix G4: sell the state's stake in company fid (a state company with no public building): the same
## command type with bldg -1 and the company's fid.
static func privatize_firm(t: int, fid: int) -> Dictionary:
	return {"type": "econ_privatize", "tick": t, "bldg": -1, "fid": fid}

static func nationalize(t: int, fid: int) -> Dictionary:
	return {"type": "econ_nationalize", "tick": t, "fid": fid}

## Lane v021-statefirm: the player's order for fully state-owned company fid. what "jobs": n posts (-1 = Auto);
## what "pay": n bp of the market wage in 5 % steps, STATE_PAY_MIN..STATE_PAY_MAX (0 = Auto).
static func set_state_firm(t: int, fid: int, what: String, n: int) -> Dictionary:
	return {"type": "econ_set_state_firm", "tick": t, "fid": fid, "what": what, "n": n}

static func buy_shares(t: int, fid: int, n: int) -> Dictionary:
	return {"type": "econ_buy_shares", "tick": t, "fid": fid, "n": n}

static func sell_shares(t: int, fid: int, n: int) -> Dictionary:
	return {"type": "econ_sell_shares", "tick": t, "fid": fid, "n": n}

static func set_directive(t: int, fid: int, d: Dictionary) -> Dictionary:
	return {"type": "econ_set_directive", "tick": t, "fid": fid, "d": d.duplicate(true)}

static func set_reserve(t: int, good: String, n: int) -> Dictionary:
	return {"type": "econ_set_reserve", "tick": t, "good": good, "n": n}

## small-5: the town sets this reserve itself again (n -1), as it did when the charter was signed.
static func set_reserve_auto(t: int, good: String) -> Dictionary:
	return set_reserve(t, good, -1)

static func set_subsidy(t: int, good: String, bp: int) -> Dictionary:
	return {"type": "econ_set_subsidy", "tick": t, "good": good, "bp": bp}

static func hire_official(t: int, role: String, cand: int) -> Dictionary:
	return {"type": "econ_hire_official", "tick": t, "role": role, "cand": cand}

static func fire_official(t: int, role: String) -> Dictionary:
	return {"type": "econ_fire_official", "tick": t, "role": role}

static func investigate(t: int, role: String) -> Dictionary:
	return {"type": "econ_investigate", "tick": t, "role": role}

## v0.2.1 (lane v021-edminister): a school lever of the families' government ("study_grant" / "post_bonus", meals a
## day). The Education minister runs it; the player can still set it (an overrule: the setting stays theirs).
static func set_school(t: int, name: String, n: int) -> Dictionary:
	return {"type": "econ_set_school", "tick": t, "name": name, "n": n}

## v0.2.1 (lane v021-edminister): give a setting the player took from an official back to them (key = the setting,
## officials.setting_key; "" = every setting the player holds in that office).
static func hand_back(t: int, role: String, key: String) -> Dictionary:
	return {"type": "econ_hand_back", "tick": t, "role": role, "key": key}

## v0.2.1 (lane v021-govborrow, Owen 12-11): the player borrows n mills from the bank for the state, or pays n back.
## Borrowed cash is kept (government.keep_cash): the day-end repay pass leaves it until it is spent or paid back.
static func gov_borrow(t: int, n: int) -> Dictionary:
	return {"type": "econ_gov_borrow", "tick": t, "n": n}

static func gov_repay(t: int, n: int) -> Dictionary:
	return {"type": "econ_gov_repay", "tick": t, "n": n}

## v0.2.3 freight round 2: the Transport minister's freight price cap (mills per slot, 0 = no cap), whether the
## town covers its own lines' losses under a binding cap (Question D), and buying / selling carrier companies.
static func set_freight_cap(t: int, n: int) -> Dictionary:
	return {"type": "econ_set_freight_cap", "tick": t, "n": n}

static func freight_cover(t: int, on: bool) -> Dictionary:
	return {"type": "econ_freight_cover", "tick": t, "on": on}

static func freight_nationalize(t: int, co: int) -> Dictionary:
	return {"type": "econ_freight_nationalize", "tick": t, "co": co}

static func freight_privatize(t: int, line: int) -> Dictionary:
	return {"type": "econ_freight_privatize", "tick": t, "line": line}

## The Borrowing box's amount picker (coins; x DE.MILLS); budget() previews each step's interest.
const BORROW_STEPS := [10000, 25000, 50000, 100000, 250000, 500000]

const SCHOOL_LEVERS := ["study_grant", "post_bonus"]
const SCHOOL_LEVER_MAX := 10    # = citizens gov JOBS_LAW_MAX (meals a day)

## Every econ command type (the validators below cover exactly these).
const TYPES := ["econ_charter", "econ_set_tax", "econ_set_rate", "econ_set_rate_auto", "econ_set_benefit",
	"econ_set_min_wage", "econ_set_pub_wage", "econ_set_jobs", "econ_zone_paint", "econ_approve_project",
	"econ_post_contract", "econ_award", "econ_auto_award", "econ_cancel_contract", "econ_privatize",
	"econ_nationalize", "econ_buy_shares", "econ_sell_shares", "econ_set_directive", "econ_set_reserve",
	"econ_set_subsidy", "econ_hire_official", "econ_fire_official", "econ_investigate",
	"econ_set_school", "econ_hand_back",   # v021-edminister: appended (record / news keep the older indices)
	"econ_gov_borrow", "econ_gov_repay",   # v021-govborrow: appended
	"econ_set_state_firm",   # v021-statefirm: appended
	"econ_set_freight_cap", "econ_freight_cover", "econ_freight_nationalize", "econ_freight_privatize",   # v023 freight
	"econ_district_paint"]
const STATE_PAY_MIN := 9000     # = firms WAGE_MULT_MIN: the range a firm's own wage rule moves in
const STATE_PAY_MAX := 20000    # = firms WAGE_MULT_MAX
const STATE_PAY_STEP := 500     # 5 % of the market wage
const STATE_JOBS_MAX := 100000  # = exchange JOBS_MAX (the firm's building caps it lower)

const CONTRACT_DAYS_MAX := 3650      # orders-hard N4: ten years; with the quantity it keeps every bid far from an int64
const CONTRACT_QTY_MAX := 1000000000

## A copy with every int field recast (JSON makes ints doubles) and nested dicts recast too.
static func normalize(cmd: Dictionary) -> Dictionary:
	var c: Dictionary = cmd.duplicate(true)
	for k in INT_FIELDS:
		if c.has(k) and (typeof(c[k]) == TYPE_FLOAT or typeof(c[k]) == TYPE_INT):
			c[k] = int(c[k])
	for k in ["spec", "d"]:
		if c.has(k):
			c[k] = F.ints(c[k])
	return c

static func _int(c: Dictionary, k: String) -> bool:
	return c.has(k) and typeof(c[k]) == TYPE_INT

static func _str(c: Dictionary, k: String) -> bool:
	return c.has(k) and typeof(c[k]) == TYPE_STRING

static func _bool(c: Dictionary, k: String) -> bool:
	return c.has(k) and typeof(c[k]) == TYPE_BOOL

static func _range(c: Dictionary, k: String, lo: int, hi: int) -> bool:
	return _int(c, k) and int(c[k]) >= lo and int(c[k]) <= hi

## The rest of a posted contract (orders-hard N4, N5): known words, a sane quantity and deadline, and a building only by
## its sector or that sector's map kind ("house", what public works build), with no map cell (the state office picks the
## site, as the Contracts page sends it).
static func contract_why(sp: Dictionary) -> String:
	if not _str(sp, "kind") or not String(sp.kind) in ["supply", "build"]:
		return "A contract is either \"supply\" or \"build\"."
	if sp.has("days") and not _range(sp, "days", 0, CONTRACT_DAYS_MAX):
		return "A contract can run for %d days at most." % CONTRACT_DAYS_MAX
	if String(sp.kind) == "supply":
		if not _str(sp, "good"):
			return "Unknown good."
		if not _range(sp, "qty", 1, CONTRACT_QTY_MAX):
			return "A contract can ask for 1 to %d units." % CONTRACT_QTY_MAX
		return ""
	if not _str(sp, "bkind") or not (DE.sector(String(sp.bkind)) >= 0 or DE.LEVEL_KIND.values().has(String(sp.bkind))):
		return "The state cannot order that building."
	if sp.has("cell") and not _range(sp, "cell", -1, -1):
		return "The state office picks the site of a building."
	return ""

## "" if the command is well formed, else a reason the sim can show. Shape and ranges only; state checks
## (does the firm exist, is there money) are the owning module's.
static func validate(c: Dictionary) -> String:
	var ty := String(c.get("type", ""))
	if not TYPES.has(ty):
		return "Unknown economy command."
	if not _int(c, "tick"):
		return "Bad command tick."
	match ty:
		"econ_charter":
			pass
		"econ_set_tax":
			var i := DE.TAX_WHICH.find(String(c.get("which", "")))
			if i < 0:
				return "Unknown tax."
			if not _range(c, "cls", -1, DE.CLS_COUNT - 1):
				return "Bad class."
			if not _range(c, "bp", 0, int(DE.TAX_CAP_BP[i])):
				return "That %s tax is out of range (0-%d %%)." % [DE.TAX_WHICH[i], int(DE.TAX_CAP_BP[i]) / 100]
		"econ_set_rate":
			if not _range(c, "bp", 0, DE.RATE_MAX_BP):
				return "The rate must be 0-%d %%." % [DE.RATE_MAX_BP / 100]
		"econ_set_rate_auto":
			if not _bool(c, "on"):
				return "Bad switch."
		"econ_set_benefit", "econ_set_min_wage":
			if not _range(c, "n", 0, DE.MAX_DAILY_MONEY):
				return "Amount out of range."
		"econ_set_pub_wage":
			if not _range(c, "cls", 0, DE.WORK_CLS - 1):
				return "Bad class."
			if not _range(c, "n", 0, DE.MAX_DAILY_MONEY):
				return "Amount out of range."
		"econ_set_jobs":
			if not _range(c, "bldg", 0, 1 << 40) or not _range(c, "n", 0, 1 << 30):
				return "Bad jobs."
		"econ_zone_paint", "econ_district_paint":
			for k in ["x", "y", "x2", "y2"]:
				if not _int(c, k):
					return "Bad area."
			if ty == "econ_zone_paint" and not _range(c, "z", 0, DE.Z_COUNT - 1):
				return "Unknown zone."
			if ty == "econ_district_paint" and not _bool(c, "on"):
				return "Choose whether to paint or erase."
			var dx := maxi(int(c.x), int(c.x2)) - mini(int(c.x), int(c.x2))
			var dy := maxi(int(c.y), int(c.y2)) - mini(int(c.y), int(c.y2))
			if dx < 0 or dy < 0 or dx >= DE.ZONE_PAINT_MAX or dy >= DE.ZONE_PAINT_MAX or (dx + 1) * (dy + 1) > DE.ZONE_PAINT_MAX:
				return "That area is too big to %s at once." % ("zone" if ty == "econ_zone_paint" else "paint")
		"econ_approve_project":
			if not _range(c, "pid", 0, 1 << 40) or not _bool(c, "yes"):
				return "Bad project."
		"econ_post_contract":
			var sp = c.get("spec")
			if typeof(sp) != TYPE_DICTIONARY or not sp.has("kind") or not sp.has("budget"):
				return "A contract needs a kind and a budget."
			if typeof(sp.budget) != TYPE_INT or int(sp.budget) <= 0 or int(sp.budget) >= DE.MONEY_LIMIT:
				return "Bad contract budget."
			var why := contract_why(sp)
			if why != "":
				return why
		"econ_award":
			if not _range(c, "cid", 0, 1 << 40) or not _range(c, "fid", 0, 1 << 40):
				return "Bad award."
		"econ_auto_award":
			if not _bool(c, "on") or not AUTO_MODES.has(String(c.get("mode", ""))):
				return "Bad auto-award setting."
		"econ_cancel_contract":
			if not _range(c, "cid", 0, 1 << 40):
				return "Bad contract."
		"econ_privatize":
			if c.has("fid"):
				if not _range(c, "fid", 0, 1 << 40) or int(c.get("bldg", -1)) != -1:
					return "Bad company."
			elif not _range(c, "bldg", 0, 1 << 40):
				return "Bad building."
		"econ_nationalize":
			if not _range(c, "fid", 0, 1 << 40):
				return "Bad company."
		"econ_set_state_firm":
			if not _range(c, "fid", 0, 1 << 40):
				return "Bad company."
			var what := String(c.get("what", "")) if _str(c, "what") else ""
			if what == "jobs":
				if not _range(c, "n", -1, STATE_JOBS_MAX):
					return "Bad number of jobs."
			elif what == "pay":
				if not _int(c, "n") or (int(c.n) != 0 and (int(c.n) < STATE_PAY_MIN or int(c.n) > STATE_PAY_MAX
						or int(c.n) % STATE_PAY_STEP != 0)):
					return "Bad pay level."
			else:
				return "Bad company order."
		"econ_buy_shares", "econ_sell_shares":
			if not _range(c, "fid", 0, 1 << 40) or not _range(c, "n", 1, 1 << 40):
				return "Bad share order."
		"econ_set_directive":
			if not _range(c, "fid", 0, 1 << 40) or typeof(c.get("d")) != TYPE_DICTIONARY:
				return "Bad directive."
		"econ_set_reserve":
			if not _str(c, "good") or Defs.RES_IDS.find(String(c.good)) < 0:
				return "Unknown good."
			if not _range(c, "n", -1, 1 << 40):     # -1: automatic again
				return "Bad amount."
		"econ_set_subsidy":
			if not _str(c, "good") or DE.good(String(c.good)) < 0:
				return "Unknown good."
			if not _range(c, "bp", 0, DE.SUBSIDY_MAX_BP):
				return "Subsidy out of range."
		"econ_hire_official", "econ_fire_official", "econ_investigate":
			if not _str(c, "role") or DE.ROLE_IDS.find(String(c.role)) < 0:
				return "Unknown role."
			if ty == "econ_hire_official" and not _range(c, "cand", 0, 1 << 30):
				return "Unknown candidate."
		"econ_set_school":
			if not _str(c, "name") or not SCHOOL_LEVERS.has(String(c.name)):
				return "Unknown school setting."
			if not _range(c, "n", 0, SCHOOL_LEVER_MAX):
				return "That is 0 to %d meals a day." % SCHOOL_LEVER_MAX
		"econ_hand_back":
			if not _str(c, "role") or DE.ROLE_IDS.find(String(c.role)) < 0:
				return "Unknown role."
			if not _str(c, "key"):
				return "Unknown setting."
		"econ_gov_borrow", "econ_gov_repay":
			if not _range(c, "n", 1, DE.MONEY_LIMIT - 1):
				return "Amount out of range."
		"econ_set_freight_cap":
			if not _range(c, "n", 0, DE.FREIGHT_CAP_MAX):
				return "Freight cap out of range."
		"econ_freight_cover":
			if not _bool(c, "on"):
				return "Bad setting."
		"econ_freight_nationalize":
			if not _range(c, "co", 0, 1 << 30):
				return "Unknown freight company."
		"econ_freight_privatize":
			if not _range(c, "line", 0, 1 << 30):
				return "Unknown freight line."
	if c.has("by") and not _range(c, "by", 0, DE.ROLE_COUNT - 1):
		return "Bad official."
	return ""
