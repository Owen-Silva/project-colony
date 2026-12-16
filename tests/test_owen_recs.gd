extends RefCounted
## Lane owen-recs (Owen 12-16, "your recs for all"): E outposts unlock with Logistics, before Boatbuilding (docks stay
## on Boatbuilding); every place that names the outpost's tech agrees (row, sim lock, build-row lock line, tech card).
## F Add crew always takes someone while anyone is idle (tests below the E block).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")
const Outp = preload("res://sim/outposts.gd")
const Contract = preload("res://ui/contract.gd")
const TechScreen = preload("res://ui/tech_screen.gd")

const SEED := 4242

# --- E. outposts on Logistics ------------------------------------------------------------------------------------

func test_owen_recs_outpost_on_logistics(t) -> void:
	t.check(String(Defs.bdef("outpost").tech) == "logistics", "the Outpost row's tech is Logistics")
	var lg := {}
	var bb := {}
	for n in Tech.NODES:
		if n.id == "logistics":
			lg = n
	for n in Tech.TRANSPORT_NODES:
		if n.id == "boatbuilding":
			bb = n
	t.check(not lg.is_empty() and not bb.is_empty(), "both nodes exist")
	t.check(Array(bb.req).has("logistics"), "Logistics comes before Boatbuilding (a req of it)")
	t.check(int(lg.cost) < int(bb.cost), "and costs less: %d < %d" % [int(lg.cost), int(bb.cost)])
	t.check(Array(bb.kinds) == ["dock"], "Boatbuilding still unlocks the Dock only")
	var s = Sim.new()
	s.new_game(SEED)
	var c = s.colony
	c.tech.done.erase("logistics")
	c.tech.done.erase("boatbuilding")
	var x: int = c.home.x
	var y: int = c.home.y
	t.check(not c.tech.kind_unlocked("outpost"), "locked before Logistics")
	t.check(Outp.outpost_error(null, c, x, y) == "locked: research Logistics first",
		"sim lock: '%s'" % Outp.outpost_error(null, c, x, y))
	t.check(Contract.locked_text(s, "outpost") == "Needs the Logistics tech: porters carry goods home from far camps",
		"build row: '%s'" % Contract.locked_text(s, "outpost"))
	c.tech.done["logistics"] = true
	t.check(c.tech.kind_unlocked("outpost"), "open with Logistics alone")
	t.check(Contract.locked_text(s, "outpost") == "", "no lock line with Logistics")
	t.check(not c.tech.kind_unlocked("dock"), "the dock still needs Boatbuilding")
	t.check(Contract.locked_text(s, "dock").contains("Boatbuilding"), "dock lock: '%s'" % Contract.locked_text(s, "dock"))
	c.tech.done["boatbuilding"] = true
	t.check(c.tech.kind_unlocked("dock"), "dock with Boatbuilding")

func test_owen_recs_tech_card_lists_outpost(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var tech = s.colony.tech
	var lg := TechScreen.describe(tech, "logistics")
	t.check(lg.contains("Unlocks: Outpost."), "the Logistics card lists the Outpost: %s" % lg)
	var bb := TechScreen.describe(tech, "boatbuilding")
	t.check(bb.contains("Unlocks: Dock.") and not bb.contains("Outpost"), "the Boatbuilding card lists the Dock only: %s" % bb)
	var cv := TechScreen.describe(tech, "civics")
	t.check(cv.contains("Unlocks: Town Hall.") and not cv.contains("Outpost"), "other cards unchanged: %s" % cv)
