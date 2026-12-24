extends RefCounted
## Lane v030-clicks items 11 and 13: the words on the cards say what the sim does. Red before: ui/colony_hud.gd
## building_lines ended every site with "Idle colonists haul and build." and dropped the idle reasons (S3_STATUS),
## ui/econ/page_officials.gd levers_text said "No levers yet", and ui/army_screen.gd said recruits fight at half strength.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const CH = preload("res://ui/colony_hud.gd")
const Officials = preload("res://ui/econ/page_officials.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const B = preload("res://sim/army/barracks.gd")
const CommandsG = preload("res://sim/commands.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const ArmyT = preload("res://tests/test_army_screen.gd")

const SEED := 424242

static func _town(cit: bool):
	var s = Sim.new()
	Sim.citizens_new_worlds = cit
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	s.step()                         # the families arrive with the first tick
	return s

static func _site(c, kind: String, dx: int, own := 0) -> Dictionary:
	var b: Dictionary = c._new_building(kind, c.home.x + dx, c.home.y + 4)
	b["own"] = own
	c._add_building(b)
	return b

func test_clicks_site_says_who_builds_it(t) -> void:
	var s = _town(true)
	var c = s.colony
	t.check(c.cit_host != null, "a town with families")
	if c.cit_host == null:
		return
	var cit = c.cit_host.cit
	var hid := int(c.agents[0].hh)
	t.check(hid > 0, "the first colonist has a family (%d)" % hid)
	for r in Defs.RES_COUNT:
		cit.hh.claims[hid * Defs.RES_COUNT + r] = 9      # it holds some of everything: not "saving up"
	var pub: Array = CH.building_lines(s, _site(c, "shelter", 6))
	t.check(pub.has("The works crew or your hero builds this."), "a public site (%s)" % [pub])
	var fam: Array = CH.building_lines(s, _site(c, "shelter", 12, hid))
	t.check(fam.has("Its family brings the goods and builds this."), "a family's own site (%s)" % [fam])
	for lines in [pub, fam]:
		t.check(not lines.has("Idle colonists haul and build."), "the old line is gone in a town with families")

func test_clicks_site_line_without_families_stays(t) -> void:
	var s = _town(false)
	var lines: Array = CH.building_lines(s, _site(s.colony, "shelter", 6))
	t.check(lines.has("Idle colonists haul and build."), "no families: anyone idle builds (%s)" % [lines])

## A finished farm without a field, and every idle reason, reach the panel.
func test_clicks_panel_says_why_a_crew_is_idle(t) -> void:
	var s = _town(false)
	var c = s.colony
	var b := _site(c, "farm", 8)
	c.complete(b)
	b.field = []
	var st: String = c.building_status(b)
	t.check(st == "no fields", "the sim says 'no fields' (%s)" % st)
	var lines: Array = CH.building_lines(s, b)
	t.check(lines.has("Status: no fields"), "and so does the panel (%s)" % [lines])
	for w in ["storage full", "nothing in range", "no orders"]:
		t.check(CH.S3_STATUS.has(w), "the panel spells out '%s'" % w)

func test_clicks_offices_without_levers(t) -> void:
	for r in DE.ROLE_COUNT:
		var rid: String = DE.ROLE_IDS[r]
		var w: String = Officials.levers_text(r)
		t.check(not w.contains("No levers yet") and not w.contains("_"), "%s: plain words (%s)" % [rid, w])
		if rid == "anticorruption" or rid == "statistics":
			t.check(w.begins_with("Job: "), "%s says its job (%s)" % [rid, w])
		elif rid == "energy" or rid == "regulator":
			t.check(w == "Arrives in a later update.", "%s waits (%s)" % [rid, w])
		elif rid == "transport":
			t.check(w.contains("freight price limit") and w.contains("freight cover"), "transport names its levers (%s)" % w)

# --- 11: what training does ---

func _recruits(t, cls: String) -> Array:
	var r: Array = ArmyT._with_barracks(ArmyT.SEED)
	var s = r[0]
	t.check(int(r[1]) > 0, "a finished barracks")
	if int(r[1]) <= 0:
		return [null, null]
	s.colony.add_colonists(20)
	ArmyT._apply_now(s, [CommandsG.recruit(0, int(r[1]), "militia", 2)])
	s.step()
	if cls != "militia":             # the row a crewed soldier has: its class index first
		for i in B.CLASSES.size():
			if String(B.CLASSES[i].id) == cls:
				s.colony.mil.sol[s.colony.mil.sol.keys()[0]][0] = i
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	return [s, scr]

func scene_test_clicks_training_words(t) -> void:
	for cls in ["militia", "cannon"]:
		var w := _recruits(t, cls)
		var scr = w[1]
		if scr == null:
			return
		var l = scr.root.find_child("TrainTakes", true, false)
		t.check(l != null and l.text.contains("Recruits can fight now") and not l.text.contains("half strength"),
			"%s: what training does (%s)" % [cls, l.text if l != null else "no line"])
		var cr = scr.root.find_child("CrewTakes", true, false)
		if cls == "militia":
			t.check(cr == null, "no crew in training: no line about crews")
		else:
			t.check(cr != null and cr.text.contains(ArmyScreen._fmt_ticks(B.CREW_TICKS)), "a gun crew in training: how long crews take")
		scr.free()
