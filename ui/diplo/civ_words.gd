extends RefCounted
## civs-c2: the plain words the civilization half of the Diplomacy desk and the Trade screen share. Every number and
## every reason comes from sim/civs/diplo.gd; this file only says it. Reads the sim only.

const Defs = preload("res://sim/defs.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Trade = preload("res://sim/trade.gd")
const Contract = preload("res://ui/contract.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")

const TEMPER_TEXT := {
	"easygoing": "Easygoing: they take a broken promise less hard than others.",
	"fair": "Fair: you get back what you put in.",
	"proud": "Proud: they take a broken promise harder than others."}

## sim.diplo, or an empty one before the first agreement of a world (its answers are the same).
static func engine(sim):
	var d = sim.get("diplo") if sim != null else null
	return d if d != null else Diplo.new()

## The civs player `me` has met, in order. Nobody else is ever listed or named.
static func met(sim, me: int) -> Array:
	var p = sim.player(me) if sim != null else null
	return p.trade.met_ids() if p != null and p.trade != null and sim.civs != null else []

static func alive(sim, cid: int) -> bool:
	return sim.civs != null and sim.civs.civs.has(cid) and sim.civs.life.alive(cid)

static func name_of(sim, cid: int) -> String:
	return Trade.civ_name(sim, cid)

static func cap(t: String) -> String:
	return t.left(1).to_upper() + t.substr(1)

## The one line under a civ's name in the list, and its tone (0 plain, 1 good, 2 bad).
static func row_line(sim, me: int, cid: int) -> Array:
	if not alive(sim, cid):
		return ["Gone", 0]
	var s: Dictionary = engine(sim).summary(sim, cid, me)
	if bool(s.war):
		return ["At war with you", 2]
	if int(s.war_in) > 0 or int(s.war_mine) > 0:
		return ["War in %s" % Contract.game_span(maxi(int(s.war_in), int(s.war_mine))), 2]
	var o: Dictionary = s.open
	if not o.is_empty():
		return ["They want an answer", 1] if String(o.state) == "offered" else ["Your offer is with them", 0]
	for d in s.signed:
		if soon(sim, d):
			if not peace_paper(sim, [d]).is_empty():
				return ["At peace, %s left" % Contract.game_span(Diplo.left(d, int(sim.tick))), 2]
			return ["Ends soon: %s" % Contract.game_span(Diplo.left(d, int(sim.tick))), 2]
	var p := peace_paper(sim, s.signed)
	if not p.is_empty():
		return ["At peace" if int(p.until) >= Diplo.FAR else "At peace, %s left" % Contract.game_span(Diplo.left(p, int(sim.tick))), 1]
	if bool(s.embargo):
		return ["They stopped trading", 2]
	var n: int = (s.signed as Array).size()
	return ["No agreement" if n == 0 else ("1 agreement signed" if n == 1 else "%d agreements signed" % n), 1 if n > 0 else 0]

## The signed paper with a peace in it that holds longest, or {}: they can't attack me while it lasts.
static func peace_paper(sim, signed: Array) -> Dictionary:
	var best := {}
	for d in signed:
		if String(d.state) == "signed" and (d.terms as Array).any(func(q): return q[0] == Diplo.PEACE) \
				and int(d.until) > int(sim.tick) and (best.is_empty() or int(d.until) > int(best.until)):
			best = d
	return best

## Does a signed paper end within the time the sim warns about?
static func soon(sim, d: Dictionary) -> bool:
	return String(d.state) == "signed" and int(d.until) < Diplo.FAR and Diplo._soon_at(d) <= int(sim.tick)

## Offers of civs that wait for my answer (the number beside the tab).
static func waiting(sim, me: int) -> int:
	var dip = sim.get("diplo") if sim != null else null
	if dip == null:
		return 0
	return dip.papers_of(me, "offered").filter(func(d): return int(d.by) == 1).size()

## What a civ charges and pays me, "" while its caravans don't come. [text, tone]
static func price_line(sim, me: int, cid: int) -> Array:
	if not alive(sim, cid):
		return ["", 0]
	var dip = engine(sim)
	if dip.barred(cid, me):
		return ["No caravans: %s" % barred_why(sim, me, cid), 2]
	var a: Array = dip.price_pct(cid, me)
	var duty: int = dip.duty_of(cid, me)
	if int(a[0]) == 100 and int(a[1]) == 100 and duty == 0:
		return ["Their usual prices", 0]
	var out := "You pay %d%% of their usual price and get %d%% for your goods." % [int(a[0]), int(a[1])]
	if duty > 0:
		out += " Their duty on your goods is %d%%." % duty
	return [out, 1 if int(a[1]) >= int(a[0]) and duty == 0 else 2]

## Why no caravans run between us (the sim's three causes, the worst first).
static func barred_why(sim, me: int, cid: int) -> String:
	var s: Dictionary = engine(sim).summary(sim, cid, me)
	if bool(s.get("war", false)):
		return "you are at war."
	if int(s.get("war_mine", 0)) > 0:
		return "you declared war on them."
	if bool(s.get("embargo", false)):
		return "they stopped trading with you because you broke your word."
	for d in engine(sim).papers_of(me, "signed"):
		for q in d.terms:
			if int(q[0]) == Diplo.EMBARGO and int(q[1]) == 0 and int(q[2]) == cid:
				return "you agreed with %s to stop trading with them." % name_of(sim, int(d.civ))
	return ""

## War or a warning, as the desk's notice ("" = neither).
static func war_text(sim, me: int, cid: int) -> String:
	if not alive(sim, cid):
		return ""
	var s: Dictionary = engine(sim).summary(sim, cid, me)
	var nm := name_of(sim, cid)
	var ask := demand_of(sim, cid, me)
	if not ask.is_empty():
		var h: Dictionary = sim.civ_war.host_info(cid)
		var want: String = sim.civ_war.siege.want(int(h.aim))
		return "%s is arming %d soldiers against you. %sThey leave in %s. Sign the demand below before then and they stay home.%s" % [nm,
			int(h.soldiers), want + " " if want != "" else "", Contract.game_span(maxi(1, int(ask.at) - int(sim.tick))),
			(" They come by sea and mean to land %s." % sim.civ_war.sea.where(cid, Vector2i(int(h.target[0]), int(h.target[1])))) if h.has("sea") else ""]
	if bool(s.war):
		return "%s is at war with you. It ends when you both sign peace, or once their anger has cooled. %s" % [nm, take_text()]
	if int(s.war_in) > 0:
		return "%s warned you: war starts in %s. Why: you broke your word to them. Signing peace before then stops it." % [nm, Contract.game_span(int(s.war_in))]
	if int(s.war_mine) > 0:
		return "You declared war on %s. It starts in %s. Signing peace before then stops it." % [nm, Contract.game_span(int(s.war_mine))]
	return ""

## How a town falls (sim/civs/town_fight.gd), in real time at normal speed.
static func take_text() -> String:
	return "To take one of their towns, hold its plaza with your soldiers for %d seconds while no defender is near." % (TownFight.HOLD_TICKS / Defs.TICK_RATE)

const COST_ROWS := 4

## What declaring war costs, before the click.
static func declare_text(sim, me: int, cid: int) -> String:
	var nm := name_of(sim, cid)
	var all: Array = Diplo.declare_cost(sim, me, cid)
	if all.is_empty():
		return ""
	var s := "War with %s starts one day after you declare it. They stop trading with you and like you less at once: %d now, %d after." % [
		nm, int(all[0][1]), int(all[0][2])]
	if all.size() == 1:
		return s + " You know no other civilization, so nobody else hears of it."
	var others := PackedStringArray()
	for e in all.slice(1, 1 + COST_ROWS):
		others.append("%s %d now, %d after" % [name_of(sim, int(e[0])), int(e[1]), int(e[2])])
	s += " Every other civilization you know likes you less too: %s" % "; ".join(others)
	return s + (" and %d more." % (all.size() - 1 - COST_ROWS) if all.size() > 1 + COST_ROWS else ".")

## The demand of a civ whose soldiers are about to leave for my town, {} = none.
static func demand_of(sim, cid: int, me: int) -> Dictionary:
	return sim.civ_war.demand_of(sim, cid, me) if sim.get("civ_war") != null else {}

## A paper's state in plain words, with the civ's own reason. [text, tone]
static func state_line(sim, d: Dictionary) -> Array:
	var nm := name_of(sim, int(d.civ))
	var t := int(sim.tick)
	var why := Diplo.reason_text(String(d.why))
	match String(d.state):
		"waiting":
			return ["%s answers in %s." % [nm, Contract.game_span(maxi(1, int(d.at) - t))], 0]
		"offered":
			var o := "Open for %s." % Contract.game_span(maxi(1, int(d.at) - t))
			if int(demand_of(sim, int(d.civ), int(d.pid)).get("id", 0)) == int(d.id):
				o = "Their soldiers leave in %s. Sign it before then and they stay home." % Contract.game_span(maxi(1, int(d.at) - t))
			return [(why + " " + o) if int(d.prev) > 0 and why != "" else o, 0]
		"signed":
			var l := Diplo.left(d, t)
			if l < 0:
				return ["Signed. It has no end date.", 1]
			var r := " Then they say if they renew it." if int(d.renew) == 1 else ""
			return ["Signed. It %s %s.%s" % ["ends soon, in" if soon(sim, d) else "ends in", Contract.game_span(l), r], 2 if soon(sim, d) and r == "" else 1]
		"countered":
			return ["Answered with other terms.", 0]
		"declined":
			if int(d.by) == 1:
				return ["You said no.", 0]
			return ["You took it back.", 0] if String(d.why) == "" else ["%s said no. %s" % [nm, why], 2]
		"lapsed":
			return ["It ran out without an answer.", 0]
		"ended":
			return [("It ended. " + why) if String(d.why) in ["over", "gone"] else "%s did not renew it. %s" % [nm, why], 0]
		"broken":
			if String(d.why) == "":
				return ["You broke it.", 2]
			return [("Broken. " if String(d.why) == "unpaid" else "%s cancelled it. " % nm) + why, 2]
		"done":
			return ["Signed and done.", 1]
	return ["", 0]

## What breaking costs, before anything is pressed. i = one term, -1 = all of it.
static func cost_text(sim, d: Dictionary, i := -1) -> String:
	var c: int = engine(sim).break_cost(sim, d, i)
	var nm := name_of(sim, int(d.civ))
	var s := "Breaking %s costs %d standing with %s." % ["it" if i < 0 else "this part", c, nm]
	if i >= 0 and Diplo.breaks_all(d, i):
		s = "Breaking this part breaks all of it. That costs %d standing with %s." % [c, nm]
	if Diplo.ends_peace(d, i) and engine(sim).papers_of(int(d.pid), "signed", int(d.civ)).filter(Diplo._keeps_peace).size() < 2:
		s += " It ends the peace too. If they are still angry, they can go to war a day after they warn you."
	return s
