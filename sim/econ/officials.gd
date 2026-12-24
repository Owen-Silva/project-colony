extends "res://sim/econ/econ_module.gd"
## L7 (officials) owns this file. Optional named officials who run government levers (DESIGN "Officials (optional)",
## ECON_CONTRACT 11). Each role in DE.ROLES owns some econ_* command types; while filled, the official issues those
## commands through econ.apply_official(role, cmd) from day(d) / quarter(q), and the player's own commands of those types
## are refused until he fires them (control returns at once).
##
## Behaviour = a real RULE + the official's traits + game state, never dice:
##   - skill (20..95): how close to the rule's ideal. Low skill reads the numbers late (perception EMA, k from skill)
##     and overdoes the move (step gain up to 2x). A statistics chief in office sharpens everyone's reading.
##   - style (0 conservative / 1 balanced / 2 expansive, named per role): the rule's bias (hawk vs dove...).
##   - propensity (hidden, 0 for ~55 %): corruption. A corrupt official skims only where a decision gives an
##     opportunity (contract awards, subsidies, approvals), sized by propensity x (1 - detection risk). Detection risk
##     rises with the anti-corruption chief's skill and with past investigations of the role.
## Money: salary GOV -> ACC_OFFICIAL + role (OFFICIAL_SALARY, pay_upto: an empty treasury leaves it unpaid and the
## official says so); skims are CORRUPTION transfers from the paying firm into the official's account, cause = the
## decision they rode on (traceable in the ledger journal and skims(role)); caught = SEIZURE back to GOV. Officials spend
## part of their savings on consumer goods (market.order); a departing official's savings move to the professional
## class (MISC), so the role's account starts empty for the next holder. All ordinary transfers: I1 covers them.
## Traits come from F.hash3(world_seed, role * 1000 + cand, DE.NS_OFFICIAL), fixed when the candidate is generated.

const CE = preload("res://sim/econ/commands_econ.gd")
const Defs = preload("res://sim/defs.gd")

# --- tunables (move to defs_econ) -------------------------------------------------------------------------------------
const SKILL_MIN := 20                   # candidate skill 20..95
const SKILL_SPAN := 76
const HONEST_PCT := 55                  # share of candidates with propensity 0; the rest 10..98
const SAL_SKILL_BP := 300               # salary = professional wage x (1 + 3 % per skill point): better costs more
const PERCEIVE_MIN_BP := 2000           # skill 0 updates its reading of the numbers 20 %/day; skill 100 sees today's
const STAT_K_PER_SKILL := 40            # a statistics chief adds skill x 0.4 % to everyone's daily update
const OVERSHOOT_PER_SKILL_BP := 100     # skill 0 moves 2x the rule's step (overdoes it), skill 100 exactly the rule
const PI_STAR_BP := 200                 # inflation target (model 4.7)
const R_STAR_BP := 200                  # neutral real rate
const NAIRU_BP := 500                   # unemployment the rules treat as normal
const OKUN := 2                         # output gap bp = -2 x (U - NAIRU)
const RATE_CEIL_BP := 2000
const RATE_SMOOTH_BP := 2000            # governor moves 20 % of the way to the Taylor target per meeting
const RATE_STEP_MAX_BP := 100           # per meeting, before the overshoot gain
const FIN_DEADBAND_BP := 300            # deficit share within +-3 % of target: leave taxes alone
const FIN_GAIN_BP := 1000
const FIN_STEP_MAX_BP := 200
const DEBT_CEIL_BP := 6000              # debt/GDP above 60 %: the finance minister targets a surplus
const LAB_STEP_BP := 500                # labour levers move at most 5 %/quarter (before the gain)
const SHORT_ON_BP := 1500               # shortage that earns a subsidy / a reserve release
const SHORT_OFF_BP := 500
const SUB_CAP_BP := 2000
const SUB_STEP_BP := 500
const CRONY_SUB_BP := 1000              # a corrupt industry minister's subsidy for the favoured firm's good
const FOOD_MIN_ADD := 10                # units
const FOOD_RESERVE_CAP := 500           # units per food good
const FUND_DIP_BP := 1000
const FUND_GAIN_BP := 2000
const RESERVE_DAYS := 30                # treasury kept back (days of public payroll) before works/fund spend
const WORKS_BUDGET_BP := 500            # a public-works contract = 5 % of the treasury
const WORKS_MAX_OPEN := 2
const WORKS_DAYS := 10                 # public-works build deadline (and the no-bid cancel horizon)
const WORKS_KIND := "house"            # what public works build (cell -1: construction places nothing yet)
const WORKS_BUDGET_X := 3               # tender budget at most 3x the build's cost estimate (labour + margin room)
const TENDER_DAYS := 1                  # a tender stays open this long before the award
const CANCEL_MIN_DAYS := 3
const PLAN_BACKLOG_DAYS := [10, 20, 40] # planning: builders may be booked this many days ahead (by style)
const SKIM_MIN_EFF := 20                # effective propensity below this: too risky, stays clean
const KICK_PER_EFF_BP := 25
const KICK_MAX_BP := 1500               # kickback at most 15 % of the award
const STEER_PER_EFF_BP := 50            # a favoured firm wins if within eff x 0.5 % of the best bid
const UNPAID_MOTIVE_MAX := 20
const DR_BASE_BP := 1500                # press and auditors
const DR_CHIEF_PER_SKILL := 60
const DR_PER_INV := 800
const DR_MAX_BP := 9500
const EV_PER_SKIM := 2500
const EV_SKIM_CAP := 6000
const EV_TRAIL_DAYS := 10               # money trail: skims vs 10 days of salary
const EV_TRAIL_CAP := 4000
const EV_PER_ANOMALY := 1000
const EV_ANOM_CAP := 3000
const INV_BASE_BP := 5000               # investigator skill s finds (50 + s/2) % of the evidence
const INV_PER_SKILL_BP := 50
const PLAYER_AUDIT_SKILL := 50
const FIND_BP := 5000
const INV_COOLDOWN_DAYS := 3
const SAVE_DAYS := 10                   # officials keep 10 days of salary and spend 60 % of the rest every 3rd day
const SPEND_BP := 6000
const SPEND_EVERY := 3
const SPEND_GOODS := ["household", "luxury", "leisure", "cloth", "meat"]
const REC_CAP := 12
const PLAN_MAX_PER_DAY := 2             # planning reviews at most 2 projects a day (the rest wait their turn)
const REVIEWS := [1, 3, 2, 7, 8, 10]   # ministers' reviews, one a day in turn: finance, labour, works, industry, food,
                                       # fund; each reviews every REVIEW_DAYS (twice a year; the governor every quarter)
const REVIEW_DAYS := 6
const IND_MAX_MOVES := 3                # industry changes at most 3 subsidies a review (the biggest moves first)
const DEC_PER_DAY := 2                  # lever moves per day end across all officials (each runs a module: CPU spikes)
const SKIM_LOG_CAP := 16

const R_GOV := 0
const R_FIN := 1
const R_WORKS := 2
const R_LAB := 3
const R_PLAN := 5
const R_IND := 7
const R_FOOD := 8
const R_TRANS := 9      # v023 freight round 2: the freight price cap (own daily step, not in the REVIEWS rotation)
const R_FUND := 10
const R_AC := 12
const R_STAT := 13
const R_EDU := 16      # v021-edminister: appended last (DE.ROLES)

# --- v021-edminister: overruling an official (Owen 12-11: "do things that people manage without firing them") ------
## The player's command on a lever an official runs goes through and the official stays on. A setting (tax, rate,
## wage, benefit, subsidy, reserve, school lever, automatic awards) is then held by the player: the official leaves it
## alone until the player hands it back. Every overrule (a one-off, or taking a new setting) is remembered for
## ANNOY_DAYS days; at ANNOY_SHOW the official is openly annoyed, at quit_at(role) they resign.
const ANNOY_DAYS := 5
const ANNOY_SHOW := 2
const QUIT_AT := [5, 5, 4]      # per style index: the third (boldest) style is the proudest and quits sooner
const HELD := "held"            # _decide: the player holds that setting

# --- v021-edminister: the Education minister's rule (daily, while in office) -----------------------------------------
## Seats: children of school age without a seat vs free child seats in staffed schools. A school is ordered when the
## shortfall reaches EDU_SHORT_AT[style] less skill / EDU_SKILL_DIV (min 1), no school site is open, and the treasury
## keeps EDU_KEEP_X[style] build costs after paying. A university once EDU_UNI_GRADS have finished school and none is up.
const EDU_SHORT_AT := [6, 4, 2]
const EDU_SKILL_DIV := 40
const EDU_KEEP_X := [3, 1, 0]
const EDU_UNI_GRADS := 4
const EDU_BONUS_MAX := [3, 5, 8]   # post_bonus ceiling per style (meals a day; the families' gov caps at 10)
const EDU_GRANT := [1, 2, 3]       # study_grant while seats are free and no child waits
const EDU_BUILD := -2              # record type index of "ordered a school" (CE.TYPES indices are >= 0)
const EDU_BUILD_UNI := -3
const WORKS_OWN := -4              # "ordered a kiln, cement works or glassworks" (x[2] = its place in Defs.TOWN_MAKERS)
const EDU_COST_MIN_DAYS := 20      # a school's price is at least this many labourer start wages (no market price yet)
const FEMALE := ["Ada", "Cora", "Edda", "Greta", "Ines", "Kira", "Mara", "Olga", "Rosa", "Tilde", "Vera", "Yara"]

const STYLES := {"governor": ["hawk", "balanced", "dove"], "finance": ["austere", "balanced", "spender"],
	"works": ["cautious", "balanced", "builder"], "labour": ["frugal", "balanced", "generous"],
	"planning": ["strict", "balanced", "permissive"], "industry": ["free-market", "balanced", "interventionist"],
	"food": ["lean", "balanced", "hoarder"], "fund": ["cautious", "balanced", "aggressive"],
	"anticorruption": ["lenient", "balanced", "zealous"], "education": ["thrifty", "balanced", "builder"],
	"transport": ["hands-off", "balanced", "strict"]}
const STYLE_DEFAULT := ["cautious", "balanced", "bold"]
const FIRST := ["Ada", "Bram", "Cora", "Dmitri", "Edda", "Felix", "Greta", "Hugo", "Ines", "Jonas", "Kira", "Leon",
	"Mara", "Nils", "Olga", "Piet", "Rosa", "Sven", "Tilde", "Ulric", "Vera", "Wim", "Yara", "Zeno"]
const LAST := ["Venn", "Holt", "Marsh", "Corrin", "Steele", "Aldane", "Brack", "Fenwick", "Gale", "Harrow", "Ives",
	"Kessler", "Lorne", "Moray", "Norcott", "Oakes", "Pryor", "Quill", "Rowe", "Sallow", "Thorne", "Underhill",
	"Vale", "Wexley"]

var holder := PackedInt64Array()     # per role: candidate id in office, -1 = vacant (the player runs it)
var gen := PackedInt64Array()        # per role: shortlist generation (cands gen*N .. gen*N+N-1); +1 on hire and fire
var salary := PackedInt64Array()     # mills/day, fixed at hire
var hired_d := PackedInt64Array()
var unpaid := PackedInt64Array()     # consecutive days the treasury could not pay the full salary
var paid := PackedInt64Array()       # salary received this term
var p_infl := PackedInt64Array()     # perceived inflation / unemployment / deficit share (lagged by skill)
var p_u := PackedInt64Array()
var p_def := PackedInt64Array()
var skim_total := PackedInt64Array() # this term (hidden)
var skim_n := PackedInt64Array()
var anomaly_n := PackedInt64Array()  # visible oddities (a favoured firm over the best bid, a rule-breaking approval)
var inv_n := PackedInt64Array()      # investigations of the role ever (deterrence)
var inv_d := PackedInt64Array()      # day of the last investigation + 1 (0 = never)
var record: Array = []               # per role: [[d, CE type idx, value, change, cause, b1, b2, ok], ...] newest last
var skim_log: Array = []             # per role: [[d, from_acct, amt, cause], ...]
var seen: Array = []                 # works: flat [cid, first_day_seen, ...] of open contracts
var plan_pid := -1                   # planning: highest project id decided
var fund_px := {}                    # fund: fid -> [serial, share price at its last review]
var _dec_left := 0                   # derived: lever moves left this day end (reset in day())
var ind_crony: Array = [-1, -1]      # industry: the corrupt minister's favoured firm [fid, serial] this term
var _tc: Array = []                  # derived, not saved: traits of the holder per role (rebuilt on demand)
# Lever moves decided at a day end wait here and go through the facade one an hour (hour(), slot 4), so no tick carries a
# day's moves (each runs a module: ~150 us). Entries: [day decided, role, cmd, cause, value, change, b1, b2, post].
var pending: Array = []
var _queue_on := false               # derived: day() is deciding (moves queue instead of applying)
const QUEUED := "queued"             # _decide's answer for a queued move
const POST_AWARD := 1                # post action of an award that goes through: [POST_AWARD, win fid, best fid, kick bp, price]
var _tc_key := PackedInt64Array()    # cand + 1 the cache was built for (0 = none)
# v021-edminister (saved only when used, so a world that never overrules or hires the Education minister hashes as before)
var holds: Array = []                # per role: setting keys the player holds (sorted)
var ovr: Array = []                  # per role: days of the overrules still remembered (oldest first)
var edu_set := PackedInt64Array([-1, -1])   # study_grant, post_bonus as the minister last left them (-1 = not yet)
var overrules: Array = []            # derived, not saved: {role, name, key, resigned} for the UI's toast (econ_screen)

func reset() -> void:
	holder = F.filled(DE.ROLE_COUNT, -1)
	gen = F.zeros(DE.ROLE_COUNT)
	salary = F.zeros(DE.ROLE_COUNT)
	hired_d = F.zeros(DE.ROLE_COUNT)
	unpaid = F.zeros(DE.ROLE_COUNT)
	paid = F.zeros(DE.ROLE_COUNT)
	p_infl = F.zeros(DE.ROLE_COUNT)
	p_u = F.zeros(DE.ROLE_COUNT)
	p_def = F.zeros(DE.ROLE_COUNT)
	skim_total = F.zeros(DE.ROLE_COUNT)
	skim_n = F.zeros(DE.ROLE_COUNT)
	anomaly_n = F.zeros(DE.ROLE_COUNT)
	inv_n = F.zeros(DE.ROLE_COUNT)
	inv_d = F.zeros(DE.ROLE_COUNT)
	record = []
	skim_log = []
	for _r in DE.ROLE_COUNT:
		record.append([])
		skim_log.append([])
	seen = []
	pending = []
	_queue_on = false
	plan_pid = -1
	fund_px = {}
	ind_crony = [-1, -1]
	_tc = []
	_tc.resize(DE.ROLE_COUNT)
	_tc_key = F.zeros(DE.ROLE_COUNT)
	holds = []
	ovr = []
	for _r in DE.ROLE_COUNT:
		holds.append([])
		ovr.append([])
	edu_set = PackedInt64Array([-1, -1])
	overrules = []

## Traits of the official in office (cached; the hash and name are built once per holder).
func _t(r: int) -> Dictionary:
	if _tc_key[r] != holder[r] + 1 or _tc[r] == null:
		_tc[r] = traits(r, holder[r])
		_tc_key[r] = holder[r] + 1
	return _tc[r]

## Role index of a role id ("governor" ...), or -1.
static func role_index(id: String) -> int:
	return DE.ROLE_IDS.find(id)

func filled(role: int) -> bool:
	return role >= 0 and role < holder.size() and holder[role] >= 0

## The filled role that owns this command (its type, and for "goods" roles its good), or -1 = the player decides.
func owner_role(cmd: Dictionary) -> int:
	var ty := String(cmd.get("type", ""))
	for r in DE.ROLE_COUNT:
		if holder[r] < 0 or not DE.ROLES[r].cmds.has(ty):
			continue
		if DE.ROLES[r].has("goods") and not DE.ROLES[r].goods.has(String(cmd.get("good", ""))):
			continue
		return r
	return -1

## Name of the official holding role ("" when vacant).
func official_name(role: int) -> String:
	return String(_t(role).name) if filled(role) else ""

# --- Candidates and traits ----------------------------------------------------------------------------------------

func _seed() -> int:
	var e = econ()
	return int(e.world_seed) if e != null else 0

## Fixed traits of candidate cand for role: {name, skill, style (0..2), propensity (0..98, hidden from the UI)}.
func traits(role: int, cand: int) -> Dictionary:
	var h := F.hash3(_seed(), role * 1000 + cand, DE.NS_OFFICIAL)
	var q: int = (h / (SKILL_SPAN * 3)) % 100
	return {"name": "%s %s" % [FIRST[F.hash3(h, 1, DE.NS_OFFICIAL) % FIRST.size()], LAST[F.hash3(h, 2, DE.NS_OFFICIAL) % LAST.size()]],
		"skill": SKILL_MIN + h % SKILL_SPAN, "style": (h / SKILL_SPAN) % 3,
		"propensity": 0 if q < HONEST_PCT else 10 + (q - HONEST_PCT) * 2}

func style_name(role: int, style: int) -> String:
	var names: Array = STYLES.get(DE.ROLE_IDS[role], STYLE_DEFAULT)
	return String(names[clampi(style, 0, 2)])

## Daily salary a candidate of this skill asks for: the professional market wage x (1 + skill x 3 %).
func _salary_for(skill: int) -> int:
	var e = econ()
	var w := 0
	if e != null:
		w = int(e.labor.wage(DE.Cls.PRO))
	if w <= 0:
		w = DE.WAGE_LAB_START * int(DE.CLS_WAGE_MULT_BP[DE.Cls.PRO]) / DE.BP
	return F.mulbp(w, DE.BP + skill * SAL_SKILL_BP)

## polish-1210b: a role that is not in the game yet, in a player's words (never "stage N"): the army roles (stage 5)
## as the 8 Army slot says it (ui MenuRegistry.HINT_ARMY), anything later as "a later update". One wording for the
## hire refusal below and the Officials page (ui/econ/page_officials.gd). Text only: no state, no RNG.
static func later_words(_role: int) -> String:
	return "Arrives in a later update"

## "" when the role can be filled now, else why not.
func _hire_block(role: int) -> String:
	if role < 0 or role >= DE.ROLE_COUNT:
		return "Unknown office."
	var ro: Dictionary = DE.ROLES[role]
	if int(ro.stage) > 4:
		return "The %s %s." % [String(ro.name).to_lower(), later_words(role).to_lower()]   # polish-1210b: no stage talk
	if ro.cmds.is_empty() and role != R_AC and role != R_STAT:
		return "The %s has nothing to run yet." % String(ro.name).to_lower()
	return ""

## Shortlist for a role: [{role, cand, name, skill, style, salary}] (salary mills/day). Empty for roles not open yet.
func candidates(role: int) -> Array:
	var out: Array = []
	if _hire_block(role) != "":
		return out
	for k in DE.CANDIDATES_PER_ROLE:
		var cand: int = gen[role] * DE.CANDIDATES_PER_ROLE + k
		var tr := traits(role, cand)
		out.append({"role": role, "cand": cand, "name": tr.name, "skill": tr.skill,
			"style": style_name(role, int(tr.style)), "salary": _salary_for(int(tr.skill))})
	return out

# --- Commands -----------------------------------------------------------------------------------------------------

func _day() -> int:
	var e = econ()
	return int(e.h) / DE.HOURS_PER_DAY if e != null else 0

func hire(role: int, cand: int) -> String:
	var why := _hire_block(role)
	if why != "":
		return why
	if filled(role):
		return "%s already holds this office. Fire them first." % official_name(role)
	var base: int = gen[role] * DE.CANDIDATES_PER_ROLE
	if cand < base or cand >= base + DE.CANDIDATES_PER_ROLE:
		return "That candidate is no longer on the shortlist."
	var e = econ()
	var tr := traits(role, cand)
	holder[role] = cand
	salary[role] = _salary_for(int(tr.skill))
	hired_d[role] = _day()
	_clear_term(role)
	p_infl[role] = e.indicator(DE.Ind.INFL_BP)
	p_u[role] = e.indicator(DE.Ind.U_BP)
	p_def[role] = _deficit_bp()
	if role == R_PLAN:
		plan_pid = e.construction.next_pid - 1   # projects posted before the minister arrived were already approved
	if role == R_FUND:
		fund_px = {}
	if role == R_IND:
		ind_crony = [-1, -1]
	if role == R_EDU:
		_edu_mark_now()
	gen[role] += 1
	e.news.log(DE.NewsKind.OFFICIAL_HIRED, role, DE.Cause.PLAYER, 0, cand, salary[role])
	return ""

func fire(role: int) -> String:
	if role < 0 or role >= DE.ROLE_COUNT:
		return "Unknown office."
	if not filled(role):
		return "No one holds the %s office." % String(DE.ROLES[role].name).to_lower()
	_vacate(role, DE.Cause.PLAYER)
	return ""

func investigate(role: int) -> String:
	if role < 0 or role >= DE.ROLE_COUNT:
		return "Unknown office."
	if not filled(role):
		return "No one holds the %s office." % String(DE.ROLES[role].name).to_lower()
	var d := _day()
	if inv_d[role] > 0 and d - (inv_d[role] - 1) < INV_COOLDOWN_DAYS:
		return "%s was investigated on day %d; a new inquiry can open on day %d." % [official_name(role),
			inv_d[role] - 1, inv_d[role] - 1 + INV_COOLDOWN_DAYS]
	_investigate(role)
	return ""

func _clear_term(role: int) -> void:
	unpaid[role] = 0
	paid[role] = 0
	skim_total[role] = 0
	skim_n[role] = 0
	anomaly_n[role] = 0
	record[role] = []
	skim_log[role] = []
	if role < ovr.size():
		ovr[role] = []           # v021-edminister: a new term starts calm (the player's held settings stay held)
	# A term ends (or starts): its moves still queued are dropped (they were the old holder's decisions).
	var keep: Array = []
	for x in pending:
		if int(x[1]) != role:
			keep.append(x)
	pending = keep

## The official leaves (fired or caught): savings go to the professional class, the shortlist refreshes.
func _vacate(role: int, cause: int, kind: int = DE.NewsKind.OFFICIAL_FIRED) -> void:
	var e = econ()
	var acct := DE.ACC_OFFICIAL + role
	var left: int = maxi(0, e.ledger.bal(acct))
	if left > 0:
		e.ledger.transfer(acct, DE.ACC_HH + DE.Cls.PRO, left, DE.Tag.MISC, DE.Cause.OFFICIAL)
	if kind == DE.NewsKind.OFFICIAL_FIRED:
		e.news.log(DE.NewsKind.OFFICIAL_FIRED, role, cause, 0, holder[role], salary[role])
	else:
		e.news.log(kind, role, cause, 0, ovr[role].size(), holder[role])
	if role == R_PLAN:
		# permits waiting on the minister lapse to approved: with no minister the town approves every project
		for p in e.construction.projects:
			if p.state == "queued" and not bool(p.approved):
				e.construction.approve(int(p.pid), true)
	holder[role] = -1
	salary[role] = 0
	gen[role] += 1
	_clear_term(role)
	(holds[role] as Array).clear()   # the office is empty: every setting is the player's (values stay as they are)
	if role == R_EDU:
		edu_set = PackedInt64Array([-1, -1])

# --- Corruption ---------------------------------------------------------------------------------------------------

## Detection risk (bp) an official in role faces: press/auditors + the anti-corruption chief + past inquiries.
func _detect_bp(role: int) -> int:
	var dr := DR_BASE_BP
	if role != R_AC and filled(R_AC):
		var tc := _t(R_AC)
		var part: int = int(tc.skill) * DR_CHIEF_PER_SKILL + [-500, 0, 1000][int(tc.style)]
		dr += maxi(0, part * (100 - int(tc.propensity)) / 100)
	dr += inv_n[role] * DR_PER_INV
	return mini(dr, DR_MAX_BP)

## Effective propensity: propensity x (1 - detection risk), plus motive when the salary goes unpaid. 0 = honest.
func _eff(role: int) -> int:
	var p: int = int(_t(role).propensity)
	if p <= 0:
		return 0
	return p * (DE.BP - _detect_bp(role)) / DE.BP + mini(UNPAID_MOTIVE_MAX, unpaid[role] * 2)

func _kick_bp(eff: int) -> int:
	return mini(KICK_MAX_BP, eff * KICK_PER_EFF_BP) if eff >= SKIM_MIN_EFF else 0

## The official's favoured firm among fids: a fixed personal tie (lowest hash of official and firm).
func _crony(role: int, fids: Array) -> int:
	var best := -1
	var bh := 0
	var oh := F.hash3(_seed(), role * 1000 + holder[role], DE.NS_OFFICIAL)
	for fid in fids:
		var hv := F.hash3(oh, int(fid), DE.NS_OFFICIAL)
		if best < 0 or hv < bh or (hv == bh and int(fid) < best):
			best = int(fid)
			bh = hv
	return best

## Take amt (what the payer has) into the official's account as a CORRUPTION transfer with the decision's cause.
func _skim(role: int, from_acct: int, amt: int, cause: int) -> int:
	if amt <= 0:
		return 0
	var x: int = econ().ledger.pay_upto(from_acct, DE.ACC_OFFICIAL + role, amt, DE.Tag.CORRUPTION, cause)
	if x > 0:
		skim_total[role] += x
		skim_n[role] += 1
		var lg: Array = skim_log[role]
		lg.append([_day(), from_acct, x, cause])
		if lg.size() > SKIM_LOG_CAP:
			lg.remove_at(0)
	return x

## This term's skims of role: [[day, from_acct, mills, cause], ...] (hidden from the UI; tests and inquiries).
func skims(role: int) -> Array:
	return skim_log[role].duplicate(true) if role >= 0 and role < DE.ROLE_COUNT else []

## Evidence from the accumulated record, scaled by the investigator's skill; found only if there was a skim.
func _investigate(role: int) -> bool:
	var e = econ()
	var sk := PLAYER_AUDIT_SKILL
	if role != R_AC and filled(R_AC):
		var tc := _t(R_AC)
		sk = int(tc.skill) * (100 - int(tc.propensity)) / 100
	var raw: int = mini(EV_SKIM_CAP, skim_n[role] * EV_PER_SKIM) \
		+ mini(EV_TRAIL_CAP, F.ratio_bp(skim_total[role], maxi(1, salary[role] * EV_TRAIL_DAYS))) \
		+ mini(EV_ANOM_CAP, anomaly_n[role] * EV_PER_ANOMALY)
	var ev: int = mini(DE.BP, F.mulbp(raw, INV_BASE_BP + sk * INV_PER_SKILL_BP))
	var found: bool = skim_n[role] > 0 and ev >= FIND_BP
	inv_n[role] += 1
	inv_d[role] = _day() + 1
	e.news.log(DE.NewsKind.INVESTIGATION, role, DE.Cause.CORRUPTION, 0, ev, 1 if found else 0)
	if found:
		var acct := DE.ACC_OFFICIAL + role
		var seized: int = mini(skim_total[role], maxi(0, e.ledger.bal(acct)))
		if seized > 0:
			e.ledger.transfer(acct, DE.ACC_GOV, seized, DE.Tag.SEIZURE, DE.Cause.CORRUPTION)
		e.news.log(DE.NewsKind.OFFICIAL_CAUGHT, role, DE.Cause.CORRUPTION, 0, seized, skim_total[role])
		_vacate(role, DE.Cause.CORRUPTION)
	return found

# --- Phase hooks --------------------------------------------------------------------------------------------------

## Slot 4 at day end: salaries, spending, readings, the daily decisions (works, planning, takeovers), chief's checks.
func day(d: int) -> void:
	var e = econ()
	if e == null:
		return
	if not pending.is_empty():
		flush()            # yesterday's moves not applied yet (hour() not called: tests, a harness without slots)
	_calm(d)
	var any := false
	var infl := 0
	var u := 0
	for r in DE.ROLE_COUNT:
		if holder[r] < 0:
			continue
		if not any:
			any = true
			infl = e.indicator(DE.Ind.INFL_BP)
			u = e.indicator(DE.Ind.U_BP)
		_pay(e, r)
		if (d + r) % SPEND_EVERY == 0:
			_spend(e, r, d)
		if r == R_GOV or r == R_LAB or r == R_WORKS:
			var k := _k(r)
			p_infl[r] = F.ema(p_infl[r], infl, k)
			p_u[r] = F.ema(p_u[r], u, k)
	if not any:
		return
	# At most DEC_PER_DAY lever moves a day end: today's review first (it comes round once in REVIEW_DAYS), then
	# tender awards, then planning permits; what is left waits for tomorrow.
	_dec_left = DEC_PER_DAY
	if filled(R_GOV) and e.bank.auto:
		_decide(R_GOV, CE.set_rate_auto(0, false), DE.Cause.OFFICIAL, 0, 0, 0, 0)
	_queue_on = true
	var rr := int(REVIEWS[d % REVIEW_DAYS])
	if filled(rr):
		_review(e, rr)
	if filled(R_WORKS):
		_works_day(e, d)
		_works_own(e)
	if filled(R_PLAN):
		_planning_day(e, d)
	if filled(R_EDU):
		_education(e, d)
	if filled(R_TRANS):
		_transport(e)
	_queue_on = false
	if filled(R_AC) and (d + 1) % DE.QUARTER_DAYS == 0:
		_chief_scan(d)

## Slot 4 every hour (interim: called from construction.work_hour): the oldest queued lever move goes through.
## Timing: a day end's moves (at most DEC_PER_DAY) apply in the first hours of the next day (was: at the day end).
func hour(_h: int) -> void:
	if not pending.is_empty():
		_apply_entry(pending.pop_front())

## Every queued move goes through now, oldest first (day() calls it if hour() has not; tests).
func flush() -> void:
	while not pending.is_empty():
		_apply_entry(pending.pop_front())

func _apply_entry(x: Array) -> void:
	_apply(int(x[0]), int(x[1]), x[2], int(x[3]), int(x[4]), int(x[5]), int(x[6]), int(x[7]), x[8])

## Slot 4 at quarter end, before bank.quarter_meeting: the governor's rate decision. The other ministers review on
## their own days (day(): REVIEWS, one a day), so no day end carries more than one review.
func quarter(_q: int) -> void:
	var e = econ()
	if e == null:
		return
	if filled(R_GOV):
		_governor(e)

func _review(e, r: int) -> void:
	match r:
		R_FIN:
			_finance(e)
		R_LAB:
			_labour(e)
		R_WORKS:
			_works_quarter(e)
		R_IND:
			_industry(e)
		R_FOOD:
			_food(e)
		R_FUND:
			_fund(e)

func _pay(e, r: int) -> void:
	var got: int = e.ledger.pay_upto(DE.ACC_GOV, DE.ACC_OFFICIAL + r, salary[r], DE.Tag.OFFICIAL_SALARY, DE.Cause.OFFICIAL)
	paid[r] += got
	unpaid[r] = 0 if got >= salary[r] else unpaid[r] + 1

func _spend(e, r: int, d: int) -> void:
	var acct := DE.ACC_OFFICIAL + r
	var spare: int = e.ledger.bal(acct) - salary[r] * SAVE_DAYS
	if spare <= 0:
		return
	var g := DE.good(String(SPEND_GOODS[(d + r) % SPEND_GOODS.size()]))
	var cp: int = e.market.consumer_price(g)
	if g >= 0 and cp > 0:
		var qty: int = F.mulbp(spare, SPEND_BP) / cp
		if qty > 0:
			e.market.order(acct, g, qty, DE.CAT_HOUSEHOLD)

func _k(r: int) -> int:
	var k: int = PERCEIVE_MIN_BP + (DE.BP - PERCEIVE_MIN_BP) * int(_t(r).skill) / 100
	if filled(R_STAT):
		k += int(_t(R_STAT).skill) * STAT_K_PER_SKILL
	return mini(DE.BP, k)

## Step gain for skill: 1x the rule at skill 100, up to 2x at skill 0 (overshoot).
func _gain(r: int) -> int:
	return DE.BP + (100 - int(_t(r).skill)) * OVERSHOOT_PER_SKILL_BP

func _style(r: int) -> int:
	return int(_t(r).style)

## Pull a lever through the facade (same validators and code path as the player) and log WHY with the cause. Inside
## day()'s decisions the move is queued (QUEUED; hour() applies it); post = what follows a move that goes through.
func _decide(r: int, cmd: Dictionary, cause: int, value: int, change: int, b1: int, b2: int, post: Array = []) -> String:
	if is_held(r, setting_key(cmd)):
		return HELD              # v021-edminister: the player holds this setting until they hand it back
	_dec_left -= 1
	if _queue_on:
		pending.append([_day(), r, cmd, cause, value, change, b1, b2, post])
		return QUEUED
	return _apply(_day(), r, cmd, cause, value, change, b1, b2, post)

func _apply(dd: int, r: int, cmd: Dictionary, cause: int, value: int, change: int, b1: int, b2: int, post: Array) -> String:
	var e = econ()
	if is_held(r, setting_key(cmd)):
		return HELD              # queued before the player took the setting: dropped
	var res: String = e.apply_official(r, cmd)
	var ti := CE.TYPES.find(String(cmd.type))
	if res == "":
		e.news.log(DE.NewsKind.OFFICIAL_DECISION, r, cause, change, ti, value)
		if r == R_EDU and String(cmd.type) == "econ_set_school":
			edu_set[0 if String(cmd.name) == "study_grant" else 1] = int(cmd.n)
	var rec: Array = record[r]
	rec.append([dd, ti, value, change, cause, b1, b2, 1 if res == "" else 0])
	if rec.size() > REC_CAP:
		rec.remove_at(0)
	if res == "" and not post.is_empty() and int(post[0]) == POST_AWARD:
		# The award went through: a steered one is an anomaly; a corrupt minister takes his kickback from the winner.
		if int(post[1]) != int(post[2]):
			anomaly_n[r] += 1
		if int(post[3]) > 0:
			_skim(r, e.ledger.firm_acct(int(post[1])), F.mulbp(int(post[4]), int(post[3])), DE.Cause.CONTRACT)
	return res

## Apply a rule's moves [priority, cmd, cause, value, change, b1, b2], biggest priority first, while today's budget lasts.
func _moves(r: int, moves: Array) -> void:
	moves.sort_custom(func(a, b): return int(a[0]) > int(b[0]))
	for m in moves:
		if _dec_left <= 0:
			return
		_decide(r, m[1], m[2], m[3], m[4], m[5], m[6])

static func _rel(change: int, base: int) -> int:
	return F.ratio_bp(absi(change), maxi(1, absi(base)))

static func _round25(x: int) -> int:
	return F.divr(x, 25) * 25

# --- Rules --------------------------------------------------------------------------------------------------------

## Governor: Taylor 1993 on perceived inflation and the unemployment gap, hawk/dove weights, smoothed, skill lag/overshoot.
func _governor(e) -> void:
	var r := R_GOV
	var st := _style(r)
	var infl: int = p_infl[r]
	var u: int = p_u[r]
	var gap: int = -OKUN * (u - NAIRU_BP)
	var target: int = infl + R_STAR_BP + F.mulbp(infl - PI_STAR_BP, [7500, 5000, 2500][st]) \
		+ F.mulbp(gap, [2500, 5000, 7500][st]) + [50, 0, -50][st]
	var rate: int = e.bank.rate_bp()
	var g := _gain(r)
	var cap := F.mulbp(RATE_STEP_MAX_BP, g)
	var step: int = clampi(F.mulbp(F.mulbp(target - rate, RATE_SMOOTH_BP), g), -cap, cap)
	var nr: int = clampi(_round25(rate + step), 0, RATE_CEIL_BP)
	if nr != rate:
		_decide(r, CE.set_rate(0, nr), DE.Cause.DEMAND_UP if nr > rate else DE.Cause.DEMAND_DOWN, nr, nr - rate, infl, u)

## Deficit share of the quarter so far: (spending - tax revenue) / max(spending, revenue), bp (negative = surplus).
func _deficit_bp() -> int:
	var e = econ()
	if e == null:
		return 0
	var lg = e.ledger
	var rev: int = 0
	for tg in [DE.Tag.TAX_INCOME, DE.Tag.TAX_PROFIT, DE.Tag.TAX_SALES, DE.Tag.TAX_LAND]:
		rev += lg.flow(tg, DE.PER_QUARTER)
	var spend: int = 0
	for tg in [DE.Tag.WAGE_PUBLIC, DE.Tag.BENEFIT, DE.Tag.CONTRACT_PAY, DE.Tag.SUBSIDY, DE.Tag.OFFICIAL_SALARY, DE.Tag.STATE_BUY]:
		spend += lg.flow(tg, DE.PER_QUARTER)
	return F.ratio_bp(spend - rev, maxi(1, maxi(spend, rev)))

## Finance: taxes toward a deficit target (austere -5 %, balanced 0, spender +10 %; surplus above the debt ceiling).
## Sales tax first; income tax for the working classes when sales tax is at its bound.
func _finance(e) -> void:
	var r := R_FIN
	var st := _style(r)
	p_def[r] = F.ema(p_def[r], _deficit_bp(), _k(r))
	var target: int = [-500, 0, 1000][st]
	if e.indicator(DE.Ind.DEBT_GDP_BP) > DEBT_CEIL_BP:
		target -= 1000
	var gap: int = p_def[r] - target
	if absi(gap) < FIN_DEADBAND_BP:
		return
	var cap := F.mulbp(FIN_STEP_MAX_BP, _gain(r))
	var ch: int = _round25(clampi(F.mulbp(F.mulbp(gap, FIN_GAIN_BP), _gain(r)), -cap, cap))
	if ch == 0:
		ch = 25 if gap > 0 else -25
	var cause := DE.Cause.GOV_SPEND if ch > 0 else DE.Cause.TAX
	var cur: int = e.gov.tax_bp("sales", -1)
	var nv: int = clampi(cur + ch, 0, 3000)
	if nv != cur:
		_decide(r, CE.set_tax(0, "sales", -1, nv), cause, nv, nv - cur, p_def[r], target)
		return
	for c in DE.WORK_CLS:
		var ci: int = e.gov.tax_bp("income", c)
		var ni: int = clampi(ci + ch, 0, 6000)
		if ni != ci and _dec_left > 0:
			_decide(r, CE.set_tax(0, "income", c, ni), cause, ni, ni - ci, p_def[r], target)

## Labour: public wages track the market wage, the benefit a share of the labour wage (raised in slack), the minimum
## wage indexed to prices once it exists (a generous minister introduces one in a tight market).
func _labour(e) -> void:
	var r := R_LAB
	var st := _style(r)
	var g := _gain(r)
	var slack: bool = p_u[r] > NAIRU_BP + 300
	var stepbp := F.mulbp(LAB_STEP_BP, g)
	var pw: PackedInt64Array = e.gov.pub_wage
	var mv: Array = []
	for c in DE.WORK_CLS:
		var w: int = e.labor.wage(c)
		if c >= pw.size() or w <= 0:
			continue
		var cur: int = pw[c]
		var tgt: int = F.mulbp(w, [9500, 10000, 10500][st])
		if slack and st < 2:
			tgt = mini(tgt, cur)
		var nv := F.step_toward(cur, tgt, stepbp)
		if absi(nv - cur) * 100 > maxi(1, cur):
			mv.append([_rel(nv - cur, cur), CE.set_pub_wage(0, c, nv), DE.Cause.WAGE_COST, nv, nv - cur, w, p_u[r]])
	var w0: int = e.labor.wage(0)
	if w0 > 0:
		var cur_b: int = e.gov.benefit
		var tb: int = F.mulbp(w0, [3000, 4000, 5000][st])
		if slack and st > 0:
			tb += F.mulbp(tb, 1000)
		var nb := F.step_toward(cur_b, tb, stepbp)
		if absi(nb - cur_b) * 100 > maxi(1, cur_b):
			mv.append([_rel(nb - cur_b, cur_b), CE.set_benefit(0, nb), DE.Cause.DEMAND_DOWN if slack else DE.Cause.WAGE_COST,
				nb, nb - cur_b, w0, p_u[r]])
	var mw: int = e.gov.min_wage_now()
	var nm := mw
	var cause := DE.Cause.DEMAND_UP
	if mw == 0:
		if st == 2 and p_u[r] < NAIRU_BP and w0 > 0:
			nm = F.mulbp(w0, 6000)
	elif p_infl[r] > 0 and not (slack and st == 0):
		nm = mw + F.mulbp(mw, F.mulbp(p_infl[r] * REVIEW_DAYS / DE.YEAR_DAYS, g))
	if nm != mw:
		mv.append([_rel(nm - mw, mw), CE.set_min_wage(0, nm), cause, nm, nm - mw, p_infl[r], p_u[r]])
	_moves(r, mv)

func _open_contracts(e) -> Array:
	var out: Array = []
	for c in e.contracts.items:
		if String(c.state) == "open":
			out.append(c)
	return out

func _first_seen(cid: int, d: int) -> int:
	for i in range(0, seen.size(), 2):
		if int(seen[i]) == cid:
			return int(seen[i + 1])
	seen.append(cid)
	seen.append(d)
	return d

## Works (daily): award tenders (cheapest; best value with skill >= 60), cancel ones nobody bids on. A corrupt minister
## steers the award to his favoured bidder within a tolerance and takes a kickback from the winner.
func _works_day(e, d: int) -> void:
	var r := R_WORKS
	if e.contracts.auto_on:
		# Taking the lever over goes through now (before today's contracts.day would auto-award); moves queue.
		var qo := _queue_on
		_queue_on = false
		_decide(r, CE.auto_award(0, false, String(e.contracts.auto_mode)), DE.Cause.OFFICIAL, 0, 0, 0, 0)
		_queue_on = qo
	var open := _open_contracts(e)
	var keep: Array = []
	for c in open:
		var cid := int(c.cid)
		var first := _first_seen(cid, d)
		keep.append(cid)
		keep.append(first)
		if _dec_left <= 0:
			continue   # out of today's moves: decided tomorrow (still in seen)
		var bids: Array = e.contracts.bids(cid)
		if bids.is_empty():
			var spec: Dictionary = c.get("spec", {})
			if d - first >= maxi(CANCEL_MIN_DAYS, int(spec.get("days", WORKS_DAYS))):
				_decide(r, CE.cancel_contract(0, cid), DE.Cause.CONTRACT, cid, 0, d - first, 0)
				keep.resize(keep.size() - 2)
			continue
		if d - first < TENDER_DAYS:
			continue
		var skilled: bool = int(_t(r).skill) >= 60
		var best: Dictionary = {}
		var bs := 0
		var fids: Array = []
		for b in bids:
			var price := int(b.get("price", 0))
			var score: int = price + (F.mulbp(price, int(b.get("days", 0)) * 300) if skilled else 0)
			fids.append(int(b.get("fid", -1)))
			if best.is_empty() or score < bs or (score == bs and int(b.fid) < int(best.fid)):
				best = b
				bs = score
		var win: Dictionary = best
		var eff := _eff(r)
		var kb := _kick_bp(eff)
		if kb > 0:
			var cf := _crony(r, fids)
			for b in bids:
				if int(b.fid) == cf and int(b.price) * DE.BP <= int(best.price) * (DE.BP + eff * STEER_PER_EFF_BP):
					win = b
		# Steering anomaly and kickback follow once the award goes through (_apply, POST_AWARD). Queued: the contract
		# stays in seen until it is no longer open (the next review drops it).
		if _decide(r, CE.award(0, cid, int(win.fid)), DE.Cause.CONTRACT, int(win.fid), 0, int(win.price), int(best.price),
				[POST_AWARD, int(win.fid), int(best.fid), kb, int(win.price)]) == "":
			keep.resize(keep.size() - 2)
	seen = keep

## Works (daily, v0.3.1): the town's own kiln, cement works or glassworks, where the player may place one and something
## waits for its good. The kiln first: the other two are built of bricks. The crew builds it from the town's goods, as if
## the player had placed it. At most one a day. One the player took down stays down until nothing waits for its good any more.
func _works_own(e) -> void:
	var col = e.host()
	if col == null or not ("works_ask" in col) or col.works_ask.is_empty() or col.cit == null:
		return
	for i in range(Defs.TOWN_MAKERS.size() - 1, -1, -1):   # the kiln is the last one there
		var kind: String = Defs.TOWN_MAKERS[i]
		if not col.works_ask.has(kind) or not col.tech.kind_unlocked(kind) or col.works_refused(kind) != "":
			continue
		if (int(col.works_ask[kind][2]) & col.ASK_LEFT) != 0:
			continue
		var cit = col.cit
		var spot: Vector2i = cit.gov._free_spot(cit, kind, cit.host.cit_center())
		if spot.y <= -(1 << 29):        # gov.NO_SPOT
			continue
		var bid: int = int(cit.host.cit_place(kind, spot.x, spot.y, 0))
		if bid <= 0:
			continue
		var row: Dictionary = Defs.bdef(kind)
		col._event("The Works minister ordered a %s: nobody sells the town any %s." % [String(row.name).to_lower(), Defs.RES_NAMES[int(row.craft.out)]])
		var rec: Array = record[R_WORKS]
		rec.append([_day(), WORKS_OWN, i, 0, DE.Cause.SHORTAGE, 0, bid, 1])
		if rec.size() > REC_CAP:
			rec.remove_at(0)
		return

## Works (each review): counter-cyclical public works when unemployment is high and the treasury can carry them: a build
## tender (CONSTR and materials demand, builders' wages; model 5.3) sized to the style's slice of the treasury.
func _works_quarter(e) -> void:
	var r := R_WORKS
	var st := _style(r)
	if p_u[r] <= NAIRU_BP + [500, 200, 0][st] or _open_contracts(e).size() >= WORKS_MAX_OPEN:
		return
	var tr: int = e.ledger.bal(DE.ACC_GOV)
	var reserve: int = e.gov.public_payroll_day() * RESERVE_DAYS
	if tr <= reserve:
		return
	var budget: int = mini(tr - reserve, F.mulbp(F.mulbp(tr, WORKS_BUDGET_BP), _gain(r)))
	var cost: int = e.construction.cost_estimate(WORKS_KIND, 1)
	if cost <= 0 or budget < cost:
		return
	budget = mini(budget, cost * WORKS_BUDGET_X)
	_decide(r, CE.post_contract(0, {"kind": "build", "budget": budget, "bkind": WORKS_KIND, "cell": -1, "days": WORKS_DAYS}),
		DE.Cause.DEMAND_DOWN, budget, 0, p_u[r], cost)

## Expected cost of project p at today's prices: its builder-hours of CONSTR plus its materials, mills.
static func _project_cost(e, p: Dictionary) -> int:
	var m = e.market
	var c: int = int(p.work_h) * m.price(DE.good("constr"))
	for mt in p.mats:
		c += int(mt[1]) * m.price(int(mt[0]))
	return c

## Planning (daily): reviews every project queued since the last review (the state's own contract builds excepted):
## approves one whose owner can fund it (cash + the bank's credit line) while the builders are not booked beyond the
## style's horizon, refuses (cancels) the rest. A corrupt minister takes a bribe from a firm owner and approves anyway.
## Construction works only approved projects; while it auto-approves, a refusal stops a project before work starts.
func _planning_day(e, _d: int) -> void:
	var r := R_PLAN
	var fresh: Array = []
	var backlog := 0
	for p in e.construction.projects:
		if int(p.pid) > plan_pid:
			fresh.append(p)
		elif (p.state == "queued" or p.state == "active") and bool(p.approved):
			backlog += maxi(0, int(p.work_h) - int(p.done_mh) / 1000)
	if fresh.is_empty():
		return
	var cap_h: int = e.construction.capacity_h()
	var horizon: int = cap_h * DE.HOURS_PER_DAY * int(PLAN_BACKLOG_DAYS[_style(r)])
	var kb := _kick_bp(_eff(r))
	var n := 0
	for p in fresh:
		var pid := int(p.pid)
		if p.state != "queued" or int(p.owner) == DE.ACC_GOV:
			plan_pid = pid   # under way already, or the state's own contract build: not a permit case
			if (p.state == "queued" or p.state == "active") and bool(p.approved):
				backlog += maxi(0, int(p.work_h) - int(p.done_mh) / 1000)
			continue
		if n >= PLAN_MAX_PER_DAY or _dec_left <= 0:
			return   # the rest wait for tomorrow
		n += 1
		plan_pid = pid
		var owner := int(p.owner)
		var cost: int = _project_cost(e, p)
		var credit: int = e.bank.credit_limit(owner) if owner >= 0 else 0
		var fundable: bool = owner < 0 or cost <= maxi(0, e.ledger.bal(owner)) + credit
		var booked: bool = cap_h > 0 and backlog > horizon
		var yes: bool = fundable and not booked
		var cause := DE.Cause.DEMAND_UP if yes else (DE.Cause.CREDIT_TIGHT if not fundable else DE.Cause.SHORTAGE)
		if kb > 0 and owner >= DE.ACC_FIRM:
			if _skim(r, owner, F.mulbp(cost, kb / 2), DE.Cause.POLICY) > 0 and not yes:
				yes = true
				anomaly_n[r] += 1
		var res := _decide(r, CE.approve_project(0, pid, yes), cause, 1 if yes else 0, 0, cost, backlog)
		if (res == "" or res == QUEUED) and yes:
			backlog += int(p.work_h)

## Industry (each review): subsidies toward goods in shortage, withdrawn as the shortage eases; at most IND_MAX_MOVES
## changes a review, the biggest first. A corrupt minister also subsidises his favoured firm's good (a tie kept for the
## term while that firm lives) and takes a cut of what the subsidy brings it.
func _industry(e) -> void:
	var r := R_IND
	var st := _style(r)
	var short: PackedInt64Array = e.market.short_bp
	var sub: PackedInt64Array = e.gov.subsidy
	var kb := _kick_bp(_eff(r))
	var crony := -1
	var cg := -1
	if kb > 0:
		crony = _ind_crony(e)
		cg = e.firms.out_good(crony) if crony >= 0 else -1
	var stepbp := F.mulbp(SUB_STEP_BP, _gain(r))
	var moves: Array = []
	for g in mini(DE.G, mini(short.size(), sub.size())):
		var cur: int = sub[g]
		var sh: int = short[g]
		var tgt := 0
		if sh >= SHORT_ON_BP:
			tgt = mini(SUB_CAP_BP, F.mulbp(sh, [2500, 5000, 7500][st]))
		elif sh > SHORT_OFF_BP:
			tgt = cur
		if g == cg and tgt < CRONY_SUB_BP:
			tgt = CRONY_SUB_BP
			anomaly_n[r] += 1
		var nv: int = clampi(cur + clampi(tgt - cur, -stepbp, stepbp), 0, DE.SUBSIDY_MAX_BP)
		if nv != cur:
			moves.append([absi(nv - cur), CE.set_subsidy(0, DE.GOOD_IDS[g], nv), DE.Cause.SHORTAGE if nv > cur else DE.Cause.GLUT,
				nv, nv - cur, sh, g])
	moves.sort_custom(func(a, b): return int(a[0]) > int(b[0]))
	moves.resize(mini(IND_MAX_MOVES, moves.size()))
	_moves(r, moves)
	if cg >= 0:
		var got: int = F.mulbp(int(e.firms.sales_day(crony)) * REVIEW_DAYS, int(sub[cg]))
		_skim(r, e.ledger.firm_acct(crony), F.mulbp(got, kb), DE.Cause.SHORTAGE)

## The corrupt industry minister's favoured firm: chosen once among the active firms (_crony), kept while it lives.
func _ind_crony(e) -> int:
	var fid := int(ind_crony[0])
	if fid >= 0 and e.firms.status_of(fid) == DE.FS_ACTIVE and e.firms.serial_of(fid) == int(ind_crony[1]):
		return fid
	fid = _crony(R_IND, Array(e.firms.active_ids()))
	ind_crony = [fid, e.firms.serial_of(fid) if fid >= 0 else -1]
	return fid

## Food (each review): buffer stock. Release reserves of a food good in shortage, buy up when its price sits under base.
func _food(e) -> void:
	var r := R_FOOD
	var st := _style(r)
	var res: PackedInt64Array = e.gov.reserve
	var short: PackedInt64Array = e.market.short_bp
	var g_ := _gain(r)
	var mv: Array = []
	for id in DE.ROLES[R_FOOD].goods:
		var ri := Defs.RES_IDS.find(String(id))
		var g := DE.good(String(id))
		if ri < 0 or g < 0 or ri >= res.size() or g >= short.size():
			continue
		var cur: int = res[ri]
		var nv := cur
		var cause := DE.Cause.SHORTAGE
		if int(short[g]) >= SHORT_ON_BP:
			nv = cur - mini(cur, F.mulbp(F.mulbp(cur, [5000, 2500, 1500][st]), g_))
		elif e.market.price(g) * DE.BP < int(DE.GOOD_BASE[g]) * (DE.BP - 1000) and st > 0:
			nv = mini(FOOD_RESERVE_CAP, cur + maxi(FOOD_MIN_ADD, F.mulbp(F.mulbp(cur, [0, 1000, 2000][st]), g_)))
			cause = DE.Cause.GLUT
		if nv != cur:
			mv.append([_rel(nv - cur, cur), CE.set_reserve(0, String(id), nv), cause, nv, nv - cur, int(short[g]), e.market.price(g)])
	_moves(r, mv)

## Fund (each review, exchange open): buy a listed firm whose price fell >= 10 % since the last review, sell a quarter of
## the state's stake after a >= 20 % run-up (skill < 40 chases trends: the reverse). Prices are remembered per review.
func _fund(e) -> void:
	var r := R_FUND
	var x = e.exchange
	if not x.open():
		fund_px = {}
		return
	var ids: PackedInt32Array = x.listed_ids()
	if ids.is_empty():
		return
	var st := _style(r)
	var tr: int = e.ledger.bal(DE.ACC_GOV)
	var reserve: int = e.gov.public_payroll_day() * RESERVE_DAYS
	var budget: int = maxi(0, F.mulbp(tr - reserve, [200, 500, 1000][st])) / ids.size()
	var chaser: bool = int(_t(r).skill) < 40
	var memo := {}
	var mv: Array = []
	for fid in ids:
		var price: int = x.share_price(fid)
		var ser: int = e.firms.serial_of(fid)
		memo[fid] = [ser, price]
		var was = fund_px.get(fid)
		if was == null or int(was[0]) != ser or int(was[1]) <= 0 or price <= 0:
			continue
		var chg := F.ratio_bp(price - int(was[1]), int(was[1]))
		var buy: bool = chg <= -FUND_DIP_BP
		var sell: bool = chg >= FUND_GAIN_BP
		if chaser:
			var t := buy
			buy = sell
			sell = t
		if buy and budget >= price:
			mv.append([absi(chg), CE.buy_shares(0, fid, budget / price), DE.Cause.EARNINGS, budget / price, 0, chg, price])
		elif sell and x.stake_bp(fid) > 0:
			var n: int = int(x.stock(fid).shares) * x.stake_bp(fid) / DE.BP / 4
			if n > 0:
				mv.append([absi(chg), CE.sell_shares(0, fid, n), DE.Cause.EARNINGS, n, 0, chg, price])
	fund_px = memo
	_moves(r, mv)

## Anti-corruption chief (every quarter-end day): investigates the filled role with the most visible oddities; a
## zealous chief also audits roles in rotation when nothing looks odd.
func _chief_scan(d: int) -> void:
	var pick := -1
	for r in DE.ROLE_COUNT:
		if r == R_AC or not filled(r) or (inv_d[r] > 0 and d - (inv_d[r] - 1) < INV_COOLDOWN_DAYS):
			continue
		if anomaly_n[r] > 0 and (pick < 0 or anomaly_n[r] > anomaly_n[pick]):
			pick = r
	if pick < 0 and _style(R_AC) == 2:
		for k in DE.ROLE_COUNT:
			var r := (d / DE.QUARTER_DAYS + k) % DE.ROLE_COUNT
			if r != R_AC and filled(r):
				pick = r
				break
	if pick >= 0:
		_investigate(pick)

# --- Save / snapshot ----------------------------------------------------------------------------------------------

# --- v021-edminister: overruling (the player acts on a lever an official runs; the official stays on) -------------

## The setting a command changes ("" = a one-off: a contract, an award, a share deal, a permit, a zone).
static func setting_key(cmd: Dictionary) -> String:
	match String(cmd.get("type", "")):
		"econ_set_rate", "econ_set_rate_auto":
			return "rate"
		"econ_set_tax":
			return "tax:%s:%d" % [String(cmd.get("which", "")), int(cmd.get("cls", 0))]
		"econ_set_benefit":
			return "benefit"
		"econ_set_min_wage":
			return "min_wage"
		"econ_set_pub_wage":
			return "pub_wage:%d" % int(cmd.get("cls", 0))
		"econ_set_jobs":
			return "jobs:%d" % int(cmd.get("bldg", 0))
		"econ_auto_award":
			return "auto_award"
		"econ_set_subsidy":
			return "subsidy:%s" % String(cmd.get("good", ""))
		"econ_set_reserve":
			return "reserve:%s" % String(cmd.get("good", ""))
		"econ_set_school":
			return "school:%s" % String(cmd.get("name", ""))
		"econ_set_freight_cap":
			return "freight_cap"
		"econ_freight_cover":
			return "freight_cover"
	return ""

## Plain words for a held setting key ("Tax (income, class 2)", "Study grant").
static func setting_label(key: String) -> String:
	var p := key.split(":")
	match p[0]:
		"rate":
			return "Policy rate"
		"tax":
			return "Tax (%s%s)" % [p[1] if p.size() > 1 else "", (", class %s" % p[2]) if p.size() > 2 else ""]
		"benefit":
			return "Unemployment benefit"
		"min_wage":
			return "Minimum wage"
		"pub_wage":
			return "Public wage (class %s)" % (p[1] if p.size() > 1 else "")
		"jobs":
			return "Public jobs (building %s)" % (p[1] if p.size() > 1 else "")
		"auto_award":
			return "Automatic awards"
		"subsidy":
			return "Subsidy (%s)" % (p[1] if p.size() > 1 else "")
		"reserve":
			return "Food reserve (%s)" % (p[1] if p.size() > 1 else "")
		"school":
			return "Study grant" if p.size() > 1 and p[1] == "study_grant" else "Skilled post bonus"
		"freight_cap":
			return "Freight price cap"
		"freight_cover":
			return "Freight loss cover"
	return key

func is_held(r: int, key: String) -> bool:
	return key != "" and r >= 0 and r < holds.size() and (holds[r] as Array).has(key)

## The role whose official the player holds this setting from (-1 = nobody holds it).
func held_by(key: String) -> int:
	if key == "":
		return -1
	for r in holds.size():
		if (holds[r] as Array).has(key):
			return r
	return -1

## Overrules of role it takes for its official to resign (from the official's style: the bold style is prouder).
func quit_at(role: int) -> int:
	return int(QUIT_AT[clampi(_style(role), 0, 2)]) if filled(role) else int(QUIT_AT[1])

## "He" / "She" from the official's first name (the toast).
func pronoun(role: int) -> String:
	return pronoun_of(official_name(role))

static func pronoun_of(full_name: String) -> String:
	return "She" if FEMALE.has(full_name.get_slice(" ", 0)) else "He"

## The player's command cmd went through on a lever role runs. A setting becomes held by the player (taking a setting
## already held is not a new overrule); the official remembers it ANNOY_DAYS days and resigns at quit_at(role).
func overruled(role: int, cmd: Dictionary) -> void:
	if role < 0 or role >= DE.ROLE_COUNT or not filled(role):
		return
	var key := setting_key(cmd)
	if key != "":
		if is_held(role, key):
			return
		var h: Array = holds[role]
		h.append(key)
		h.sort()
	var e = econ()
	var o: Array = ovr[role]
	o.append(_day())
	var n: int = o.size()
	var lim := quit_at(role)
	var nm := official_name(role)
	var rn := String(DE.ROLES[role].name).to_lower()
	var text := "You overruled %s (%s). %s stays on." % [nm, rn, pronoun(role)]
	if n >= lim:
		text = "You overruled %s (%s) once too often: %s resigned." % [nm, rn, pronoun(role).to_lower()]
	elif n >= lim - 1:
		text += " Overrule %s again soon and %s quits." % ["her" if pronoun(role) == "She" else "him", pronoun(role).to_lower()]
	elif n >= ANNOY_SHOW:
		text += " %s is annoyed." % pronoun(role)
	overrules.append({"role": role, "name": nm, "key": key, "n": n, "resigned": n >= lim, "text": text})
	if overrules.size() > 8:
		overrules.remove_at(0)
	if n >= lim:
		_vacate(role, DE.Cause.PLAYER, DE.NewsKind.OFFICIAL_RESIGNED)
	else:
		e.news.log(DE.NewsKind.OFFICIAL_OVERRULED, role, DE.Cause.PLAYER, 0, n, lim)

## The player gives a held setting back (key "" = all of the role's). The official runs it again from their next
## decision; handing back calms them a little (their oldest remembered overrule is forgotten).
func hand_back(role: int, key: String) -> String:
	if role < 0 or role >= DE.ROLE_COUNT:
		return "Unknown office."
	var h: Array = holds[role]
	if key == "":
		if h.is_empty():
			return "You hold nothing from the %s." % String(DE.ROLES[role].name).to_lower()
		h.clear()
	elif not h.has(key):
		return "You do not hold that setting."
	else:
		h.erase(key)
	var o: Array = ovr[role]
	if not o.is_empty():
		o.remove_at(0)
	if role == R_EDU and filled(R_EDU):
		_edu_mark_now()
	return ""

## Overrules older than ANNOY_DAYS are forgotten (start of each day).
func _calm(d: int) -> void:
	for r in ovr.size():
		var o: Array = ovr[r]
		while not o.is_empty() and d - int(o[0]) >= ANNOY_DAYS:
			o.remove_at(0)

## Plain words for the row: "" calm, else how annoyed they are.
func annoyance_text(role: int) -> String:
	var n: int = (ovr[role] as Array).size() if role < ovr.size() else 0
	if n <= 0 or not filled(role):
		return ""
	var lim := quit_at(role)
	var times := "once" if n == 1 else "%d times" % n
	if n >= lim - 1:
		return "Annoyed: overruled %s in the last few days. Will quit if overruled again soon" % times
	if n >= ANNOY_SHOW:
		return "Annoyed: overruled %s in the last few days" % times
	return "Overruled %s lately; not bothered yet" % times

# --- v021-edminister: the Education minister --------------------------------------------------------------------

## The families' layer when the town has wage jobs on (the schools exist only then), else null.
func _edu_cit():
	var e = econ()
	var col = e.host() if e != null else null
	if col == null or not ("cit" in col) or col.cit == null or not bool(col.cit.jobs_on):
		return null
	return col.cit

func _edu_mark_now() -> void:
	var cit = _edu_cit()
	if cit == null:
		edu_set = PackedInt64Array([-1, -1])
		return
	edu_set = PackedInt64Array([int(cit.gov.study_grant), int(cit.gov.post_bonus)])

## Daily, while the role is filled (inside day()'s decisions). Reads the seats, orders a school (or a university)
## when children wait, then moves the school levers. A school lever the player changed on the families' law screen
## (not through the minister) counts as an overrule, as through the economy screen.
func _education(e, d: int) -> void:
	var cit = _edu_cit()
	if cit == null:
		return
	var sch = cit.schools
	sch.charter_on = true
	var g = cit.gov
	var cur := [int(g.study_grant), int(g.post_bonus)]
	for i in 2:
		var nm: String = CE.SCHOOL_LEVERS[i]
		if edu_set[i] < 0:
			edu_set[i] = cur[i]
		elif cur[i] != edu_set[i] and not is_held(R_EDU, "school:" + nm):
			overruled(R_EDU, CE.set_school(0, nm, cur[i]))
			if not filled(R_EDU):
				return
	var rep: PackedInt64Array = sch.seat_report(cit)
	var wait: int = rep[0]
	var free: int = rep[2]
	var st := _style(R_EDU)
	var sk: int = int(_t(R_EDU).skill)
	var need: int = maxi(1, int(EDU_SHORT_AT[st]) - sk / EDU_SKILL_DIV)
	var short: int = wait - free
	if short >= need and g._open_site(cit, "school") == 0:
		_edu_build(e, cit, "school", Vector2i(int(rep[6]), int(rep[7])), wait, free)
	elif rep[5] == 0 and int(sch.grads) >= EDU_UNI_GRADS and short < need and g._open_site(cit, "university") == 0:
		_edu_build(e, cit, "university", cit.host.cit_center(), wait, free)
	if _dec_left <= 0:
		return
	# Skilled post bonus: up while children wait or a school has no teacher, down by one when every child has a seat.
	var pb: int = cur[1]
	var pb_to := pb
	if short > 0 or rep[4] > 0:
		pb_to = mini(int(EDU_BONUS_MAX[st]), pb + 1 + st)
	elif pb > 0:
		pb_to = pb - 1
	if pb_to != pb:
		_decide(R_EDU, CE.set_school(0, "post_bonus", pb_to), DE.Cause.SHORTAGE if pb_to > pb else DE.Cause.GLUT,
			pb_to, pb_to - pb, wait, free)
	if _dec_left <= 0:
		return
	# Study grant: paid while grown-ups who started school as children are still at it, else 0.
	var sg: int = cur[0]
	var sg_to: int = int(EDU_GRANT[st]) if sch.enrolled_counts()[1] > 0 else 0
	if sg_to != sg:
		_decide(R_EDU, CE.set_school(0, "study_grant", sg_to), DE.Cause.POLICY, sg_to, sg_to - sg, wait, free)

## v023 freight round 2: the Transport minister's rule (a no-op while there are no freight lines). A fair freight
## price is the fleet's cost per slot plus the style's margin (hands-off 50 %, balanced 30 %, strict 15 %), never under
## the dearest line in service's cost (a cap that stops a needed line only gets raised again). The cap
## comes in when the national price runs more than TRANS_SLACK_BP over that, goes up when it stops a line that needs a
## fair price, and is lifted once the price sits well under it. Loss cover (Question D) stays the player's call.
const TRANS_MARGIN_BP := [5000, 3000, 1500]
const TRANS_SLACK_BP := 1000
const TRANS_LIFT_BP := 7000            # price under 70 % of the cap: the cap is not needed
func _transport(e) -> void:
	var fr = e.freight
	if _dec_left <= 0 or fr.ln_on.is_empty() or fr.fleet_cost <= 0:
		return
	var fc: int = fr.fleet_cost
	var fair: int = F.mulbp(fc, DE.BP + int(TRANS_MARGIN_BP[_style(R_TRANS)]))
	for ln in fr.ln_on.size():               # never under a line in service's own cost (else it would stop, then be raised)
		if int(fr.ln_on[ln]) == 1:
			fair = maxi(fair, int(fr.ln_unit[ln]))
	var nat: int = e.market.freight_price()
	var cap: int = fr.cap
	var to := cap
	var cause := DE.Cause.POLICY
	if cap > 0 and fr.cap_binding():
		var need := fair                     # the cap stops lines that cost more than it: raise it to cover them
		for ln in fr.ln_on.size():
			var w: int = fr.why(ln)
			if w == fr.WHY_CAP or w == fr.WHY_COVER:
				need = maxi(need, int(fr.ln_unit[ln]))
		to = maxi(cap + 1, need)
		cause = DE.Cause.INPUT_COST
	elif nat > F.mulbp(fair, DE.BP + TRANS_SLACK_BP) and (cap == 0 or cap > fair):
		to = fair                            # carriers charge well over cost: cap at a fair price
		cause = DE.Cause.SHORTAGE
	elif cap > 0 and nat < F.mulbp(cap, TRANS_LIFT_BP):
		to = 0                               # the price sits well under the cap: lift it
		cause = DE.Cause.GLUT
	if to != cap:
		_decide(R_TRANS, CE.set_freight_cap(0, to), cause, to, to - cap, nat, fc)

## Order a public school / university near `at` if the treasury can pay and keep its reserve. The crew builds it like a
## school the player placed; the treasury pays the builders' price (a corrupt minister skims a kickback on top).
func _edu_build(e, cit, kind: String, at: Vector2i, wait: int, free: int) -> void:
	var st := _style(R_EDU)
	var cost: int = maxi(int(e.construction.cost_estimate(kind, 1)), DE.WAGE_LAB_START * EDU_COST_MIN_DAYS)
	if e.ledger.bal(DE.ACC_GOV) < cost * (1 + int(EDU_KEEP_X[st])):
		return
	var spot: Vector2i = cit.gov._free_spot(cit, kind, at)
	if spot.y <= -(1 << 29):        # gov.NO_SPOT: no free spot near the homes
		return
	var bid: int = int(cit.host.cit_place(kind, spot.x, spot.y, 0))
	if bid <= 0:
		return
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.LAB, cost, DE.Tag.CONSTRUCTION, DE.Cause.SHORTAGE)
	var kick := _kick_bp(_eff(R_EDU))
	if kick > 0:
		_skim(R_EDU, DE.ACC_GOV, F.mulbp(cost, kick), DE.Cause.CONTRACT)
	var uni := kind == "university"
	e.news.log(DE.NewsKind.SCHOOL_ORDERED, R_EDU, DE.Cause.SHORTAGE, 0, 1 if uni else 0, maxi(0, wait))
	var rec: Array = record[R_EDU]
	rec.append([_day(), EDU_BUILD_UNI if uni else EDU_BUILD, wait, free, DE.Cause.SHORTAGE, cost, bid, 1])
	if rec.size() > REC_CAP:
		rec.remove_at(0)

# --- Save -------------------------------------------------------------------------------------------------------

## Saved arrays stop at the last role ever touched: a world that never hired the Education minister (role 16, the
## last) saves 16-long arrays, so its saves and hashes are byte-identical to v0.2.0's.
func _save_n() -> int:
	var n: int = DE.ROLE_COUNT
	while n > 16:
		var r := n - 1
		if holder[r] >= 0 or gen[r] != 0 or salary[r] != 0 or hired_d[r] != 0 or unpaid[r] != 0 or paid[r] != 0 \
				or p_infl[r] != 0 or p_u[r] != 0 or p_def[r] != 0 or skim_total[r] != 0 or skim_n[r] != 0 \
				or anomaly_n[r] != 0 or inv_n[r] != 0 or inv_d[r] != 0 or not (record[r] as Array).is_empty() \
				or not (skim_log[r] as Array).is_empty():
			break
		n -= 1
	return n

func to_dict() -> Dictionary:
	var n := _save_n()
	var d := _to_dict_all()
	if n < DE.ROLE_COUNT:
		for k in ["holder", "gen", "salary", "hired_d", "unpaid", "paid", "p_infl", "p_u", "p_def", "skim_total",
				"skim_n", "anomaly_n", "inv_n", "inv_d", "record", "skims"]:
			d[k] = (d[k] as Array).slice(0, n)
	var hf: Array = []
	for r in holds.size():
		for k in holds[r]:
			hf.append_array([r, String(k)])
	if not hf.is_empty():
		d["holds"] = hf
	var of: Array = []
	for r in ovr.size():
		for x in ovr[r]:
			of.append_array([r, int(x)])
	if not of.is_empty():
		d["ovr"] = of
	if edu_set[0] != -1 or edu_set[1] != -1:
		d["edu_set"] = F.unpack(edu_set)
	return d

func _to_dict_all() -> Dictionary:
	return {"holder": F.unpack(holder), "gen": F.unpack(gen), "salary": F.unpack(salary), "hired_d": F.unpack(hired_d),
		"unpaid": F.unpack(unpaid), "paid": F.unpack(paid), "p_infl": F.unpack(p_infl), "p_u": F.unpack(p_u),
		"p_def": F.unpack(p_def), "skim_total": F.unpack(skim_total), "skim_n": F.unpack(skim_n),
		"anomaly_n": F.unpack(anomaly_n), "inv_n": F.unpack(inv_n), "inv_d": F.unpack(inv_d),
		"record": record.duplicate(true), "skims": skim_log.duplicate(true), "seen": seen.duplicate(), "plan_pid": plan_pid,
		"fund_px": _fund_flat(), "ind_crony": ind_crony.duplicate(), "pending": pending.duplicate(true)}

## fund_px as a flat [fid, serial, price, ...] in fid order (JSON keeps it; int keys would turn into strings).
func _fund_flat() -> Array:
	var ks: Array = fund_px.keys()
	ks.sort()
	var out: Array = []
	for k in ks:
		out.append_array([int(k), int(fund_px[k][0]), int(fund_px[k][1])])
	return out

func from_dict(d0: Dictionary) -> void:
	reset()
	var d: Dictionary = F.ints(d0)
	var hv = d.get("holder", [])
	for r in DE.ROLE_COUNT:
		holder[r] = int(hv[r]) if typeof(hv) == TYPE_ARRAY and r < hv.size() else -1
	gen = F.pack(d.get("gen", []), DE.ROLE_COUNT)
	salary = F.pack(d.get("salary", []), DE.ROLE_COUNT)
	hired_d = F.pack(d.get("hired_d", []), DE.ROLE_COUNT)
	unpaid = F.pack(d.get("unpaid", []), DE.ROLE_COUNT)
	paid = F.pack(d.get("paid", []), DE.ROLE_COUNT)
	p_infl = F.pack(d.get("p_infl", []), DE.ROLE_COUNT)
	p_u = F.pack(d.get("p_u", []), DE.ROLE_COUNT)
	p_def = F.pack(d.get("p_def", []), DE.ROLE_COUNT)
	skim_total = F.pack(d.get("skim_total", []), DE.ROLE_COUNT)
	skim_n = F.pack(d.get("skim_n", []), DE.ROLE_COUNT)
	anomaly_n = F.pack(d.get("anomaly_n", []), DE.ROLE_COUNT)
	inv_n = F.pack(d.get("inv_n", []), DE.ROLE_COUNT)
	inv_d = F.pack(d.get("inv_d", []), DE.ROLE_COUNT)
	var rc = d.get("record", [])
	var sl = d.get("skims", [])
	for r in DE.ROLE_COUNT:
		if typeof(rc) == TYPE_ARRAY and r < rc.size() and typeof(rc[r]) == TYPE_ARRAY:
			record[r] = rc[r].duplicate(true)
		if typeof(sl) == TYPE_ARRAY and r < sl.size() and typeof(sl[r]) == TYPE_ARRAY:
			skim_log[r] = sl[r].duplicate(true)
	var sn = d.get("seen", [])
	seen = sn.duplicate() if typeof(sn) == TYPE_ARRAY else []
	plan_pid = int(d.get("plan_pid", -1))
	var pq = d.get("pending", [])
	if typeof(pq) == TYPE_ARRAY:
		for x in pq:
			if typeof(x) == TYPE_ARRAY and x.size() == 9 and typeof(x[2]) == TYPE_DICTIONARY:
				pending.append(x.duplicate(true))
	var ic = d.get("ind_crony", [-1, -1])
	if typeof(ic) == TYPE_ARRAY and ic.size() == 2:
		ind_crony = [int(ic[0]), int(ic[1])]
	var fp = d.get("fund_px", [])
	if typeof(fp) == TYPE_ARRAY:
		for i in range(0, fp.size() - 2, 3):
			fund_px[int(fp[i])] = [int(fp[i + 1]), int(fp[i + 2])]
	# v021-edminister (absent in older saves: nothing held, nobody annoyed, the Education role vacant)
	var hf = d0.get("holds", [])
	if typeof(hf) == TYPE_ARRAY:
		for i in range(0, hf.size() - 1, 2):
			var r := int(hf[i])
			if r >= 0 and r < DE.ROLE_COUNT and not (holds[r] as Array).has(String(hf[i + 1])):
				(holds[r] as Array).append(String(hf[i + 1]))
		for r in DE.ROLE_COUNT:
			(holds[r] as Array).sort()
	var of = d.get("ovr", [])
	if typeof(of) == TYPE_ARRAY:
		for i in range(0, of.size() - 1, 2):
			var r := int(of[i])
			if r >= 0 and r < DE.ROLE_COUNT:
				(ovr[r] as Array).append(int(of[i + 1]))
	var es = d.get("edu_set", [])
	if typeof(es) == TYPE_ARRAY and es.size() == 2:
		edu_set = PackedInt64Array([int(es[0]), int(es[1])])

static func _pct(bp: int) -> String:
	var s := "-" if bp < 0 else ""
	return "%s%d.%02d %%" % [s, absi(bp) / 100, absi(bp) % 100]

const LEVER := {"econ_set_rate": "Policy rate", "econ_set_rate_auto": "Automatic rate", "econ_set_tax": "Tax",
	"econ_set_benefit": "Unemployment benefit", "econ_set_min_wage": "Minimum wage", "econ_set_pub_wage": "Public wage",
	"econ_post_contract": "Public works contract", "econ_award": "Contract award", "econ_auto_award": "Automatic awards",
	"econ_cancel_contract": "Contract cancelled", "econ_approve_project": "Project decision", "econ_set_subsidy": "Subsidy",
	"econ_set_reserve": "Food reserve", "econ_buy_shares": "Bought shares", "econ_sell_shares": "Sold shares",
	"econ_set_school": "School setting"}

## One line per record entry: what was set and the reading that drove it.
func _why_line(x: Array) -> String:
	if int(x[1]) == EDU_BUILD or int(x[1]) == EDU_BUILD_UNI:   # v021-edminister: a school the minister ordered
		var e = econ()
		return "Day %d: ordered a new %s: %d children had no school seat, %d seats free (paid %s)" % [int(x[0]),
			"university" if int(x[1]) == EDU_BUILD_UNI else "school", int(x[2]), int(x[3]),
			e.currency.format(int(x[5])) if e != null else str(int(x[5]))]
	if int(x[1]) == WORKS_OWN:
		var row: Dictionary = Defs.bdef(Defs.TOWN_MAKERS[clampi(int(x[2]), 0, Defs.TOWN_MAKERS.size() - 1)])
		return "Day %d: ordered a %s: nobody sold the town any %s" % [int(x[0]), String(row.name).to_lower(), Defs.RES_NAMES[int(row.craft.out)]]
	var ty: String = CE.TYPES[int(x[1])] if int(x[1]) >= 0 and int(x[1]) < CE.TYPES.size() else ""
	var what: String = LEVER.get(ty, ty)
	var cause: String = String(DE.CAUSE_IDS[int(x[4])]).replace("_", " ") if int(x[4]) >= 0 and int(x[4]) < DE.CAUSE_COUNT else ""
	var head := "Day %d: %s" % [int(x[0]), what]
	var tail := ""
	match ty:
		"econ_set_rate":
			head += " %s (%+d bp)" % [_pct(int(x[2])), int(x[3])]
			tail = "inflation %s, unemployment %s" % [_pct(int(x[5])), _pct(int(x[6]))]
		"econ_set_tax":
			head += " %s (%+d bp)" % [_pct(int(x[2])), int(x[3])]
			tail = "deficit %s of spending vs target %s" % [_pct(int(x[5])), _pct(int(x[6]))]
		"econ_award":
			head += " to firm %d at %d" % [int(x[2]), int(x[5])]
			tail = "best bid %d" % int(x[6])
		_:
			head += " %d (%+d)" % [int(x[2]), int(x[3])]
	var line := "%s because of %s" % [head, cause]
	if tail != "":
		line += " (" + tail + ")"
	if int(x[7]) == 0:
		line += " - refused"
	return line

func snapshot_part() -> Dictionary:
	var roles: Array = []
	var cands: Array = []
	for r in DE.ROLE_COUNT:
		var off := {}
		if filled(r):
			var tr := _t(r)
			var why: Array = []
			if unpaid[r] > 0:
				why.append("Salary unpaid for %d day%s: the treasury cannot pay it" % [unpaid[r], "" if unpaid[r] == 1 else "s"])
			var rec: Array = record[r]
			for i in range(rec.size() - 1, -1, -1):
				why.append(_why_line(rec[i]))
			off = {"name": tr.name, "skill": tr.skill, "style": style_name(r, int(tr.style)), "salary": salary[r],
				"hired_day": hired_d[r], "record": rec.duplicate(true), "why": why, "unpaid_days": unpaid[r],
				"investigated_day": inv_d[r] - 1,
				"overruled": (ovr[r] as Array).size(), "quit_at": quit_at(r), "annoyed": annoyance_text(r)}
		var held: Array = []      # v021-edminister: settings the player holds from this office [{key, label}]
		for k in holds[r]:
			held.append({"key": String(k), "label": setting_label(String(k))})
		roles.append({"role": r, "id": DE.ROLE_IDS[r], "name": DE.ROLES[r].name, "filled": filled(r), "official": off,
			"held": held})
		cands.append_array(candidates(r))
	return {"roles": roles, "candidates": cands}
