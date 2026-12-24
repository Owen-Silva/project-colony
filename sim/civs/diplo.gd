extends RefCounted
## Dealing with the planet's own civilizations (lane civs-c1, plan stage 6 wave C1; net/MP_CONTRACT.md "Civ diplomacy").
## Rules only: the screen is a later lane. Owned by the Sim (sim.diplo), null until the first valid "diplo" command, so
## a world without diplomacy is neither saved nor hashed differently.
##
## STANDING: -100..100 per (civ, player). Once per civ day it moves DRIFT points towards what your dealings are worth
##   (aim_of): trade done in the last TRADE_DAYS, agreements in force, how near you live, how big you are next to them,
##   and the word you broke. Breaking a term takes it down at once. A pair with no row yet (nobody wrote to anybody)
##   reads aim_of directly: a pure function of the world.
## PAPERS: an agreement is one paper with 1..MAX_TERMS terms, an end date or none, and a renew mark. One open paper per
##   (civ, player). You offer: the civ answers after ANSWER_TICKS (signs, declines, or counters with changed terms and a
##   reason code). A counter is a new paper linked by prev / next, as deals do. Civs also write first now and then, only
##   to a player who has used diplomacy before.
## TERMS: [kind, side, n, res], side 0 = you give or do it, 1 = the civ does:
##   trade    side's prices are n % better for the other one (n 5..25)
##   tariff   side takes a duty of n % on what the other one sells it (0 = promises to take none)
##   embargo  side stops trading with civ n
##   map      side shares its map: n 0 = one copy, 1 = every day until the end
##   peace    non-aggression, both ways (side 0)
##   ally     alliance, both ways (side 0): peace, and the ally stops trading with a civ at war with you
##   tribute  side pays n units of res every civ day
## BREAKING costs standing by the weight of the term, the civ's temper, its size next to yours and the time left. The
##   grudge it leaves fades one point a day and sets what the civ does: a duty, an embargo, its agreements with you
##   cancelled, then a warning, and one civ day later war. Only a grudge leads there, and only you can cause one. War is
##   a flag and a News line in this version: no civ attacks (wave E).
## MP: ints only, no dice, ids and rows ascending. Every player has rows and papers of their own.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const Trade = preload("res://sim/trade.gd")
const Explore = preload("res://sim/explore.gd")

const OPS := ["offer", "counter", "accept", "decline", "break", "war"]
const KINDS := ["trade", "tariff", "embargo", "map", "peace", "ally", "tribute", "town"]
enum { TRADE, TARIFF, EMBARGO, MAP, PEACE, ALLY, TRIBUTE, TOWN }     # TOWN: you give back a town of theirs you hold (n = settlement id)
## What a tribute may be paid in (the goods couriers carry between players).
const PAY := ["logs", "stone", "food", "wheat", "wool", "meat", "bread", "coal", "iron_ore"]
const STATES := ["waiting", "offered", "signed", "countered", "declined", "lapsed", "ended", "broken", "done"]
## Why a civ answered as it did, or why a paper ended. "" = no reason.
const REASONS := ["", "ok", "trust", "little", "anger", "war", "cant", "long", "more", "gone", "unpaid", "over", "town"]

const DAY := Defs.DAY_TICKS
const FAR := 1 << 62
const MAX_ID := 1 << 40
const MAX_TERMS := 6
const MAX_DAYS := 120
const MAX_ROUNDS := 3                 # counters a civ writes in one thread before it says yes or no
const ANSWER_TICKS := DAY / 4         # a civ thinks a quarter of a day over an offer
const OPEN_DAYS := 3                  # its own offers and counters stay open this long
const SOON_TICKS := 2 * DAY           # "ends in 2 days"
const KEEP := 12                      # closed papers kept per player
const TRADE_PCT_MIN := 5
const TRADE_PCT_MAX := 25
const TARIFF_MAX := 50
const TRIBUTE_MAX := 40               # units a civ day

const DRIFT := 2                      # points a civ day
const TRADE_DAYS := 10
const WEIGHT := [8, 6, 10, 5, 25, 35, 12, 0]            # breaking a term, by kind
const TEMPER_PCT := [80, 100, 130]                   # easygoing, fair, proud
const TEMPERS := ["easygoing", "fair", "proud"]
const TEMPER_ASK := [0, 2, 5]                        # what an offer must be worth to it
const DUTY_AT := 10                   # grudge from which it takes a duty of (grudge) %, up to DUTY_MAX
const DUTY_MAX := 40
const EMBARGO_AT := 25                # it stops trading with you ...
const EMBARGO_OFF := 15               # ... until the grudge is down here
const CANCEL_AT := 40                 # it cancels what it signed with you
const WAR_AT := 60                    # it warns you; a civ day later war, if the grudge is still WAR_KEEP
const WAR_KEEP := 55
const WAR_STANDING := -40
const PEACE_GRUDGE := 30              # signing peace leaves at most this much
const TRUCE_DAYS := 5                 # after peace neither side can go to war for this long, whatever the grudge
const HERE_ASK := 4                   # peace costs this much more while their soldiers are at your town ...
const ROBBED_PER := 20                # ... and a point for so many goods they took, up to
const ROBBED_ASK := 3
const LOST_ASK := 6                   # ... and this much less with a whole host dead (a part of it: that part)
const WEARY_PER := 10                 # ... and a point less for so much weariness
const WAR_ASK_MAX := TRIBUTE_MAX * 20 / 60           # never dearer than 40 food a day
const WEARY_ASKS := 100               # a civ this tired of a war asks for peace itself ...
const PEACE_AGAIN_DAYS := 6           # ... and again so many days later
const PEACE_DAYS := 10                # for so long
const BEATEN_PAY := 20                # what a beaten civ offers a day, if it has that
const MISS_MAX := 2                   # tribute days missed in a row before it counts as broken
const IDEA_DAYS := 6                  # a civ writes first at most this often
const MAP_PAD := 64                   # tiles round its own land a civ's map shows ...
const MAP_PAD_TECH := 16              # ... more per tech tier
const MAP_PAD_DAY := 8                # ... and an ongoing share grows with what they explore, up to
const MAP_PAD_GROW := 120

const DECLARE_HIT := 30                # declaring war (war-l4): what it costs with that civ ...
const HOME_HIT := 3                    # a house torn down in a fight for a town: what it costs with that civ ...
const HOME_WORD := 2                   # ... and with every other civ you know
const DECLARE_WORD := 10               # ... with every other civ you know, at once ...
const DECLARE_HEARD := 20              # ... and how long they talk about it (word, a point a day)
const HOST_HERE := 3                  # civ_war.gd St.HERE (that file preloads this one)

# --- State (saved, hashed) ---------------------------------------------------------------------
var next_id := 1
var papers: Array = []                # id order: {id, civ, pid, state, by, made, at, until, start, days, renew, round,
									  #   why, soon, prev, next, terms}
var rows := {}                        # civ * 8 + pid -> [ST, GRUDGE, DUTY, EMB, WARN, WAR, MAPT, MISS, IDEA]
enum { ST, GRUDGE, DUTY, EMB, WARN, WAR, MAPT, MISS, IDEA, ROW_N }
var word: Array = [0, 0, 0, 0, 0, 0, 0, 0]           # per pid: broken word every civ has heard of
var truce := {}                       # civ * 8 + pid -> the tick this peace stops holding by itself (saved and hashed only when
									  #   there is one)
var decl := {}                        # civ * 8 + pid -> the tick the war this player declared starts (war-l4; as truce: only when used)
var opened := 0                       # bit per pid: has sent a valid command

# --- Derived (never saved) ---------------------------------------------------------------------
var next_due := FAR
var wars := 0                         # bit civ * 6 + pid: at war (sim._rel_sync rebuilds the army tables when it moves)
var version := 0                      # bumped on any change (the screen)

const T_BAD := "That isn't an agreement."   # rel-fix-net 2: a command that can not be read (as Deals.T_BAD)

# --- The wire ----------------------------------------------------------------------------------

## The command with only its known keys, every one type-checked ({} = drop it). The host's gate and the sim read this.
static func read(cmd: Dictionary) -> Dictionary:
	var op = cmd.get("op")
	if typeof(op) != TYPE_STRING or not OPS.has(op):
		return {}
	var c := {"type": "diplo", "op": op}
	if op == "offer" or op == "war":
		if not _int_in(cmd.get("civ"), 0, 63):
			return {}
		c["civ"] = int(cmd["civ"])
	else:
		if not _int_in(cmd.get("id"), 1, MAX_ID):
			return {}
		c["id"] = int(cmd["id"])
	if op == "break":
		if not _int_in(cmd.get("term", -1), -1, MAX_TERMS - 1):
			return {}
		c["term"] = int(cmd.get("term", -1))
	if op != "offer" and op != "counter":
		return c
	if not _int_in(cmd.get("days", 0), 0, MAX_DAYS):
		return {}
	c["days"] = int(cmd.get("days", 0))
	var rn = cmd.get("renew", 0)
	if typeof(rn) == TYPE_BOOL:
		rn = 1 if rn else 0
	if not _int_in(rn, 0, 1):
		return {}
	c["renew"] = int(rn)
	var raw = cmd.get("terms")
	if typeof(raw) != TYPE_ARRAY or (raw as Array).is_empty() or (raw as Array).size() > MAX_TERMS:
		return {}
	var ts: Array = []
	for e in raw:
		var q := _read_term(e)
		if q.is_empty():
			return {}
		ts.append(term_dict(q))
	c["terms"] = ts
	return c

## One wire term {"k", "s", "n", "res"} as [kind, side, n, res index in PAY or -1]; [] = not a term.
static func _read_term(e) -> Array:
	if typeof(e) != TYPE_DICTIONARY:
		return []
	var ks = e.get("k")
	if typeof(ks) != TYPE_STRING or not KINDS.has(ks) or not _int_in(e.get("s", 0), 0, 1):
		return []
	var k := KINDS.find(ks)
	var s := int(e.get("s", 0))
	var lo := 0
	var hi := 0
	match k:
		TRADE:
			lo = TRADE_PCT_MIN
			hi = TRADE_PCT_MAX
		TARIFF: hi = TARIFF_MAX
		EMBARGO: hi = 63
		TOWN:
			hi = 65535
			s = 0
		MAP: hi = 1
		TRIBUTE:
			lo = 1
			hi = TRIBUTE_MAX
	var n = e.get("n", 0)
	if not _int_in(n, lo, hi):
		return []
	var r := -1
	if k == TRIBUTE:
		var rs = e.get("res")
		if typeof(rs) != TYPE_STRING or not PAY.has(rs):
			return []
		r = PAY.find(rs)
	return [k, 0 if k == PEACE or k == ALLY else s, int(n), r]

static func term_dict(q: Array) -> Dictionary:
	var d := {"k": KINDS[int(q[0])], "s": int(q[1]), "n": int(q[2])}
	if int(q[3]) >= 0:
		d["res"] = PAY[int(q[3])]
	return d

static func _int_in(v, lo: int, hi: int) -> bool:
	if typeof(v) == TYPE_FLOAT:
		return is_finite(v) and v == floorf(v) and v >= float(lo) and v <= float(hi)
	return typeof(v) == TYPE_INT and v >= lo and v <= hi

static func _res(q: Array) -> int:
	return Defs.RES_NAMES.find(String(PAY[int(q[3])]).replace("_", " ")) if int(q[3]) >= 0 else -1

# --- Read API ----------------------------------------------------------------------------------

## -100..100. Works in every world: with no row, what the two of you are worth to each other now.
func standing(cid: int, pid: int, sim = null) -> int:
	var w = rows.get(cid * 8 + pid)
	return int(w[ST]) if w != null else (0 if sim == null else aim_of(sim, cid, pid, 0, 0))

## The same for a world whose sim.diplo may still be null.
static func standing_of(sim, cid: int, pid: int) -> int:
	return sim.diplo.standing(cid, pid, sim) if sim.diplo != null else aim_of(sim, cid, pid, 0, 0)

## At war (faction ids, either order). Civ against civ: never in this version.
func war(fa: int, fb: int) -> bool:
	return wars != 0 and at_war(wars, fa, fb)

## The same in a set of war bits (sim.gd _wars_on: those that are fought now, with the risings of held_towns.gd).
static func at_war(bits: int, fa: int, fb: int) -> bool:
	var a := AD.civ_of(fa)
	var b := AD.civ_of(fb)
	var p := AD.faction_pid(fb if a >= 0 else fa)
	var c := a if a >= 0 else b
	return c >= 0 and p >= 0 and bits & _bit(c, p) != 0

## The wars of one player in a set of war bits.
static func wars_of(bits: int, pid: int) -> int:
	var out := 0
	for cid in AD.CIVS_MAX:
		out |= bits & _bit(cid, pid)
	return out

static func _bit(cid: int, pid: int) -> int:
	return 1 << (cid * 6 + pid)

## A word for a standing.
static func standing_word(v: int) -> String:
	if v <= -60: return "hostile"
	if v <= -25: return "cold"
	if v < 15: return "neutral"
	if v < 45: return "friendly"
	return "close"

static func reason_text(code: String) -> String:
	return {"ok": "The terms suit them.", "trust": "They do not trust you enough for that yet.",
		"little": "It is not worth it to them.", "anger": "They are too angry with you.",
		"war": "You are at war. Offer peace first.", "cant": "They do not have that to give.",
		"long": "They want an end date that comes sooner.", "more": "They want more for it.",
		"gone": "They are gone.", "unpaid": "The tribute was not paid.", "over": "It reached its end date.",
		"town": "That town is not yours to give any more."}.get(code, "")

## 0 easygoing, 1 fair, 2 proud. Fixed for a civ's whole life (from where its capital stands).
static func temper(sim, cid: int) -> int:
	if sim.civs == null or not sim.civs.civs.has(cid):
		return 1
	var cap: Dictionary = sim.civs.sets[int(sim.civs.civs[cid].capital)]
	return posmod(int(cap.x) * 31 + int(cap.y) * 17 + cid * 7, 3)

func paper(id: int) -> Dictionary:
	for d in papers:
		if int(d.id) == id:
			return d
	return {}

static func is_open(d: Dictionary) -> bool:
	return String(d.state) == "waiting" or String(d.state) == "offered"

## The paper on the table between a civ and a player ({} = none).
func open_paper(cid: int, pid: int) -> Dictionary:
	for d in papers:
		if int(d.civ) == cid and int(d.pid) == pid and is_open(d):
			return d
	return {}

## Papers of a player, oldest first (state "" = all, cid -1 = every civ).
func papers_of(pid: int, state := "", cid := -1) -> Array:
	return papers.filter(func(d): return int(d.pid) == pid and (state == "" or String(d.state) == state) and (cid < 0 or int(d.civ) == cid))

## Everything the screen shows about one met civ ({} = not met: an unmet civ is never named).
func summary(sim, cid: int, pid: int) -> Dictionary:
	var p = sim.player(pid)
	if p == null or p.trade == null or not p.trade.is_met(cid):
		return {}
	var w: Array = rows.get(cid * 8 + pid, _new_row(0))
	var st := standing(cid, pid, sim)
	return {"civ": cid, "standing": st, "word": standing_word(st), "temper": TEMPERS[temper(sim, cid)], "grudge": int(w[GRUDGE]),
		"duty": duty_of(cid, pid), "embargo": int(w[EMB]) == 1, "war": int(w[WAR]) == 1,
		"war_in": maxi(0, int(w[WARN]) + DAY - int(sim.tick)) if int(w[WARN]) > 0 and int(w[WAR]) == 0 else 0,
		"war_mine": maxi(1, int(decl[cid * 8 + pid]) - int(sim.tick)) if decl.has(cid * 8 + pid) else 0,
		"open": open_paper(cid, pid), "signed": papers_of(pid, "signed", cid)}

## Ticks until the answer (an open paper) or the end (a signed one), -1 = no end date.
static func left(d: Dictionary, t: int) -> int:
	if is_open(d):
		return maxi(0, int(d.at) - t)
	return -1 if int(d.until) >= FAR else maxi(0, int(d.until) - t)

## Breaking term i takes the whole paper with it: it is what you give (or the peace itself), and something you get for it
## is on the same paper. Nobody drops the price and keeps the prize.
static func breaks_all(d: Dictionary, i: int) -> bool:
	var ts: Array = d.terms
	if i < 0 or ts.size() < 2 or int(ts[i][1]) != 0:
		return i < 0 or ts.size() < 2
	var pact := int(ts[i][0]) == PEACE or int(ts[i][0]) == ALLY
	for j in ts.size():
		if j != i and not _spent(ts[j]) and (int(ts[j][1]) == 1 or not pact and (int(ts[j][0]) == PEACE or int(ts[j][0]) == ALLY)):
			return true
	return false

## Breaking term i (-1 = all) ends the peace this paper holds.
static func ends_peace(d: Dictionary, i := -1) -> bool:
	if breaks_all(d, i):
		return _keeps_peace(d)
	var rest: Array = (d.terms as Array).duplicate()
	rest.remove_at(i)
	return _keeps_peace(d) and not _keeps_peace({"terms": rest})

## Standing it would cost to break term i of a signed paper now (-1 = all of it).
func break_cost(sim, d: Dictionary, i := -1) -> int:
	var sum := 0
	if breaks_all(d, i):
		i = -1
	for j in (d.terms as Array).size():
		if (i < 0 or i == j) and not _spent(d.terms[j]):
			sum += int(WEIGHT[int(d.terms[j][0])])
	var cid := int(d.civ)
	var p = sim.player(int(d.pid))
	var mine: int = maxi(1, p.colony.population()) if p != null and p.colony != null else 1
	var size := clampi(75 + 25 * sim.civs.life.pop_of(cid) / mine, 75, 150)      # a big civ takes it harder
	var rest := 100
	if int(d.until) < FAR:
		rest = 50 + 50 * left(d, sim.tick) / maxi(1, int(d.until) - int(d.start))
	return sum * int(TEMPER_PCT[temper(sim, cid)]) / 100 * size / 100 * mini(100, rest) / 100

## A one-time map copy and a town are over the moment they are handed over.
static func _spent(q: Array) -> bool:
	return int(q[0]) == TOWN or (int(q[0]) == MAP and int(q[2]) == 0)

## Why player pid can't send this offer ("" = they can). cmd as built by Commands.diplo_offer / diplo_counter.
static func offer_refusal(sim, pid: int, cmd: Dictionary) -> String:
	var c := read(cmd)
	if c.is_empty() or (c.op != "offer" and c.op != "counter"):
		return "That is not an offer."
	var dip = sim.diplo
	var old: Dictionary = {}
	var cid := int(c.get("civ", -1))
	if c.op == "counter":
		old = dip.paper(int(c.id)) if dip != null else {}
		if old.is_empty() or int(old.pid) != pid or String(old.state) != "offered" or _over(sim, old):
			return "That offer is no longer open."
		cid = int(old.civ)
	var p = sim.player(pid)
	if p == null or p.colony == null or p.trade == null:
		return "You have no colony."
	if sim.civs == null or not sim.civs.civs.has(cid) or not p.trade.is_met(cid):
		return "You have not met them yet."
	var nm: String = Trade.civ_name(sim, cid)
	if not sim.civs.life.alive(cid):
		return nm + " is gone."
	if c.op == "offer" and dip != null and not dip.open_paper(cid, pid).is_empty():
		return "There is already an offer between you and " + nm + "."
	var seen := {}
	for e in c.terms:
		var q := _read_term(e)
		var key := "%d %d %d" % [q[0], q[1], q[2] if q[0] == EMBARGO or q[0] == TOWN else q[3]]
		if seen.has(key):
			return "The same term is in there twice."
		seen[key] = true
		if int(q[0]) == EMBARGO and (int(q[2]) == cid or not p.trade.is_met(int(q[2]))):
			return "Pick another civilization you have met."
		if int(q[0]) == TOWN and not sim.held_towns.can_give(pid, cid, int(q[2])):
			return "You can not give them that town now."
		if dip != null and dip._has_term(cid, pid, q):
			return "You already have that agreement with " + nm + "."
	if seen.has("%d 0 -1" % PEACE) and seen.has("%d 0 -1" % ALLY):
		return "An alliance already includes peace."
	return ""

## A civ's offer in its last tick: step() ends it later in this one.
static func _over(sim, d: Dictionary) -> bool:
	return String(d.state) == "offered" and int(sim.tick) >= int(d.at)

## The same for accept / decline / break.
static func answer_refusal(sim, pid: int, cmd: Dictionary) -> String:
	var c := read(cmd)
	var d: Dictionary = sim.diplo.paper(int(c.get("id", 0))) if sim.diplo != null and not c.is_empty() else {}
	if d.is_empty() or int(d.pid) != pid or _over(sim, d):
		return "That offer is no longer open."
	match String(c.op):
		"accept":
			if String(d.state) != "offered":
				return "That offer is no longer open."
			for q in d.terms:
				if int(q[0]) == TOWN and not sim.held_towns.can_give(pid, int(d.civ), int(q[2])):
					return reason_text("town")
			return ""
		"decline":
			return "" if is_open(d) or (String(d.state) == "signed" and int(d.renew) == 1) else "That offer is no longer open."
		"break":
			return "" if String(d.state) == "signed" and int(c.term) < (d.terms as Array).size() else "That agreement is over."
	return "That is not an answer."

func _has_term(cid: int, pid: int, q: Array) -> bool:
	for d in papers:
		if int(d.civ) != cid or int(d.pid) != pid or String(d.state) != "signed":
			continue
		for o in d.terms:
			if o[0] == q[0] and o[1] == q[1] and not _spent(o) and (int(q[0]) != EMBARGO or o[2] == q[2]) and o[3] == q[3]:
				return true
	return false

# --- Read by trade -----------------------------------------------------------------------------

## No caravans between this civ and this player: war, its embargo, or your word to another civ.
func barred(cid: int, pid: int) -> bool:
	var w = rows.get(cid * 8 + pid)
	if w != null and (int(w[WAR]) == 1 or int(w[EMB]) == 1):
		return true
	for d in papers:
		if int(d.pid) == pid and String(d.state) == "signed":
			for q in d.terms:
				if int(q[0]) == EMBARGO and int(q[1]) == 0 and int(q[2]) == cid:
					return true
	return false

## The duty (%) the civ takes on your goods now: what you agreed, else what it decided.
func duty_of(cid: int, pid: int) -> int:
	var w = rows.get(cid * 8 + pid)
	var n := int(w[DUTY]) if w != null else 0
	for d in papers:
		if int(d.civ) == cid and int(d.pid) == pid and String(d.state) == "signed":
			for q in d.terms:
				if int(q[0]) == TARIFF and int(q[1]) == 1:
					n = int(q[2])
	return n

## [what you pay, what you are paid] in % of the usual price.
func price_pct(cid: int, pid: int) -> Array:
	var buy := 100
	var sell := 100 - duty_of(cid, pid)
	for d in papers:
		if int(d.civ) != cid or int(d.pid) != pid or String(d.state) != "signed":
			continue
		for q in d.terms:
			var n := int(q[2])
			if int(q[0]) == TRADE:
				buy += -n if int(q[1]) == 1 else n
				sell += n if int(q[1]) == 1 else -n
			elif int(q[0]) == TARIFF and int(q[1]) == 0:
				buy -= n
	return [clampi(buy, 40, 160), clampi(sell, 40, 160)]

# --- Standing ----------------------------------------------------------------------------------

## Where a civ's opinion of a player is heading.
static func aim_of(sim, cid: int, pid: int, grudge: int, heard: int) -> int:
	var p = sim.player(pid)
	if p == null or p.colony == null or p.trade == null or sim.civs == null or not sim.civs.civs.has(cid) or not p.trade.is_met(cid):
		return 0
	var v := 0
	var t: int = sim.tick
	var swaps := 0
	var cents := 0
	for d in p.trade.deals:
		if int(d.civ) != cid or t - int(d.tick) > TRADE_DAYS * DAY:
			continue
		swaps += 1
		var pr: Dictionary = d.get("prices", {})
		for r in d.got:
			cents += int(d.got[r]) * int(pr.get(r, 0))
		for r in d.gave:
			cents += int(d.gave[r]) * int(pr.get(r, 0))
	v += mini(30, 4 * swaps + cents / 1000)
	v += mini(10, (t - int(p.trade.met[cid][0])) / (3 * DAY))                     # they get used to you
	var land: Array = sim.civs.civs[cid].territory
	var gap := Trade.road_tiles(Vector2i(int(land[0]), int(land[1])), p.colony.home) - int(land[2])
	v -= 10 if gap < 400 else (5 if gap < 800 else 0)                              # close neighbours rub
	var size: int = p.colony.population() * 100 / maxi(1, sim.civs.life.pop_of(cid))
	v -= 8 if size >= 200 else (3 if size >= 120 else 0)                           # they fear a bigger neighbour
	if size < 10:
		v -= 4                                                                     # they hardly notice a small one
	if sim.diplo != null:
		var held := 0
		for d in sim.diplo.papers:
			if int(d.civ) == cid and int(d.pid) == pid and String(d.state) == "signed":
				for q in d.terms:
					held += 0 if _spent(q) else (20 if int(q[0]) == ALLY else (8 if int(q[0]) == PEACE else 4))
		v += mini(40, held)
	return clampi(v - grudge - heard / 2, -100, 100)

static func _new_row(st: int) -> Array:
	return [st, 0, 0, 0, 0, 0, -1, 0, 0]

## The pair's row, made on the player's first word (or when they meet a new civ later).
func _row(sim, cid: int, pid: int) -> Array:
	var key := cid * 8 + pid
	if not rows.has(key):
		var w := _new_row(aim_of(sim, cid, pid, 0, int(word[pid])))
		w[IDEA] = int(sim.tick)
		rows[key] = w
	return rows[key]

func _add_standing(w: Array, v: int) -> void:
	w[ST] = clampi(int(w[ST]) + v, -100, 100)

# --- Commands ----------------------------------------------------------------------------------

## Sim._apply "diplo". Every refusal is one event to pid and changes nothing.
func apply(sim, pid: int, cmd: Dictionary) -> void:
	var c := read(cmd)
	if c.is_empty():
		sim.event(T_BAD, pid)
		return
	var op := String(c.op)
	var no := declare_refusal(sim, pid, int(c.civ)) if op == "war" else (
		offer_refusal(sim, pid, c) if op == "offer" or op == "counter" else answer_refusal(sim, pid, c))
	if no != "":
		sim.event(no, pid)
		return
	var t: int = sim.tick
	opened |= 1 << pid
	if op == "war":
		_declare(sim, int(c.civ), pid, t)
	elif op == "offer" or op == "counter":
		var ts: Array = []
		for e in c.terms:
			ts.append(_read_term(e))
		var old: Dictionary = paper(int(c.id)) if op == "counter" else {}
		var cid := int(old.civ) if op == "counter" else int(c.civ)
		_row(sim, cid, pid)
		_write(cid, pid, 0, "waiting", t, t + ANSWER_TICKS, ts, int(c.days), int(c.renew), "", old)
		sim.event("Your offer is with %s. They will answer soon." % Trade.civ_name(sim, cid), pid)
	else:
		var d := paper(int(c.id))
		var cid := int(d.civ)
		match op:
			"accept":
				_sign(sim, d, t)
			"decline":
				if String(d.state) == "signed":                       # signed already: it just won't be renewed
					d.renew = 0
					sim.event("Your agreement with %s will end on its date." % Trade.civ_name(sim, cid), pid)
				else:
					_close(d, "declined", "")
					_tell(sim, cid, pid, ("You took back your offer to %s." if int(d.by) == 0 else
						"You turned down the offer from %s.") % Trade.civ_name(sim, cid))
			"break":
				_break(sim, d, int(c.term), "")
	_after(sim, t)

## Why this player can't declare war on this civ now ("" = he can). The desk shows it.
static func declare_refusal(sim, pid: int, cid: int) -> String:
	var p = sim.player(pid)
	if p == null or p.colony == null or p.trade == null:
		return "You have no colony."
	if int(sim.difficulty) == Defs.Difficulty.PEACEFUL:
		return "There are no wars in a Peaceful world."
	if sim.civs == null or not sim.civs.civs.has(cid) or not p.trade.is_met(cid):
		return "You have not met them yet."
	var nm: String = Trade.civ_name(sim, cid)
	if not sim.civs.life.alive(cid):
		return nm + " is gone."
	var dip = sim.diplo
	if dip == null:
		return ""
	var w: Array = dip.rows.get(cid * 8 + pid, _new_row(0))
	if int(w[WAR]) == 1:
		return "You are at war with %s already." % nm
	if int(w[WARN]) > 0 or dip.decl.has(cid * 8 + pid):
		return "A war with %s is about to start already." % nm
	if dip.at_peace(cid, pid):
		return "You signed peace with %s. End that agreement first." % nm
	if int(dip.truce.get(cid * 8 + pid, 0)) > int(sim.tick):
		return "Your last war with %s just ended. You can start a new one in %d days." % [nm,
			(int(dip.truce[cid * 8 + pid]) - int(sim.tick) + DAY - 1) / DAY]
	return ""

## What declaring war on cid costs with everybody you know: [[civ, standing now, standing after], ...], cid first.
static func declare_cost(sim, pid: int, cid: int) -> Array:
	var out: Array = []
	var p = sim.player(pid)
	if p == null or p.trade == null or sim.civs == null:
		return out
	for k in [cid] + sim.civs.civ_ids().filter(func(e): return e != cid):
		if p.trade.is_met(k) and sim.civs.life.alive(k):
			var now := standing_of(sim, k, pid)
			out.append([k, now, clampi(now - (DECLARE_HIT if k == cid else DECLARE_WORD), -100, 100)])
	return out

func _declare(sim, cid: int, pid: int, t: int) -> void:
	for e in declare_cost(sim, pid, cid):
		_row(sim, int(e[0]), pid)[ST] = int(e[2])
	word[pid] = mini(100, int(word[pid]) + DECLARE_HEARD)
	var w := _row(sim, cid, pid)
	w[GRUDGE] = maxi(int(w[GRUDGE]), WAR_AT)
	decl[cid * 8 + pid] = t + DAY
	_tell(sim, cid, pid, "You declared war on %s. It starts in a day." % Trade.civ_name(sim, cid))
	_act_on_grudge(sim, cid, pid, w)

## Soldiers of `pid` tore down a house in a town of `cid` (town_fight.gd): everybody he knows thinks less of him.
func home_broken(sim, cid: int, pid: int) -> void:
	var p = sim.player(pid)
	if p == null or p.trade == null:
		return
	for k in sim.civs.civ_ids():
		if p.trade.is_met(k) and sim.civs.life.alive(k):
			var w := _row(sim, k, pid)
			w[ST] = clampi(standing_of(sim, k, pid) - (HOME_HIT if k == cid else HOME_WORD), -100, 100)

## The civ is no more: every paper and war of it with this player ends.
func _gone(sim, cid: int, pid: int) -> void:
	var w := _row(sim, cid, pid)
	for d in papers.duplicate():
		if int(d.civ) == cid and int(d.pid) == pid and (is_open(d) or String(d.state) == "signed"):
			_close(d, "ended", "gone")
			_tell(sim, cid, pid, "%s fell, and your agreement with them ended." % Trade.civ_name(sim, cid))
	w[WAR] = 0
	w[WARN] = 0
	w[EMB] = 0
	w[DUTY] = 0
	truce.erase(cid * 8 + pid)
	decl.erase(cid * 8 + pid)

## held_towns.gd: its last towns were taken. For everybody at once, not a day later.
func civ_gone(sim, cid: int) -> void:
	for p in sim.players:
		if rows.has(cid * 8 + p.pid):
			_gone(sim, cid, p.pid)
	_after(sim, sim.tick)

## The day of notice is over.
func _declared(sim, t: int) -> void:
	for key in _decl_keys():
		if t < int(decl[key]):
			continue
		decl.erase(key)
		var cid: int = key / 8
		if sim.civs == null or not sim.civs.life.alive(cid):
			continue
		var w := _row(sim, cid, key % 8)
		w[WAR] = 1
		w[WARN] = 0
		w[GRUDGE] = maxi(int(w[GRUDGE]), WAR_AT)
		_tell(sim, cid, key % 8, "You are at war with %s now. Your soldiers may attack their town." % Trade.civ_name(sim, cid))

## A new paper, linked behind `old` when it answers one.
func _write(cid: int, pid: int, by: int, state: String, t: int, at: int, ts: Array, days: int, renew: int, why: String, old: Dictionary) -> Dictionary:
	var lasting := false
	for q in ts:
		lasting = lasting or not _spent(q)
	var d := {"id": next_id, "civ": cid, "pid": pid, "state": state, "by": by, "made": t, "at": at, "until": FAR, "start": 0,
		"days": days if lasting else 0, "renew": renew if lasting and days > 0 else 0, "round": 0, "why": why, "soon": 0,
		"prev": 0, "next": 0, "terms": ts}
	if not old.is_empty():
		d.prev = int(old.id)
		d.round = int(old.round) + (1 if by == 1 else 0)
		old.next = next_id
		old.state = "countered"
	next_id += 1
	papers.append(d)
	_trim(pid)
	return d

func _close(d: Dictionary, state: String, why: String) -> void:
	d.state = state
	d.why = why
	_trim(int(d.pid))

func _trim(pid: int) -> void:
	var cnt := 0
	for i in range(papers.size() - 1, -1, -1):
		var d: Dictionary = papers[i]
		if int(d.pid) != pid or is_open(d) or String(d.state) == "signed":
			continue
		cnt += 1
		if cnt > KEEP:
			papers.remove_at(i)

## News and a toast, only about a civ this player has met.
func _tell(sim, cid: int, pid: int, text: String) -> void:
	var p = sim.player(pid)
	if p == null or p.trade == null or not p.trade.is_met(cid):
		return
	p.trade._news(sim.tick, cid, text)
	sim.event(text, pid)

func _sign(sim, d: Dictionary, t: int) -> void:
	var cid := int(d.civ)
	var pid := int(d.pid)
	var w := _row(sim, cid, pid)
	d.state = "signed"
	d.start = t
	d.at = 0
	d.why = "ok"
	d.until = t + int(d.days) * DAY if int(d.days) > 0 else FAR
	_add_standing(w, 3)
	var nm: String = Trade.civ_name(sim, cid)
	_tell(sim, cid, pid, "%s and you signed an agreement: %s." % [nm, terms_text(sim, d)])
	var lasting := false
	for q in d.terms:
		match int(q[0]):
			MAP:
				_map(sim, d, q, t)
			TOWN:
				if sim.held_towns.can_give(pid, cid, int(q[2])):
					sim.held_towns.give_back(sim, int(q[2]), pid)
			PEACE, ALLY:
				if int(w[WAR]) == 1 or int(w[WARN]) > 0 or decl.has(cid * 8 + pid):
					truce[cid * 8 + pid] = t + TRUCE_DAYS * DAY
				if decl.erase(cid * 8 + pid):
					_tell(sim, cid, pid, "The war you declared on %s is called off." % nm)
				w[WARN] = 0
				w[GRUDGE] = mini(int(w[GRUDGE]), PEACE_GRUDGE)
				if int(w[WAR]) == 1:
					w[WAR] = 0
					_tell(sim, cid, pid, "%s Neither of you can start a new one for %d days." % [_war_end(d, nm), TRUCE_DAYS])
				if sim.civ_war != null:
					sim.civ_war.on_peace(cid, pid)
		lasting = lasting or not _spent(q)
	if not lasting:
		_close(d, "done", "ok")

## Who gave in: the side that pays for the peace.
static func _war_end(d: Dictionary, nm: String) -> String:
	var pays := [false, false]
	for q in d.terms:
		if int(q[0]) == TRIBUTE:
			pays[int(q[1])] = true
	if pays[0] and not pays[1]:
		return "You surrendered to %s. The war is over." % nm
	if pays[1] and not pays[0]:
		return "%s surrendered to you. The war is over." % nm
	return "The war with %s is over." % nm

## The civ's land as it is now, on the player's map (the merge deals use); or your copy in their hands.
func _map(sim, d: Dictionary, q: Array, t: int) -> void:
	var cid := int(d.civ)
	var pid := int(d.pid)
	if int(q[1]) == 0:
		_row(sim, cid, pid)[MAPT] = t
		return
	var c: Dictionary = sim.civs.civs[cid]
	var pad: int = MAP_PAD + MAP_PAD_TECH * int(sim.civs.life.civ[cid].tech)
	if int(q[2]) == 1:
		pad += mini(MAP_PAD_GROW, (t - int(d.start)) / DAY * MAP_PAD_DAY)
	var from := Explore.new()
	from.reveal_disc(sim.world, int(c.territory[0]), int(c.territory[1]), int(c.territory[2]) + pad)
	from.seen = {}
	from.live = from.masks.duplicate()                                # they are looking at it: what is there today
	var ks := PackedInt64Array(from.masks.keys())                     # a few hundred chunks at most: in one tick
	ks.sort()
	sim.player(pid).explore.copy_chunks(sim.world, from, ks, 0, ks.size())

## Break term i (-1 = all). why "unpaid" = tribute that never came. A peace that ended a war is over with it: the civ warns
## you again, and a day later it is war.
func _break(sim, d: Dictionary, i: int, why: String) -> void:
	var cid := int(d.civ)
	var pid := int(d.pid)
	var nm: String = Trade.civ_name(sim, cid)
	var cost := break_cost(sim, d, i)
	if why == "unpaid":
		cost /= 2                                                     # not meant badly
	var ts: Array = d.terms
	var peace := ends_peace(d, i)
	if breaks_all(d, i):
		i = -1
	var what := terms_text(sim, d) if i < 0 else term_text(sim, ts[i], nm)
	if i >= 0:
		ts.remove_at(i)
		var lasting := false
		for q in ts:
			lasting = lasting or not _spent(q)
		if not lasting:
			_close(d, "broken", why)
	else:
		_close(d, "broken", why)
	var w := _row(sim, cid, pid)
	_add_standing(w, -cost)
	w[GRUDGE] = mini(100, int(w[GRUDGE]) + cost)
	word[pid] = mini(100, int(word[pid]) + cost / 3)
	for key in _keys():                                               # word gets round
		if key % 8 == pid and key / 8 != cid:
			_add_standing(rows[key], -(cost / 4))
	_tell(sim, cid, pid, ("You broke your agreement with %s: %s. They will remember it." if why == "" else
		"You did not pay %s, so that agreement is broken: %s.") % [nm, what])
	if peace and not at_peace(cid, pid) and truce.erase(cid * 8 + pid) and int(w[WAR]) == 0:
		w[GRUDGE] = maxi(int(w[GRUDGE]), WAR_AT)
		w[WARN] = int(sim.tick)
		_tell(sim, cid, pid, "The peace is over. %s warns you: sign peace within a day, or it is war." % nm)
	_act_on_grudge(sim, cid, pid, w)

## Duty, embargo, cancelled agreements: what a grudge makes a civ do. News only when something changes.
func _act_on_grudge(sim, cid: int, pid: int, w: Array) -> void:
	var g := int(w[GRUDGE])
	var nm: String = Trade.civ_name(sim, cid)
	var duty := mini(DUTY_MAX, g) if g >= DUTY_AT else 0
	if duty > 0 and int(w[DUTY]) == 0:
		_tell(sim, cid, pid, "%s now takes a duty of %d%% on your goods." % [nm, duty])
	elif duty == 0 and int(w[DUTY]) > 0:
		_tell(sim, cid, pid, "%s dropped its duty on your goods." % nm)
	w[DUTY] = duty
	if g >= EMBARGO_AT and int(w[EMB]) == 0:
		w[EMB] = 1
		_tell(sim, cid, pid, "%s stopped trading with you." % nm)
	elif g <= EMBARGO_OFF and int(w[EMB]) == 1:
		w[EMB] = 0
		_tell(sim, cid, pid, "%s trades with you again." % nm)
	if g >= CANCEL_AT:
		for d in papers.duplicate():
			if int(d.civ) == cid and int(d.pid) == pid and String(d.state) == "signed" and int(d.start) < int(sim.tick) \
					and not _keeps_peace(d):
				_close(d, "broken", "anger")
				_tell(sim, cid, pid, "%s cancelled an agreement with you: %s." % [nm, terms_text(sim, d)])

static func _keeps_peace(d: Dictionary) -> bool:
	for q in d.terms:
		if int(q[0]) == PEACE or int(q[0]) == ALLY:
			return true
	return false

func at_peace(cid: int, pid: int) -> bool:
	return _has_term(cid, pid, [PEACE, 0, 0, -1]) or _has_term(cid, pid, [ALLY, 0, 0, -1])

# --- Time --------------------------------------------------------------------------------------

## The tick of civ cid's day within a day.
static func phase(cid: int) -> int:
	return posmod((cid + 1) * 5003 + 911, DAY)

static func _next_day(cid: int, t: int) -> int:
	return t + posmod(phase(cid) - t, DAY)

## sim.step when tick >= next_due.
func step(sim) -> void:
	var t: int = sim.tick
	if not decl.is_empty():
		_declared(sim, t)
	for d in papers.duplicate():
		match String(d.state):
			"waiting":
				if t >= int(d.at):
					_answer(sim, d, t)
			"offered":
				if t >= int(d.at):
					_close(d, "lapsed", "")
					_tell(sim, int(d.civ), int(d.pid), "The offer from %s ran out." % Trade.civ_name(sim, int(d.civ)))
			"signed":
				if t >= int(d.until):
					_end(sim, d, t)
				elif int(d.soon) == 0 and _soon_at(d) <= t:
					d.soon = 1
					_tell(sim, int(d.civ), int(d.pid), "Your agreement with %s ends in 2 days: %s.%s" % [
						Trade.civ_name(sim, int(d.civ)), terms_text(sim, d), " It is marked for renewal." if int(d.renew) == 1 else ""])
	if sim.civs != null:
		for cid in sim.civs.civ_ids():
			if posmod(t, DAY) != phase(cid):
				continue
			for p in sim.players:
				if opened & (1 << int(p.pid)) != 0 and p.colony != null and p.trade != null and p.trade.is_met(cid):
					_day(sim, cid, int(p.pid), t)
	if t % DAY == 0:
		for i in word.size():
			word[i] = maxi(0, int(word[i]) - 1)
	_after(sim, t + 1)

static func _soon_at(d: Dictionary) -> int:
	return FAR if int(d.until) >= FAR or int(d.until) - int(d.start) <= SOON_TICKS else int(d.until) - SOON_TICKS

func _end(sim, d: Dictionary, t: int) -> void:
	var cid := int(d.civ)
	var pid := int(d.pid)
	var nm: String = Trade.civ_name(sim, cid)
	if int(d.renew) == 1:
		var j := judge(sim, cid, pid, d.terms, int(d.days), MAX_ROUNDS)
		if String(j.act) == "sign":
			d.start = t
			d.until = t + int(d.days) * DAY
			d.soon = 0
			_tell(sim, cid, pid, "%s renewed your agreement for %d days: %s." % [nm, int(d.days), terms_text(sim, d)])
			return
		_close(d, "ended", String(j.why))
		_tell(sim, cid, pid, "%s did not renew your agreement: %s. %s" % [nm, terms_text(sim, d), reason_text(String(j.why))])
		return
	_close(d, "ended", "over")
	_tell(sim, cid, pid, "Your agreement with %s ended: %s." % [nm, terms_text(sim, d)])

## One civ day between a civ and a player who has met it.
func _day(sim, cid: int, pid: int, t: int) -> void:
	var w := _row(sim, cid, pid)
	var nm: String = Trade.civ_name(sim, cid)
	if not sim.civs.life.alive(cid):
		_gone(sim, cid, pid)
		return
	var away: bool = sim.away(pid)
	for d in papers.duplicate():
		if int(d.civ) == cid and int(d.pid) == pid and String(d.state) == "signed" and int(d.start) < t:
			if away and (d.terms as Array).any(func(q): return int(q[0]) == TRIBUTE):
				_rest(sim, d, t)
				continue
			var short: Array = []                                     # what you owed today and could not pay
			var owed := false
			for q in (d.terms as Array).duplicate():
				if int(q[0]) == TRIBUTE:
					owed = owed or int(q[1]) == 0
					if not _pay(sim, d, q):
						short.append(q)
				elif int(q[0]) == MAP and int(q[2]) == 1:
					_map(sim, d, q, t)
			if not short.is_empty():
				_missed(sim, d, short)
			elif owed:
				d.erase("miss")
	if sim.civ_war == null or not sim.civ_war.busy_with(cid, pid):     # nobody calms down with an army out
		w[GRUDGE] = maxi(0, int(w[GRUDGE]) - 1)
	var aim := aim_of(sim, cid, pid, int(w[GRUDGE]), int(word[pid]))
	_add_standing(w, clampi(aim - int(w[ST]), -DRIFT, DRIFT))
	_act_on_grudge(sim, cid, pid, w)
	if int(truce.get(cid * 8 + pid, FAR)) <= t:
		truce.erase(cid * 8 + pid)
	var calm: bool = truce.has(cid * 8 + pid) or at_peace(cid, pid)
	if int(w[WAR]) == 1:
		if int(w[GRUDGE]) < EMBARGO_AT:                               # it cooled down by itself
			w[WAR] = 0
			_tell(sim, cid, pid, "The war with %s is over." % nm)
	elif int(w[WARN]) > 0:
		if int(w[GRUDGE]) < WAR_KEEP or calm:
			w[WARN] = 0
			_tell(sim, cid, pid, "%s took back its warning." % nm)
		elif away and _unpaid(cid, pid):                              # he can't sign now: his day to do it waits for him
			pass                                                          # (warnings_wait moves it when he is back)
		elif t - int(w[WARN]) >= DAY:
			w[WARN] = 0
			w[WAR] = 1
			_tell(sim, cid, pid, "%s declared war on you. You broke your word to them." % nm)
	elif int(w[GRUDGE]) >= WAR_AT and int(w[ST]) <= WAR_STANDING and not calm and not decl.has(cid * 8 + pid):
		w[WARN] = t
		_tell(sim, cid, pid, "%s warns you: sign peace within a day, or it is war." % nm)
	if int(w[WAR]) == 1 and sim.civ_war != null:
		var tired: int = sim.civ_war.war_day(cid, pid)
		if tired >= WEARY_ASKS and t - int(w[IDEA]) >= PEACE_AGAIN_DAYS * DAY and open_paper(cid, pid).is_empty():
			var toll: Array = sim.civ_war.toll(cid, pid)
			_ask_peace(sim, cid, pid, w, t, int(toll[1]) > 0 and int(toll[2]) * 2 >= int(toll[1]))
	if t - int(w[IDEA]) >= IDEA_DAYS * DAY and int(w[WAR]) == 0 and int(w[WARN]) == 0 and open_paper(cid, pid).is_empty() \
			and not decl.has(cid * 8 + pid):
		var idea := _idea(sim, cid, pid, w)
		if not idea.is_empty():
			w[IDEA] = t
			_write(cid, pid, 1, "offered", t, t + OPEN_DAYS * DAY, idea[0], int(idea[1]), int(idea[2]), "", {})
			_tell(sim, cid, pid, "%s sends you an offer: %s." % [nm, terms_text(sim, papers[-1])])

## A tribute day of a player who is away (offline past the grace): nobody pays, no day counts as missed, and the agreement
## runs a day longer, so as many days are paid in the end. Said once, on the first such day.
func _rest(sim, d: Dictionary, t: int) -> void:
	if int(d.until) < FAR:
		d.until = int(d.until) + DAY
	for q in d.terms:
		if int(q[0]) == MAP and int(q[2]) == 1:
			_map(sim, d, q, t)
	if t - DAY < sim.away_from(int(d.pid)):
		_tell(sim, int(d.civ), int(d.pid), "The tribute between you and %s rests while you are away." % Trade.civ_name(sim, int(d.civ)))

## He is back (the player_online command, before his presence is stored; only while sim.away(pid)): a warning for a missed
## tribute stood still from the tick the shield went up (or from its own start, when that was later), so he has as long
## to sign as he had then.
func warnings_wait(sim, pid: int) -> void:
	for key: int in rows:
		var w: Array = rows[key]
		if key % 8 == pid and int(w[WARN]) > 0 and _unpaid(key / 8, pid):
			w[WARN] = int(w[WARN]) + sim.tick - maxi(sim.away_from(pid), int(w[WARN]))

## The last agreement of theirs you broke was broken because a payment never came.
func _unpaid(cid: int, pid: int) -> bool:
	for i in range(papers.size() - 1, -1, -1):
		var d: Dictionary = papers[i]
		if int(d.civ) == cid and int(d.pid) == pid and String(d.state) == "broken":
			return String(d.why) == "unpaid"
	return false

## A day's tribute. What they pay comes out of their surplus, what you pay out of your storage. False: you were short.
func _pay(sim, d: Dictionary, q: Array) -> bool:
	var cid := int(d.civ)
	var pid := int(d.pid)
	var p = sim.player(pid)
	var r := _res(q)
	var n := int(q[2])
	var com := int(Trade.COM[r])
	if int(q[1]) == 1:
		n = mini(n, Trade.units_of(r, int(p.trade._civ_stock(sim, p.trade._cs(sim, cid), sim.tick)[0][com])))
		n = p.colony.deposit_goods(r, n) if n > 0 else 0
		p.trade._civ_add(sim, cid, com, -Trade.pm_of(r, n))
		return true
	if int(p.colony.stock[r]) - int(p.colony.stock_reserved[r]) >= n:
		var got: int = p.colony.hand_out(r, n)
		p.trade._civ_add(sim, cid, com, Trade.pm_of(r, got))
		return true
	return false

## One day on which you could not pay all you owe on this agreement: one missed day, however many goods were short. The
## count is the agreement's own (d.miss, only there while it is not 0): paying another agreement does not clear it.
func _missed(sim, d: Dictionary, short: Array) -> void:
	var ts: Array = d.terms
	var n := int(d.get("miss", 0)) + 1
	if n >= MISS_MAX:
		d.erase("miss")
		_break(sim, d, ts.find(short[0]), "unpaid")
		return
	d["miss"] = n
	var what := PackedStringArray()
	for q in short:
		what.append("%d %s" % [int(q[2]), Defs.RES_NAMES[_res(q)]])
	_tell(sim, int(d.civ), int(d.pid), "You could not pay %s today's %s. Miss it again and the agreement is broken%s." % [
		Trade.civ_name(sim, int(d.civ)), " and ".join(what),
		", and the peace with it" if short.any(func(q): return ends_peace(d, ts.find(q))) else ""])

# --- How a civ decides -------------------------------------------------------------------------

func _answer(sim, d: Dictionary, t: int) -> void:
	var cid := int(d.civ)
	var pid := int(d.pid)
	var nm: String = Trade.civ_name(sim, cid)
	var j := judge(sim, cid, pid, d.terms, int(d.days), int(d.round))
	match String(j.act):
		"sign":
			_sign(sim, d, t)
		"decline":
			_close(d, "declined", String(j.why))
			_tell(sim, cid, pid, "%s turned down your offer. %s" % [nm, reason_text(String(j.why))])
		"counter":
			_write(cid, pid, 1, "offered", t, t + OPEN_DAYS * DAY, j.terms, int(j.days), int(d.renew), String(j.why), d)
			_tell(sim, cid, pid, "%s wants other terms: %s. %s" % [nm, terms_text(sim, papers[-1]), reason_text(String(j.why))])

## Longest agreement (days) a civ signs at this standing; 0 = one without an end date too.
static func max_days(st: int) -> int:
	return 0 if st >= 50 else (60 if st >= 25 else (30 if st >= 0 else 10))

## What the civ says to these terms: {act: "sign" | "decline" | "counter", why, terms, days}. Changes nothing.
func judge(sim, cid: int, pid: int, terms: Array, days: int, rounds: int) -> Dictionary:
	var out := {"act": "decline", "why": "", "terms": terms, "days": days}
	if not sim.civs.life.alive(cid):
		out.why = "gone"
		return out
	var w: Array = rows.get(cid * 8 + pid, _new_row(0))
	var st := standing(cid, pid, sim)
	var peace := false
	var gift := false
	for q in terms:
		peace = peace or int(q[0]) == PEACE
		gift = gift or int(q[0]) == TOWN or int(q[0]) == TRIBUTE and int(q[1]) == 0
	if int(w[WAR]) == 1 and not peace:
		out.why = "war"
		return out
	if st <= -40 and not peace and not gift:
		out.why = "anger"
		return out
	# 1. terms it won't talk about at all go out
	var ts: Array = []
	var asked := false                                                # you want something of theirs
	var asks := false
	var why := ""
	for q in terms:
		var theirs := int(q[1]) == 1 or int(q[0]) == PEACE or int(q[0]) == ALLY
		asked = asked or theirs
		var no := ""
		if _trust(q) > st and not (int(q[0]) == PEACE and (gift or int(w[WAR]) == 1)):   # peace in a war has its price (3.)
			no = "trust"
		elif int(q[0]) == TRIBUTE and int(q[1]) == 1 and not _can_pay(sim, cid, pid, q):
			no = "cant"
		elif int(q[0]) == TOWN and not sim.held_towns.can_give(pid, cid, int(q[2])):
			no = "town"
		if no != "":
			why = no if why == "" else why
			continue
		asks = asks or theirs
		ts.append((q as Array).duplicate())
	if ts.is_empty() or (asked and not asks):
		out.why = why
		return out
	# 2. an end date it can live with
	var lasting := false
	for q in ts:
		lasting = lasting or not _spent(q)
	var most := max_days(st)
	if lasting and most > 0 and (days == 0 or days > most):
		out.days = most
		why = "long" if why == "" else why
	# 3. is it worth it?
	var need := int(TEMPER_ASK[temper(sim, cid)])
	if int(w[WAR]) == 1:
		need = war_need(sim, cid, pid, w)
	else:
		need -= st / 4 if st > 0 else st / 3
	var gap := need - _worth(sim, cid, pid, ts, w)
	if gap > 0 and asks:
		_ask_more(sim, cid, pid, ts, w, need)
		if _worth(sim, cid, pid, ts, w) < need:
			out.why = "little"
			return out
		why = "more" if why == "" else why
	elif gap > 0:
		out.why = "little"
		return out
	if why == "":
		out.act = "sign"
		out.why = "ok"
		return out
	out.why = why
	if rounds < MAX_ROUNDS:
		out.act = "counter"
		out.terms = ts
	return out

## What peace in a war must be worth to the civ: its anger, more while it wins, less as it loses and tires.
## later: the most it can be when they answer, a quarter of a day from now.
func war_need(sim, cid: int, pid: int, w: Array, later := false) -> int:
	var need := int(TEMPER_ASK[temper(sim, cid)]) + mini(100, int(w[GRUDGE]) + (12 if later else 0)) / 12
	var h: Dictionary = sim.civ_war.host_info(cid) if sim.civ_war != null else {}
	if not h.is_empty() and int(h.pid) == pid:
		var then: int = int(sim.tick) + ANSWER_TICKS
		var here := int(h.state) == HOST_HERE
		if later and (here or int(h.state) > 0 and int(h.state) < HOST_HERE and int(h.arrive) <= then):
			return clampi(need + HERE_ASK + ROBBED_ASK - int(h.lost) * LOST_ASK / maxi(1, int(h.out)) - int(h.weary) / WEARY_PER, 0, WAR_ASK_MAX)
		if here:
			need += HERE_ASK
		var took := 0
		for r in h.loot:                                              # (a sum: the order does not matter)
			took += int(h.loot[r])
		need += mini(ROBBED_ASK, (took + ROBBED_PER - 1) / ROBBED_PER)
		need -= int(h.weary) / WEARY_PER
		if not (later and sim.civ_war.may_arm(cid, then)):                 # (a new host starts with nobody lost)
			need -= int(h.lost) * LOST_ASK / maxi(1, int(h.out))
	elif not h.is_empty():                                                # its row names another player now: this war's own count
		var toll: Array = sim.civ_war.toll(cid, pid)
		need -= int(toll[0]) / WEARY_PER + int(toll[2]) * LOST_ASK / maxi(1, int(toll[1]))
	return clampi(need, 0, WAR_ASK_MAX)

## Giving up: peace and the smallest tribute this civ still takes when it answers, in the goods you can pay the longest.
## Read by the desk, for PEACE_DAYS days. Changes nothing.
func surrender_terms(sim, cid: int, pid: int) -> Array:
	var p = sim.player(pid)
	var size: int = p.colony.population() * 75 / maxi(1, sim.civs.life.pop_of(cid))         # (people may die until they answer)
	var need := maxi(1, war_need(sim, cid, pid, rows.get(cid * 8 + pid, _new_row(0)), true) - _peace_worth(size))
	var best: Array = []
	var most := -1
	for i in PAY.size():
		var r := _res([TRIBUTE, 0, 1, i])
		var cents := int(Trade.CENTS[r])
		var q := [TRIBUTE, 0, (need * 60 + cents - 1) / cents, i]
		var lasts := int(p.colony.stock[r]) / int(q[2])
		if int(q[2]) <= TRIBUTE_MAX and lasts > most and not _has_term(cid, pid, q):
			best = q
			most = lasts
	return [[PEACE, 0, 0, -1]] if best.is_empty() else [[PEACE, 0, 0, -1], best]

## A small colony is no danger to them. size: your people in % of theirs.
static func _peace_worth(size: int) -> int:
	return 8 if size >= 120 else (4 if size >= 25 else 0)

## Standing a term needs before a civ will talk about it.
static func _trust(q: Array) -> int:
	match int(q[0]):
		ALLY: return 50
		PEACE: return -30
	if int(q[1]) == 0:
		return -100
	match int(q[0]):
		TRADE: return 0
		TARIFF: return -20
		EMBARGO: return 40
		MAP: return 15 if int(q[2]) == 1 else 0
		TRIBUTE: return 40
	return 0

func _can_pay(sim, cid: int, pid: int, q: Array) -> bool:
	var p = sim.player(pid)
	var c = p.trade._cs(sim, cid)
	var r := _res(q)
	return c != null and int(Trade.TIER[r]) <= int(c.tech) \
		and Trade.units_of(r, int(p.trade._civ_stock(sim, c, sim.tick)[0][int(Trade.COM[r])])) >= int(q[2]) * 3

func _worth(sim, cid: int, pid: int, ts: Array, w: Array) -> int:
	var v := 0
	for q in ts:
		v += worth_of(sim, cid, pid, q, w)
	return v

## What a term is worth to the civ, in points of standing (below 0: it costs them).
func worth_of(sim, cid: int, pid: int, q: Array, w: Array) -> int:
	var n := int(q[2])
	var mine := int(q[1]) == 0
	var p = sim.player(pid)
	var size: int = p.colony.population() * 100 / maxi(1, sim.civs.life.pop_of(cid))
	match int(q[0]):
		TRADE:
			return n if mine else -n
		TARIFF:
			if n == 0:
				return 3 if mine else -5 - int(w[DUTY]) / 2
			return -n if mine else n
		EMBARGO:
			var near: bool = int(sim.civs.life.civ[cid].partner) == n
			return (2 if near else 6) if mine else (-30 if near else -14)
		MAP:
			if not mine:
				return -16 if n == 1 else -10
			if n == 1:
				return 14
			return 10 if int(w[MAPT]) < 0 or int(sim.tick) - int(w[MAPT]) > 20 * DAY else 2
		PEACE:
			return _peace_worth(size)
		ALLY:
			return 8 if size >= 120 else (2 if size >= 25 else -6)
		TOWN:
			return sim.held_towns.worth(int(q[2]))
		TRIBUTE:
			var r := _res(q)
			var pts := clampi(n * int(Trade.CENTS[r]) / 60, 1, 30)
			if mine and (sim.civs.summary(cid).get("shortage", []) as Array).has(["food", "goods"][int(Trade.COM[r])]):
				pts = pts * 3 / 2
			return pts if mine else -pts * 3 / 2
	return 0

## Change ts until it is worth `need`: your map, better prices from you, less from them, then a tribute.
func _ask_more(sim, cid: int, pid: int, ts: Array, w: Array, need: int) -> void:
	var map_in := false
	for q in ts:
		map_in = map_in or int(q[0]) == MAP and int(q[1]) == 0
	if not map_in and ts.size() < MAX_TERMS and int(w[MAPT]) < 0:
		ts.append([MAP, 0, 0, -1])
	var gap := need - _worth(sim, cid, pid, ts, w)
	for q in ts:
		if gap <= 0:
			return
		if int(q[0]) == TRADE:
			var by := (gap + 4) / 5 * 5
			q[2] = mini(TRADE_PCT_MAX, int(q[2]) + by) if int(q[1]) == 0 else maxi(TRADE_PCT_MIN, int(q[2]) - by)
			gap = need - _worth(sim, cid, pid, ts, w)
	if gap <= 0:
		return
	for q in ts:
		if int(q[0]) == TRIBUTE and int(q[1]) == 0:
			q[2] = mini(TRIBUTE_MAX, int(q[2]) + gap * 60 / int(Trade.CENTS[_res(q)]) + 1)
			return
	var lack: Array = sim.civs.summary(cid).get("shortage", [])
	var pay := [TRIBUTE, 0, 1, PAY.find("logs" if lack.has("goods") and not lack.has("food") else "food")]
	if ts.size() >= MAX_TERMS or _has_term(cid, pid, pay):
		return
	for n in range(5, TRIBUTE_MAX + 1, 5):
		pay[2] = n
		if worth_of(sim, cid, pid, pay, w) >= gap:
			ts.append(pay)
			return

## What a civ writes to you of its own accord: [terms, days, renew], or [].
func _idea(sim, cid: int, pid: int, w: Array) -> Array:
	var st := int(w[ST])
	if int(w[DUTY]) > 0:
		var pay := [TRIBUTE, 0, 10, PAY.find("food")]
		return [] if st < -80 or _has_term(cid, pid, pay) or _has_term(cid, pid, [TARIFF, 1, 0, -1]) else \
			[[[TARIFF, 1, 0, -1], pay], 10, 0]
	if st >= 55 and not _has_term(cid, pid, [ALLY, 0, 0, -1]):
		return [[[ALLY, 0, 0, -1]], 0, 0]
	if st >= 20 and not _has_term(cid, pid, [TRADE, 1, 0, -1]) and not _has_term(cid, pid, [TRADE, 0, 0, -1]):
		return [[[TRADE, 1, 10, -1], [TRADE, 0, 10, -1]], 20, 1]
	if st >= 5 and not at_peace(cid, pid):
		return [[[PEACE, 0, 0, -1]], 30, 1]
	if st >= 0 and int(w[MAPT]) < 0:
		return [[[MAP, 1, 0, -1], [MAP, 0, 0, -1]], 0, 0]
	return []

## The civ writes a peace offer itself. beaten: it pays for it, as far as it can.
func _ask_peace(sim, cid: int, pid: int, w: Array, t: int, beaten: bool) -> void:
	var ts: Array = [[PEACE, 0, 0, -1]]
	var pay := _pay_term(sim, cid, pid, BEATEN_PAY) if beaten else []
	if not pay.is_empty():
		ts.append(pay)
	w[IDEA] = t
	_write(cid, pid, 1, "offered", t, t + OPEN_DAYS * DAY, ts, PEACE_DAYS, 0, "", {})
	_tell(sim, cid, pid, "%s is tired of this war and offers peace: %s." % [Trade.civ_name(sim, cid), terms_text(sim, papers[-1])])

## A tribute from the civ of up to n a day that it can really pay ([] = it has nothing to give): the first of PAY it has
## enough of, else the one it has most of.
func _pay_term(sim, cid: int, pid: int, n: int) -> Array:
	var p = sim.player(pid)
	var c = p.trade._cs(sim, cid)
	var best: Array = []
	if c == null:
		return best
	var stock: Array = p.trade._civ_stock(sim, c, sim.tick)[0]
	for i in PAY.size():
		var r := _res([TRIBUTE, 1, 1, i])
		var q := [TRIBUTE, 1, mini(mini(n, TRIBUTE_MAX), Trade.units_of(r, int(stock[int(Trade.COM[r])])) / 3), i]
		if int(q[2]) < 1 or not _can_pay(sim, cid, pid, q) or _has_term(cid, pid, q):
			continue
		if best.is_empty() or int(q[2]) > int(best[2]):
			best = q
	return best

## town_fight.gd calls it once when a town of the civ falls. The civ offers peace and a tribute at once to every player
## it is at war with, in the place of a "pay this, or we march" (its soldiers still leave if he doesn't sign).
func capital_bare(sim, cid: int, t: int) -> void:
	for pid in sim.players.size():
		var w = rows.get(cid * 8 + pid)
		if w == null or int(w[WAR]) == 0:
			continue
		var ask: Dictionary = sim.civ_war.demand_of(sim, cid, pid) if sim.civ_war != null else {}
		if not ask.is_empty():
			_close(ask, "lapsed", "")
		if open_paper(cid, pid).is_empty():
			_ask_peace(sim, cid, pid, w, t, true)
	_after(sim, t)

# --- Words -------------------------------------------------------------------------------------

## A paper's terms in plain English, from the player's side.
func terms_text(sim, d: Dictionary) -> String:
	var parts: Array = []
	for q in d.terms:
		parts.append(term_text(sim, q, Trade.civ_name(sim, int(d.civ))))
	var out := ", ".join(parts)
	return out + " (for %d days)" % int(d.days) if int(d.days) > 0 else out

static func term_text(sim, q: Array, nm: String) -> String:
	var n := int(q[2])
	var you := int(q[1]) == 0
	match int(q[0]):
		TRADE:
			return "you give %s %d%% better prices" % [nm, n] if you else "%s gives you %d%% better prices" % [nm, n]
		TARIFF:
			if n == 0:
				return "you take no duty from %s" % nm if you else "%s takes no duty from you" % nm
			return "you take a duty of %d%% on their goods" % n if you else "%s takes a duty of %d%% on your goods" % [nm, n]
		EMBARGO:
			return "%s trade with %s" % ["you stop" if you else nm + " stops", Trade.civ_name(sim, n)]
		MAP:
			return "%s %s" % ["you share" if you else nm + " shares", ("your" if you else "its") + (" map every day" if n == 1 else " map once")]
		PEACE:
			return "neither attacks the other"
		ALLY:
			return "an alliance"
		TOWN:
			return "you give %s back to %s" % [String(sim.civs.sets[n].name) if sim.civs != null and sim.civs.sets.has(n) else "the town", nm]
		TRIBUTE:
			return "%s %d %s a day" % ["you pay" if you else nm + " pays you", n, Defs.RES_NAMES[_res(q)]]
	return ""

# --- Housekeeping ------------------------------------------------------------------------------

func _keys() -> Array:
	var k := rows.keys()
	k.sort()
	return k

func _decl_keys() -> Array:
	var k := decl.keys()
	k.sort()
	return k

func _truce_keys() -> Array:
	var k := truce.keys()
	k.sort()
	return k

## A colony starts over: its papers and rows go with it.
func on_restart(sim, pid: int) -> void:
	papers = papers.filter(func(d): return int(d.pid) != pid)
	for key in _keys():
		if key % 8 == pid:
			rows.erase(key)
			truce.erase(key)
			decl.erase(key)
	word[pid] = 0
	opened &= ~(1 << pid)
	_after(sim, sim.tick)

## Everything derived, after any change. t = the first tick not stepped yet.
func _after(sim, t: int) -> void:
	version += 1
	wars = 0
	for key in rows:
		if int(rows[key][WAR]) == 1:
			wars |= _bit(key / 8, key % 8)
	next_due = FAR
	for d in papers:
		if is_open(d):
			next_due = mini(next_due, int(d.at))
		elif String(d.state) == "signed":
			next_due = mini(next_due, int(d.until) if int(d.soon) == 1 else mini(int(d.until), _soon_at(d)))
	if opened != 0 and sim.civs != null:
		for cid in sim.civs.civ_ids():
			next_due = mini(next_due, _next_day(cid, t))
		next_due = mini(next_due, t + posmod(-t, DAY))
	for key in decl:
		next_due = mini(next_due, int(decl[key]))
	next_due = maxi(next_due, t)
	if sim.civs != null and sim.civs.life != null:
		sim.civs.life.bans = _bans()

## Civ pairs that don't trade: a civ's word to a player, and allies of a player at war. a * 64 + b, both ways.
func _bans() -> Dictionary:
	var out := {}
	for d in papers:
		if String(d.state) != "signed":
			continue
		var cid := int(d.civ)
		for q in d.terms:
			if int(q[0]) == EMBARGO and int(q[1]) == 1:
				_ban(out, cid, int(q[2]))
			elif int(q[0]) == ALLY and wars != 0:
				for key in rows:
					if key % 8 == int(d.pid) and key / 8 != cid and int(rows[key][WAR]) == 1:
						_ban(out, cid, key / 8)
	return out

static func _ban(out: Dictionary, a: int, b: int) -> void:
	out[a * 64 + b] = true
	out[b * 64 + a] = true

func has_state() -> bool:
	# next_id too: after the only player with dealings starts over nothing else is left, and a joiner would number the next
	# paper from 1 again (join-3).
	return opened != 0 or next_id > 1 or not papers.is_empty() or not rows.is_empty()

## Hashed state (ints only).
func canonical() -> Array:
	var a: Array = ["diplo", next_id, opened, word.duplicate(), papers.size()]
	for d in papers:
		a.append_array([int(d.id), int(d.civ), int(d.pid), STATES.find(String(d.state)), int(d.by), int(d.made), int(d.at), int(d.until),
			int(d.start), int(d.days), int(d.renew), int(d.round), REASONS.find(String(d.why)), int(d.soon), int(d.prev), int(d.next)])
		for q in d.terms:
			a.append_array(q)
	for key in _keys():
		a.append(key)
		a.append_array(rows[key])
	if not truce.is_empty():
		a.append("truce")
		for key in _truce_keys():
			a.append_array([key, int(truce[key])])
	if not decl.is_empty():
		a.append("decl")
		for key in _decl_keys():
			a.append_array([key, int(decl[key])])
	for d in papers:
		if int(d.get("miss", 0)) != 0:
			a.append_array(["miss", int(d.id), int(d.miss)])
	return a

func to_dict() -> Dictionary:
	var ps: Array = []
	for d in papers:
		var c: Dictionary = (d as Dictionary).duplicate(true)
		if int(c.until) >= FAR:
			c.until = -1                                              # JSON numbers are doubles
		ps.append(c)
	var rs: Array = []
	for key in _keys():
		rs.append([key] + rows[key])
	var o := {"next_id": next_id, "opened": opened, "word": word.duplicate(), "papers": ps, "rows": rs}
	if not truce.is_empty():
		o["truce"] = _truce_keys().map(func(k): return [k, int(truce[k])])
	if not decl.is_empty():
		o["decl"] = _decl_keys().map(func(k): return [k, int(decl[k])])
	return o

func from_dict(sim, d: Dictionary) -> void:
	papers.clear()
	rows.clear()
	truce.clear()
	decl.clear()
	next_id = int(d.get("next_id", 1))
	opened = int(d.get("opened", 0))
	var ws: Array = d.get("word", [])
	for i in mini(word.size(), ws.size()):
		word[i] = int(ws[i])
	for e in d.get("papers", []):
		var ts: Array = []
		for q in e.terms:
			ts.append([int(q[0]), int(q[1]), int(q[2]), int(q[3])])
		papers.append({"id": int(e.id), "civ": int(e.civ), "pid": int(e.pid), "state": String(e.state), "by": int(e.by),
			"made": int(e.made), "at": int(e.at), "until": FAR if int(e.until) < 0 else int(e.until), "start": int(e.start),
			"days": int(e.days), "renew": int(e.renew), "round": int(e.round), "why": String(e.why), "soon": int(e.soon),
			"prev": int(e.prev), "next": int(e.next), "terms": ts})
		if int(e.get("miss", 0)) != 0:
			papers[-1]["miss"] = int(e.miss)
	for r in d.get("rows", []):
		var w: Array = []
		for i in ROW_N:
			w.append(int(r[i + 1]))
		rows[int(r[0])] = w
		if w[MISS] != 0:                                              # an older save counted per pair, not per agreement
			for p in papers:
				if int(p.civ) * 8 + int(p.pid) == int(r[0]) and String(p.state) == "signed" \
						and (p.terms as Array).any(func(q): return int(q[0]) == TRIBUTE and int(q[1]) == 0):
					p["miss"] = w[MISS]
			w[MISS] = 0
	for e in d.get("truce", []):
		truce[int(e[0])] = int(e[1])
	for e in d.get("decl", []):
		decl[int(e[0])] = int(e[1])
	_after(sim, sim.tick)
