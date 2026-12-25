extends "res://sim/econ/econ_module.gd"
## L4 (state) owns this file. The cause log ring (ECON_CONTRACT 8.1) every lane writes to, headline text for every
## DE.NewsKind (text_of), importance-ranked headlines, and the hourly scan for financial crises.
## Record = [seq, h, kind, subject, cause, mag_bp, a, b] (ECON_CONTRACT 8.1), ring of DE.NEWS_RING, saved.
## RECESSION / RECOVERY / INFLATION / DEFLATION are logged by L2's stats (edge-triggered: a = GDP_Y or CPI, b = 0,
## mag_bp = the growth or inflation rate); scan_hour does not log them again. It logs FIN_CRISIS (subject 0 = banking
## crisis: a = bank equity, b = credit conditions bp; 1 = fiscal crisis, the state is in arrears: a = mills owed,
## b = government debt; 2 / 3 = that crisis is over), once per episode with hysteresis. A banking crisis whose losses
## are mostly the state's restructured bonds (bank.gov_wo_total) gives cause POLICY (the state's decision), else
## BANKRUPTCY (firm write-offs) or CREDIT_TIGHT.

const _DTN = preload("res://sim/transport/defs_transport.gd")   # v023-freight4: port names for the founding notice
const CE = preload("res://sim/econ/commands_econ.gd")
const Defs = preload("res://sim/defs.gd")
const Firms = preload("res://sim/econ/firms.gd")
const Growth = preload("res://sim/levels_growth.gd")
const CivMoney = preload("res://sim/econ/civ_money.gd")

# --- tunables (move to defs_econ)
const HEADLINE_WINDOW_H := 72        # headlines rank by importance among the last 3 days, then by recency
const CRUNCH_ON_BP := 4000           # banking crisis: bank equity < 0, or credit conditions at or below 40 % ...
const CRUNCH_OFF_BP := 7000          # ... over once equity >= 0 and conditions are back above 70 %
const SOV_OFF_DAYS := 3              # fiscal crisis over after 3 days with nothing unpaid
const PRICE_BIG_BP := 1500           # price moves this big rank with policy news
const LAYOFF_BIG_BP := 500           # so do layoffs of 5 % of a class's workforce
const FOOD_WARN_DAYS := 4            # FOOD_LOW: the meals in the public store last this many days or fewer at the rate ...
const FOOD_FALL_DAYS := 2            # ... they fell over the last 2 days (a new charter's first look: over the one day it has)
const FOOD_OK_MEALS := 2             # said again only after the store stopped falling with 2 meals a person in it

const CAUSE_WORDS := ["no single cause", "demand rose", "demand fell", "supply ran short", "too much supply",
	"input costs rose", "wage costs rose", "the interest rate", "taxes", "government spending", "government cuts",
	"credit got tight", "credit got easy", "a fire", "a storm", "a raid", "a deposit ran out", "new technology",
	"the population grew", "the population shrank", "trade", "bankruptcies", "competition", "a policy change",
	"the town charter", "a government contract", "earnings", "a change of control", "power shortages", "migration",
	"your decision", "people living off the land", "an official's decision", "corruption",
	"market mood", "a budget deficit",
	"no road", "no power", "too few services", "low land value", "crowding", "no tenants", "decay",
	"it is not in a tower district"]
const CLS_WORDS := ["labourers", "skilled workers", "professionals", "owners"]
## Lane ui-follow: the one-person words, so a count of 1 reads "1 skilled worker", not "1 skilled workers".
const CLS_ONE := ["labourer", "skilled worker", "professional", "owner"]
const TAX_WORDS := ["Income", "Profit", "Sales", "Land"]
const SHOCK_WORDS := ["fire", "storm", "raid", "depleted deposit", "technology change", "population change"]
## Importance by DE.NewsKind (3 = crisis, 2 = decisions and firms, 1 = routine market moves).
const IMPORTANCE := [2, 1, 1, 2, 1, 2, 2, 3, 1, 1, 2, 2, 2, 3, 2, 2, 2, 2, 2, 1, 2, 3, 3, 3, 2, 3, 3, 3, 1, 2,
	2, 2, 2, 3, 2, 1, 1, 1, 3]

var ring := PackedInt64Array()
var head := 0
var count := 0
var next_seq := 0
var fin := 0                         # bit 0 banking crisis on, bit 1 fiscal crisis on
var sov_ok := 0                      # days in a row with no arrears while the fiscal crisis is on
var food_r := PackedInt64Array()     # meals in the public store at the last FOOD_FALL_DAYS day closes, oldest first
var food_low := 0                    # 1 = the food warning was given and the store has not recovered

func reset() -> void:
	ring = F.zeros(DE.NEWS_RING * DE.NEWS_FIELDS)
	head = 0
	count = 0
	next_seq = 0
	fin = 0
	sov_ok = 0
	food_r = PackedInt64Array()
	food_low = 0

## Record a thing that just happened and why (DE.NewsKind, subject id, DE.Cause, signed size in bp, extras).
func log(kind: int, subject: int, cause: int, mag_bp: int, a: int = 0, b: int = 0) -> void:
	var e = econ()
	var j := head * DE.NEWS_FIELDS
	ring[j] = next_seq
	ring[j + 1] = e.h if e != null else 0
	ring[j + 2] = kind
	ring[j + 3] = subject
	ring[j + 4] = cause
	ring[j + 5] = mag_bp
	ring[j + 6] = a
	ring[j + 7] = b
	head = (head + 1) % DE.NEWS_RING
	count = mini(count + 1, DE.NEWS_RING)
	next_seq += 1

## Sequence number the next record will get.
func seq() -> int:
	return next_seq

func _entry(slot: int) -> Dictionary:
	var j := slot * DE.NEWS_FIELDS
	var d := {"seq": ring[j], "h": ring[j + 1], "kind": ring[j + 2], "subject": ring[j + 3], "cause": ring[j + 4],
		"mag_bp": ring[j + 5], "a": ring[j + 6], "b": ring[j + 7], "text": ""}
	d.text = text_of(d)
	return d

## Records with seq >= s still in the ring, oldest first.
func since(s: int) -> Array:
	var out: Array = []
	for i in count:
		var slot := (head - count + i + DE.NEWS_RING) % DE.NEWS_RING
		if ring[slot * DE.NEWS_FIELDS] >= s:
			out.append(_entry(slot))
	return out

## Top n headlines: records of the last HEADLINE_WINDOW_H hours by importance (crises, then decisions and firms,
## then routine moves), newest first within a rank; older records fill the rest, newest first.
func headlines(n: int) -> Array:
	var e = econ()
	var now: int = e.h if e != null else 0
	var tiers: Array = [[], [], []]
	var rest: Array = []
	for i in count:
		var slot := (head - 1 - i + DE.NEWS_RING) % DE.NEWS_RING
		if ring[slot * DE.NEWS_FIELDS + 1] + HEADLINE_WINDOW_H >= now:
			tiers[3 - _importance(slot)].append(slot)
		else:
			if rest.size() >= n:
				break
			rest.append(slot)
	var out: Array = []
	for lst in [tiers[0], tiers[1], tiers[2], rest]:
		for slot in lst:
			if out.size() >= n:
				return out
			out.append(_entry(slot))
	return out

func _importance(slot: int) -> int:
	var j := slot * DE.NEWS_FIELDS
	var k: int = ring[j + 2]
	var imp: int = IMPORTANCE[k] if k >= 0 and k < IMPORTANCE.size() else 1
	match k:
		DE.NewsKind.PRICE_MOVE:
			if absi(ring[j + 5]) >= PRICE_BIG_BP:
				imp = 2
		DE.NewsKind.LAYOFF:
			if absi(ring[j + 5]) >= LAYOFF_BIG_BP:
				imp = 2
		DE.NewsKind.NOTABLE:
			imp = 2
		DE.NewsKind.POLICY_CHANGE:
			if (ring[j + 3] == POL_ARREARS and ring[j + 6] > 0) or ring[j + 3] == POL_RESTRUCTURE:
				imp = 3
	return clampi(imp, 1, 3)

## Slot 7 every hour (works at day end, when the bank and the treasury have closed): financial crises.
func scan_hour(h: int) -> void:
	if (h + 1) % DE.HOURS_PER_DAY != 0:
		return
	var e = econ()
	var bk = e.bank
	var eq := int(bk.equity())
	var cc := int(bk.credit_cond_bp())
	if fin & 1 == 0 and (eq < 0 or cc <= CRUNCH_ON_BP):
		fin |= 1
		var why := DE.Cause.BANKRUPTCY if eq < 0 and e.ledger.written_off_total > 0 else DE.Cause.CREDIT_TIGHT
		if eq < 0 and int(bk.gov_wo_total) * 2 > int(e.ledger.written_off_total):
			why = DE.Cause.POLICY
		self.log(DE.NewsKind.FIN_CRISIS, 0, why, cc - DE.BP, eq, cc)
	elif fin & 1 != 0 and eq >= 0 and cc >= CRUNCH_OFF_BP:
		fin &= ~1
		self.log(DE.NewsKind.FIN_CRISIS, 2, DE.Cause.CREDIT_EASY, 0, eq, cc)
	var gv = e.gov
	if gv.in_arrears():
		sov_ok = 0
		if fin & 2 == 0:
			fin |= 2
			self.log(DE.NewsKind.FIN_CRISIS, 1, int(gv.arrears_cause), -DE.BP, int(gv.arrears_owed()), e.ledger.loan(DE.ACC_GOV))
	elif fin & 2 != 0:
		sov_ok += 1
		if sov_ok >= SOV_OFF_DAYS:
			fin &= ~2
			sov_ok = 0
			self.log(DE.NewsKind.FIN_CRISIS, 3, DE.Cause.POLICY, 0, 0, e.ledger.loan(DE.ACC_GOV))

	_food_watch(e)

## Lane econ-food: say that food is running out while there is still time to act, not when a meal is missed. The meals
## in the public store and how fast they fell over the last FOOD_FALL_DAYS days give the days left.
func _food_watch(e) -> void:
	var hst = e.host()
	if hst == null or not hst.has_method("econ_stock"):
		return
	var have := 0
	for r in Defs.MEAL_VALUE.size():
		if int(Defs.MEAL_VALUE[r]) > 0:
			have += int(hst.econ_stock(r)) * int(Defs.MEAL_VALUE[r])
	if not food_r.is_empty():
		# A town that signs with a small store has 2-3 days: waiting for a second day's rate used one of them up.
		var fall: int = (food_r[0] - have) / food_r.size()
		if food_low == 0 and fall > 0 and have <= fall * FOOD_WARN_DAYS:
			food_low = 1
			self.log(DE.NewsKind.FOOD_LOW, 0, DE.Cause.SHORTAGE, 0, have, fall)
		elif food_low != 0 and fall <= 0 and hst.has_method("population") and have >= int(hst.population()) * FOOD_OK_MEALS:
			food_low = 0
		if food_r.size() >= FOOD_FALL_DAYS:
			food_r.remove_at(0)
	food_r.append(have)

func to_dict() -> Dictionary:
	return {"ring": F.unpack(ring.slice(0, maxi(count, 0) * DE.NEWS_FIELDS if count < DE.NEWS_RING else ring.size())),
		"head": head, "count": count, "seq": next_seq, "fin": fin, "sov_ok": sov_ok,
		"food_r": F.unpack(food_r), "food_low": food_low}

func from_dict(d: Dictionary) -> void:
	reset()
	var src: Array = d.get("ring", [])
	for i in mini(src.size(), ring.size()):
		ring[i] = int(src[i])
	head = int(d.get("head", 0))
	count = int(d.get("count", 0))
	next_seq = int(d.get("seq", 0))
	fin = int(d.get("fin", 0))
	sov_ok = int(d.get("sov_ok", 0))
	for x in d.get("food_r", []):
		food_r.append(int(x))
	food_low = int(d.get("food_low", 0))

func snapshot_part() -> Dictionary:
	return {"items": headlines(20)}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). L4 bodies.
## POLICY_CHANGE subjects (news.log(POLICY_CHANGE, POL_*, cause, mag_bp, a = new value, b = detail)).
const POL_BENEFIT := 0       # a = mills/day
const POL_MIN_WAGE := 1      # a = mills/day
const POL_PUB_WAGE := 2      # a = mills/day, b = class
const POL_JOBS := 3          # a = jobs, b = bldg id
const POL_RESERVE := 4       # a = units, b = Defs res index
const POL_SUBSIDY := 5       # a = bp, b = good index
const POL_ZONE := 6          # a = tiles painted, b = zone
const POL_AUTO_AWARD := 7    # a = 1 on / 0 off, b = 0 cheapest / 1 best value
const POL_RATE_AUTO := 8     # a = 1 on / 0 off
const POL_PROJECT := 9       # a = pid, b = 1 approved / 0 refused
const POL_DIRECTIVE := 10    # a = fid, b = firms.DIR_*
const POL_ARREARS := 11      # a = mills unpaid, b = DE.Tag of the bill (the state could not pay); a = 0: cleared
const POL_BORROW := 12       # a = mills borrowed (the state went into debt, or a quarter's net bonds turned to
                             # deficits), < 0 = repaid (surpluses repay); b = debt after (0: the debt is paid off)
const POL_RESTRUCTURE := 13  # a = mills written off (bonds + unpaid interest), b = debt after (government._restructure)
const POL_FREIGHT_CAP := 14   # v023 freight: a = new cap (mills/slot, 0 = lifted), b = old cap
const POL_FREIGHT_COVER := 15 # a = 1 the town covers its lines' losses under the cap / 0 they pause
const POL_FREIGHT := 16       # a carrier company event: a = company, b = event * 10^12 + amount (freight.EV_*)
const POL_RESERVE_AUTO := 17  # small-6: a reserve went back to the town's own rule ("Auto"): a = units, b = Defs res index
const POL_IDS := ["benefit", "min_wage", "pub_wage", "jobs", "reserve", "subsidy", "zone", "auto_award", "rate_auto",
	"project", "directive", "arrears", "borrow", "restructure", "freight_cap", "freight_cover", "freight", "reserve_auto"]

## Text of one record dict (8.1) from the kind's template, with names (firms.name_of, currency.format...).
func text_of(rec: Dictionary) -> String:
	var k := int(rec.get("kind", -1))
	var s := int(rec.get("subject", 0))
	var cause := int(rec.get("cause", 0))
	var c := _cause(cause)
	var m := int(rec.get("mag_bp", 0))
	var a := int(rec.get("a", 0))
	var b := int(rec.get("b", 0))
	var t := ""
	match k:
		DE.NewsKind.CHARTER:
			t = "The town has its charter: %d citizens, and a treasury of %s." % [a, _money(b)]
		DE.NewsKind.PRICE_MOVE:
			if s == DE.good("retail") and absi(m) < 200 and b - a == m:
				t = "Shop margins %s to %s: %s." % [_updown(m, "rose", "fell"), _pct(b), c]
			else:
				t = "%s %s %s to %s: %s." % [_good(s), _updown(m, "up", "down"), _pct(m), _money(b), c]
		DE.NewsKind.WAGE_MOVE:
			t = "Wages for %s %s %s to %s a day: %s." % [_cls(s), _updown(m, "up", "down"), _pct(m), _money(b), c]
		DE.NewsKind.FIRM_OPEN:
			t = "%s opened a new %s." % [_firm(s), _sector(a)] if cause == DE.Cause.NONE \
				else "%s opened a new %s: %s." % [_firm(s), _sector(a), c]
		DE.NewsKind.FIRM_EXPAND:
			if a < 0:           # held back, short of services: -a = the mask of the kinds it misses
				t = "%s cannot grow past level %d: it %s." % [_firm(s), b, Growth.services_text(Growth.services_of(-a), b + 1)]
			elif b == a:        # v0.2.4 LV-C: held back (the lot cannot take the next level)
				var hp := Growth.help_text(m) if cause == DE.Cause.LOW_LAND_VALUE else ""
				t = "%s cannot grow past level %d: %s." % [_firm(s), b, ("its land value is too low. " + hp) if hp != "" else \
					"its grid cannot spare the %d more power it needs" % m if cause == DE.Cause.NO_POWER and m > 0 else c]
			else:
				t = ("%s expanded to level %d: %s." if b > a else "%s cut back to level %d: %s.") % [_firm(s), b, c]
		DE.NewsKind.FIRM_MOTHBALL:
			t = ("%s closed its doors for now: %s." if b == 1 else "%s reopened: %s.") % [_firm(s), c]
		DE.NewsKind.FIRM_DISTRESS:
			t = "%s is in trouble: %s in the red, %s of loans; %s." % [_firm(s), _money(absi(a)), _money(b), c]
		DE.NewsKind.FIRM_BANKRUPT when s >= CivMoney.BASE:
			t = "%s has fallen. Its %s on our exchange %s gone and the shares are worth nothing%s." % [_abroad(s, "owner"),
				"company" if a == 1 else "%d companies" % a, "is" if a == 1 else "are",
				" (the state held %d)" % b if b > 0 else ""]
		DE.NewsKind.LISTING when s >= CivMoney.BASE:
			t = "%s of %s joined our exchange." % [_firm(s), _abroad(s, "owner")] if b > 0 else \
				"We now trade the money of %s, the %s, and shares of %s." % [_abroad(s, "owner"), _abroad(s, "money"),
				"one of its companies" if a == 1 else "%d of its companies" % a]
		DE.NewsKind.FIRM_BANKRUPT when cause == DE.Cause.FIRE or cause == DE.Cause.RAID:   # rel-fix (Firms.building_gone)
			t = "%s closed: its building %s; %d jobs lost." % [_firm(s), "burned down" if cause == DE.Cause.FIRE else "was destroyed", b]
		DE.NewsKind.FIRM_BANKRUPT:
			t = "%s went bankrupt: %s; %d jobs lost." % [_firm(s), c, b]
		DE.NewsKind.HIRE:
			t = "%d %s hired%s: %s." % [a, _cls(s, a), (" (%d by the state)" % b) if b > 0 else "", c]
		DE.NewsKind.LAYOFF:
			t = "%d %s lost %s: %s." % [a, _cls(s, a), "their job" if a == 1 else "their jobs", c]
		DE.NewsKind.RATE_CHANGE:
			t = "Interest rate %s to %s (was %s): %s." % [_updown(b - a, "raised", "cut"), _pct(b), _pct(a), c]
		DE.NewsKind.TAX_CHANGE:
			t = "%s tax %s to %s%s: %s." % [TAX_WORDS[s] if s >= 0 and s < 4 else "A", _updown(m, "raised", "cut"),
				_pct(a), (" for %s" % _cls(b)) if b >= 0 else "", c]
		DE.NewsKind.POLICY_CHANGE:
			t = _policy_text(s, a, b, cause)
		DE.NewsKind.SHOCK:
			t = "A %s hit the town: %s of capacity for %d days." % [SHOCK_WORDS[a] if a >= 0 and a < SHOCK_WORDS.size() else "shock",
				_pct(m), b]
		DE.NewsKind.CONTRACT_POSTED:
			t = "Contract #%d posted: %s, budget %s (%s)." % [s, _contract(s), _money(a), c]
		DE.NewsKind.CONTRACT_AWARDED:
			t = "%s won contract #%d (%s) for %s." % [_firm(a), s, _contract(s), _money(b)]
		DE.NewsKind.CONTRACT_DONE:
			t = "%s finished contract #%d (%s) and was paid %s." % [_firm(a), s, _contract(s), _money(b)]
		DE.NewsKind.CONTRACT_FAILED:
			if a < 0:
				var nb := ["nobody in the colony makes it", "no producer can deliver it in time",
					"every offer was over the budget (%s)" % c]
				t = "No firm bid on contract #%d (%s): %s." % [s, _contract(s), nb[clampi(b, 0, 2)]]
			elif m > 0:
				t = "Contract #%d (%s) is late: %s pays a %s fee a day; %s." % [s, _contract(s), _firm(a), _pct(m), c]
			else:
				t = "Contract #%d (%s) failed: %s, %s in late fees; the rest goes back out to tender." % [s, _contract(s),
					c, _money(b)]
		DE.NewsKind.LISTING:
			t = "%s listed on the exchange: %d shares at %s." % [_firm(s), a, _money(b)]
		DE.NewsKind.STOCK_MOVE:
			t = "%s shares %s %s to %s: %s." % [_firm(s), _updown(m, "up", "down"), _pct(m), _money(b), c]
		DE.NewsKind.CONTROL_STAKE:
			t = _stake_text(m, a, b, _firm(s))
		DE.NewsKind.PRIVATIZED:
			t = "A public %s was sold to %s for %s." % [_bldg_word(a), _firm(a), _money(b)]
		DE.NewsKind.NATIONALIZED:
			t = "The state bought out %s for %s." % [_firm(s), _money(a)]
		DE.NewsKind.RECESSION:
			t = "Recession: output is %s down on the year: %s." % [_pct(m), c]
		DE.NewsKind.RECOVERY:
			t = "Recovery: output is growing again (%s on the year): %s." % [_pct(m), c]
		DE.NewsKind.INFLATION:
			t = "Inflation is running at %s a year: %s." % [_pct(m), c]
		DE.NewsKind.DEFLATION:
			t = "Prices are falling %s a year: %s." % [_pct(m), c]
		DE.NewsKind.FIN_CRISIS:
			match s:
				0:
					t = "Financial crisis: %s; credit is tight (%s of normal): %s." % [("the bank lost its capital (%s)" % _money(a))
						if a < 0 else "lending dried up", _pct(b), c]
				1:
					t = "Fiscal crisis: the state cannot pay its bills (%s owed, %s of debt): %s." % [_money(a), _money(b), c]
				2:
					t = "The banking crisis is over: credit is flowing again."
				_:
					t = "The fiscal crisis is over: the state pays its bills again."
		DE.NewsKind.MIGRATION:
			if b >= 0 and b < DE.CLS_COUNT and b != s:
				t = "%d %s became %s: %s." % [a, _cls(b, a), _cls_as(s, a), c]
			elif b >= a:
				t = "%d %s moved to town: %s." % [b - a, _cls(s, b - a), c]
			else:
				t = "%d %s left town: %s." % [a - b, _cls(s, a - b), c]
		DE.NewsKind.EXCHANGE_OPEN:
			t = "The stock exchange opened. %s." % ("No company is listed yet" if a <= 0 else "One company is listed" if a == 1 \
				else "%d companies are listed" % a)
		DE.NewsKind.OFFICIAL_HIRED:
			var who: String = String(econ().officials.official_name(s)) if econ() != null else ""
			t = "%s is the new %s, paid %s a day." % [who, _role(s), _money(b)] if who != "" \
				else "A new %s started, paid %s a day." % [_role(s), _money(b)]
		DE.NewsKind.OFFICIAL_FIRED:
			t = "The %s was dismissed; you hold that lever again." % _role(s)
		DE.NewsKind.OFFICIAL_DECISION:
			var ty: String = String(CE.TYPES[a]).trim_prefix("econ_").replace("_", " ") if a >= 0 and a < CE.TYPES.size() else "a lever"
			t = "%s (%s) acted: %s, because of %s." % [_who(s, false), _role(s), ty, c]
		DE.NewsKind.OFFICIAL_CAUGHT:
			t = "The %s was caught skimming: %s seized of %s taken." % [_role(s), _money(a), _money(b)]
		DE.NewsKind.OFFICIAL_OVERRULED:   # v021-edminister: a = overrules in the last few days, b = the number that makes them quit
			t = "You overruled %s (%s); they stay on%s." % [_who(s, false), _role(s),
				(", but will quit if overruled again soon" if a >= b - 1 else (", annoyed" if a >= 2 else ""))]
		DE.NewsKind.OFFICIAL_RESIGNED:
			t = "The %s resigned after being overruled %d times in a few days; you hold that lever again." % [_role(s), a]
		DE.NewsKind.SCHOOL_ORDERED:       # a = 0 school / 1 university, b = children without a seat
			t = "%s (%s) ordered a new %s: %d children have no school seat." % [_who(s, true), _role(s),
				"university" if a == 1 else "school", b]
		DE.NewsKind.DEMOLISHED:           # v0.2.4 LV-C: subject = cell, a = sector, b = level
			t = "An empty %s (level %d) was pulled down: %s." % [_sector(a), maxi(1, b), c]
		DE.NewsKind.FOOD_LOW:             # a = meals in the public store, b = meals it loses a day
			t = "Food is running out: %d meals left%s. Add Works crew places (Government, G): free crew gather food." \
				% [a, (", %d days' worth" % (a / b) if a / b > 1 else ", a day's worth") if b > 0 and a >= b else ""]   # one toast line: 120 characters fit
		DE.NewsKind.INVESTIGATION:
			t = ("The investigation found the %s guilty (evidence %s)." if b == 1 else "The investigation cleared the %s (evidence %s).") \
				% [_role(s), _pct(a)]
		DE.NewsKind.NOTABLE:              # lane notable: the record carries the name, the company and what happened
			t = econ().notables.news_text(a, b)
		_:
			t = "Something changed: %s." % c
	return t

func _policy_text(s: int, a: int, b: int, cause: int) -> String:
	var c := _cause(cause)
	match s:
		POL_BENEFIT:
			return "Unemployment benefit set to %s a day: %s." % [_money(a), c]
		POL_MIN_WAGE:
			return ("The minimum wage was scrapped: %s." % c) if a == 0 else "Minimum wage set to %s a day: %s." % [_money(a), c]
		POL_PUB_WAGE:
			return "Public wages for %s set to %s a day: %s." % [_cls(b), _money(a), c]
		POL_JOBS:
			return "Public jobs at building %d set to %d: %s." % [b, a, c]
		POL_RESERVE:
			return "The state now keeps %d %s in reserve: %s." % [a, _good(DE.good_of_res(b)).to_lower(), c]
		POL_RESERVE_AUTO:
			var good := _good(DE.good_of_res(b)).to_lower()
			return "The state is back to keeping what its rules ask for: %s." % (("no " + good) if a == 0 else "%d %s" % [a, good])
		POL_SUBSIDY:
			return ("The subsidy on %s ended: %s." % [_good(b).to_lower(), c]) if a == 0 \
				else "%s subsidised at %s of sales: %s." % [_good(b), _pct(a), c]
		POL_ZONE:
			return "%d tiles zoned %s: %s." % [a, DE.Z_IDS[b] if b >= 0 and b < DE.Z_IDS.size() else "?", c]
		POL_AUTO_AWARD:
			return ("Contracts now go automatically to the %s bid." % ("best-value" if b == 1 else "cheapest")) if a == 1 \
				else "You now award contracts by hand."
		POL_RATE_AUTO:
			return "The central bank now sets the rate by rule." if a == 1 else "You now set the interest rate."
		POL_PROJECT:
			return ("Building project %d approved." if b == 1 else "Building project %d refused.") % a
		POL_DIRECTIVE:
			return "%s was given a directive: %s." % [_firm(a), Firms.DIR_IDS[b] if b >= 0 and b < Firms.DIR_IDS.size() else "?"]
		POL_ARREARS:
			if a == 0:
				return "The treasury pays %s in full again." % _tag(b)
			return "The treasury could not pay %s of %s: the bank would not lend enough; %s." % [_money(a), _tag(b), c]
		POL_BORROW:
			if a <= 0 and b == 0:
				return "The state paid off its debt."
			if a < 0:
				return "The state is repaying its debt: %s repaid (debt now %s): %s." % [_money(-a), _money(b), c]
			if cause == DE.Cause.DEFICIT:
				return "The state borrowed %s from the bank to cover %s (debt now %s)." % [_money(a), c, _money(b)]
			return "The state borrowed %s from the bank (debt now %s): %s." % [_money(a), _money(b), c]
		POL_RESTRUCTURE:
			return "The state restructured its debt: the bank wrote off %s (debt now %s): %s." % [_money(a), _money(b), c]
		POL_FREIGHT_CAP:
			if a == 0:
				return "The freight price cap was lifted: %s." % c
			if b == 0:
				return "Freight capped at %s a slot: %s." % [_money(a), c]
			return "The freight price cap moved from %s to %s a slot: %s." % [_money(b), _money(a), c]
		POL_FREIGHT_COVER:
			return ("The town now covers its freight lines' losses under the cap: %s." % c) if a == 1 \
				else "Town freight lines that lose money under the cap now pause: %s." % c
		POL_FREIGHT:
			return _freight_text(a, b / 1000000000000, b % 1000000000000, c)
	return "Policy changed: %s." % c

## A carrier company event (freight.EV_*: founded, nationalised, privatised, bankrupt, heir, no heir).
func _freight_text(co: int, ev: int, amt: int, c: String) -> String:
	var e = econ()
	var nm: String = e.freight.company_name(co) if e != null and co >= 0 and co < e.freight.co_acct.size() else "A carrier"
	match ev:
		0:
			return "%s was founded with %s of the owners' money." % [nm, _money(amt)]
		1:
			return "The town nationalised %s for %s: %s." % [nm, _money(amt), c]
		2:
			return "%s bought a town freight line for %s: %s." % [nm, _money(amt), c]
		3:
			return "%s went bankrupt; the town runs its boats now." % nm
		4:
			return "A new head of the family took over %s (generation %d)." % [nm, amt + 1]
		5:
			return "The head of %s died without an heir; the town took the company over." % nm
		6:      # v023-freight4: amt = the port's transport kind
			var fam: String = e.freight.family_name(e.freight.co_fam[co]) if e != null and co >= 0 and co < e.freight.co_fam.size() else "A family"
			return "%s founded %s at the %s." % [fam, nm, String(_DTN.PORT_NAMES.get(amt, "port")).to_lower()]
	return "%s: %s." % [nm, c]

# --- Text helpers ----------------------------------------------------------------------------------------------------

func _cause(c: int) -> String:
	return CAUSE_WORDS[c] if c >= 0 and c < CAUSE_WORDS.size() else "no single cause"

func _pct(bp: int) -> String:
	var x := absi(bp)
	if x >= 1000 or x % 100 == 0:
		return "%d%%" % ((x + 50) / 100)
	return "%d.%d%%" % [x / 100, (x % 100) / 10]

func _updown(v: int, up: String, down: String) -> String:
	return up if v >= 0 else down

func _money(m: int) -> String:
	var e = econ()
	return e.currency.format(m) if e != null else str(m)

func _good(g: int) -> String:
	return DE.GOOD_NAMES[g] if g >= 0 and g < DE.G else "Goods"

## The class word for n people (n == 1: the singular; the default reads as a group: "wages for labourers").
static func _cls(c: int, n := 2) -> String:
	if c < 0 or c >= CLS_WORDS.size():
		return "person" if n == 1 else "people"
	return CLS_ONE[c] if n == 1 else CLS_WORDS[c]

## What n people became: "a professional" / "an owner" for one, the plural for more.
static func _cls_as(c: int, n: int) -> String:
	var w := _cls(c, n)
	if n != 1:
		return w
	return ("an " if "aeiou".contains(w.left(1)) else "a ") + w

## A company abroad: its civilisation ("owner") or that civilisation's currency ("money").
func _abroad(fid: int, what: String) -> String:
	var e = econ()
	var row: Dictionary = e.exchange.foreign_row(fid) if e != null else {}
	if what == "owner":
		return String(row.get("owner", "A civilization"))
	var k: int = e.fx.ids.find(String(row.get("cur", ""))) if e != null else -1
	return String(e.fx.names[k]) if k >= 0 else "money"

func _firm(fid: int) -> String:
	var e = econ()
	if e != null and fid >= CivMoney.BASE:
		return String(e.exchange.foreign_row(fid).get("name", "A company abroad"))
	return String(e.firms.name_of(fid)) if e != null and fid >= 0 else "A company"

func _sector(si: int) -> String:
	return bldg_word(String(DE.SECTORS[si].kind)) if si >= 0 and si < DE.SECTORS.size() else "business"

## look-fix: what a building kind is called after "a new" / "an empty": the kinds that name a job or a mass noun
## ("a new housing", "a new weaver") get the building's word, the rest read right as they are.
const BLDG_WORDS := {"housing": "block of homes", "woodcutter": "woodcutter's camp", "forager": "forager's hut",
	"butcher": "butcher's shop", "weaver": "weaver's shop", "mason": "mason's yard", "builder": "builder's yard",
	"mill": "flour mill", "mine": "iron mine"}

static func bldg_word(kind: String) -> String:
	return String(BLDG_WORDS.get(kind, kind.replace("_", " ")))

## look-fix: a deal in a company's shares (m = the change of the state's part, a = its part now, b = paid, below 0 = got).
func _stake_text(m: int, a: int, b: int, firm: String) -> String:
	if b < 0:
		return "The state sold its shares in %s for %s." % [firm, _money(-b)] if a <= 0 \
			else "The state sold shares in %s for %s and still holds %s." % [firm, _money(-b), _pct(a)]
	if b > 0:
		return "The state bought shares in %s for %s and now holds %s." % [firm, _money(b), _pct(a)]
	return "The state no longer holds shares in %s." % firm if a <= 0 and m < 0 \
		else "The state now holds %s of %s." % [_pct(a), firm]

func _bldg_word(fid: int) -> String:
	var e = econ()
	if e != null and fid >= 0 and fid < int(e.firms.n):
		return _sector(int(e.firms.kind[fid]))
	return "building"

func _role(r: int) -> String:
	return String(DE.ROLES[r].name).to_lower() if r >= 0 and r < DE.ROLES.size() else "official"

func _who(r: int, cap: bool) -> String:
	var e = econ()
	var n: String = String(e.officials.official_name(r)) if e != null else ""
	if n != "":
		return n
	return "A new official" if cap else "The " + _role(r)

func _tag(t: int) -> String:
	match t:
		DE.Tag.WAGE_PUBLIC:
			return "public wages"
		DE.Tag.BENEFIT:
			return "unemployment benefits"
		DE.Tag.CONTRACT_PAY:
			return "contract payments"
		DE.Tag.STATE_BUY:
			return "reserve purchases"
		DE.Tag.SUBSIDY:
			return "subsidies"
		DE.Tag.INTEREST_LOAN:
			return "interest on its bonds"
	return String(DE.TAG_IDS[t]).replace("_", " ") if t >= 0 and t < DE.TAG_IDS.size() else "its bills"

## "40 planks" / "a new sawmill" for contract cid (or "#cid" once it is gone from the list).
func _contract(cid: int) -> String:
	var e = econ()
	if e == null:
		return "#%d" % cid
	for it in e.contracts.items:
		if int(it.cid) == cid:
			var sp: Dictionary = it.spec
			if String(sp.get("kind", "")) == "supply":
				return "%d %s" % [int(sp.get("qty", 0)), _good(DE.good(String(sp.get("good", "")))).to_lower()]
			return "a new %s" % bldg_word(String(sp.get("bkind", "building")))
	return "an old contract"
