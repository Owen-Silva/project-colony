extends RefCounted
## Lane ui-words: why bread is short while wheat or flour lies unsold. The Overview's Advisor names the step that is
## missing between the grain and the loaf (qa-1221-play N3: 2,505 wheat for sale, no bread, and no screen said why).
## Read only; every word comes from the sim:
##  - the market snapshot: units for sale, and how much of the bread asked for was not there (short_bp);
##  - the firms snapshot: private mills and bakeries and their workers;
##  - the colony: the town's own mills and bakeries: finished, crewed, reachable, and with grain in them.
## A building a firm took over at the charter is counted as that firm (econ.firm_of_building), not twice.

const DE = preload("res://sim/econ/defs_econ.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")

const SHORT_BP := 500        # bread is "short" when at least 5% of what people wanted was not for sale
const PILE_MIN := 50         # units waiting before a pile is worth a line

## [kind, what goes in, what comes out], from the loaf back to the grain.
const STEPS := [["bakery", "flour", "bread"], ["mill", "wheat", "flour"]]

## {} = nothing to say. Otherwise {"kind", "input", "n", "sold" (true = for sale on the market, false = in the town
## stores), "why" (a key of SAY)}.
static func missing(sim, s: Dictionary) -> Dictionary:
	var m: Dictionary = s.get("market", {})
	if sim == null or not m.has("short_bp") or not m.has("supply"):
		return {}
	var c = Contract.colony(sim)
	if c == null or not "stock" in c or not "econ" in c or c.econ == null:     # a stand-in colony (tests): nothing to read
		return {}
	if int(m.short_bp[DE.GOOD_IDS.find("bread")]) < SHORT_BP:
		return {}
	for st in STEPS:
		var for_sale := int(m.supply[DE.GOOD_IDS.find(st[1])])
		var stored := int(c.stock[Defs.RES_IDS.find(st[1])])
		if maxi(for_sale, stored) < PILE_MIN:
			continue                     # nothing piled up in front of this step: the gap is further back
		var why := _why(c, s, st[0], Defs.RES_IDS.find(st[1]))
		if why == "":
			return {}                    # this step works: the pile is on its way
		return {"kind": st[0], "input": st[1], "n": maxi(for_sale, stored), "sold": for_sale >= stored, "why": why}
	return {}

## What stops this step: "" = a mill (or bakery) is working; otherwise the reason of the one that got furthest
## (RANK), because that one is the quickest to put right.
const RANK := ["none", "building", "no_route", "firm_no_crew", "no_crew", "no_input"]
static func _why(c, s: Dictionary, kind: String, r_in: int) -> String:
	var got := 0
	var f: Dictionary = s.get("firms", {})
	var kinds = f.get("kind", [])
	for i in kinds.size():
		if int(kinds[i]) < 0 or String(DE.SECTORS[int(kinds[i])].kind) != kind:
			continue
		if int(f.status[i]) != DE.FS_ACTIVE and int(f.status[i]) != DE.FS_DISTRESS:
			continue
		if int(f.workers[i]) > 0:
			return ""
		got = maxi(got, RANK.find("firm_no_crew"))
	for b in c.buildings:
		if String(b.kind) != kind or c.econ.firm_of_building(int(b.id)) >= 0:
			continue
		var why := ""
		if not b.done:
			why = "building"
		elif _no_way(c, b):
			why = "no_route"
		elif int(b.workers) <= 0:
			why = "no_crew"
		elif int(b.inp[r_in]) + int(b.inp_inc[r_in]) <= 0:
			why = "no_input"
		else:
			return ""
		got = maxi(got, RANK.find(why))
	return RANK[got]

## The building panel's own test for "crews can't get here" (load, not preload: the hud preloads half the UI).
static func _no_way(c, b: Dictionary) -> bool:
	return load("res://ui/colony_hud.gd").no_walk_route_line(c, b) != ""

const SAY := {
	"none": "there is no %s. Build one.",
	"building": "the %s is not finished yet.",
	"no_route": "no way to carry it to the %s.",
	"firm_no_crew": "the private %s has no workers.",
	"no_crew": "the %s has no workers. Add some.",      # only while the player can: see _crew_why
	"no_input": "none of it reaches the %s.",
}

## The Advisor's line, "" = nothing to say.
static func line(sim, s: Dictionary) -> String:
	var d := missing(sim, s)
	if d.is_empty():
		return ""
	if d.why == "no_crew":
		var why := _crew_why(Contract.colony(sim), d.kind)
		if why != "":
			return crew_line(d.kind, why)
	return "Bread is short and %s %s %s: " % [preload("res://ui/econ/econ_ui.gd").num(int(d.n)), d.input,
		"is unsold" if d.sold else "is in store"] + String(SAY[d.why]) % d.kind

const SOON := "Free crew go there soon."

## Lane v033-join: what holds the crew back from the town's empty mill (or bakery), in the words its row on the Works crew
## page has (host_colony.gd pub_staff_why). The Advisor said "Add some." while that row's + was grey. "" = the player
## stopped it himself, so + works: "Add some." is right.
static func _crew_why(c, kind: String) -> String:
	if not "cit_host" in c or c.cit_host == null:
		return ""
	var first := ""
	for r: Dictionary in c.cit_host.pub_staff_rows():
		if r.kind != kind or int(r.staff) > 0 or _no_way(c, c.building(int(r.id))):
			continue                     # the line is about a mill they can reach (_why): that one's row
		if int(r.want) <= 0:
			return ""
		if first == "":
			first = String(r.why) if String(r.why) != "" else SOON
	return first

## That reason as an Advisor line: its first sentence, as the row shows it (load: gov_screen.gd preloads half the UI).
## The row says "above" of the crew's places; from here they are on the Works crew page.
static func crew_line(kind: String, why: String) -> String:
	var face: String = load("res://ui/gov_screen.gd").pub_why_face(why).replace(" above.", " in Works crew.")
	var at := face.find(": ")          # one colon is enough: what to do about it is its own sentence
	if at >= 0:
		face = face.left(at) + ". " + face.substr(at + 2, 1).to_upper() + face.substr(at + 3)
	return "Bread is short and the %s has no workers: %s" % [kind, face.left(1).to_lower() + face.substr(1)]
