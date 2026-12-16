extends RefCounted
## Lane fs-fix-ui (play-1216b round 2): HUD / panel clarity fixes, the pure parts.

const Defs = preload("res://sim/defs.gd")
const WaypointMarkers = preload("res://game/waypoint_markers.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const AutomationPanel = preload("res://ui/automation_panel.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const WorldStore = preload("res://game/world_store.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const GovScreen = preload("res://ui/gov_screen.gd")

class FakeColony:
	var cit_host = true
	var orders = null
	var agents: Array = []
	func population() -> int:
		return agents.size()

class FakeTown:
	var bs := {7: {"kind": "house"}, 9: {"kind": "campfire"}}
	func building(id: int):
		return bs.get(id)
	static func is_housing_kind(kind: String) -> bool:
		return kind == "house"

## "Last knocked out / N t": tiles spelled out; the world pin lasts one game day and never shows inside the town.
func test_ko_marker_rules(t) -> void:
	t.check(WaypointMarkers.dist_text(1) == "1 tile" and WaypointMarkers.dist_text(19) == "19 tiles",
		"distance text %s / %s" % [WaypointMarkers.dist_text(1), WaypointMarkers.dist_text(19)])
	var home := Vector2i(1000, 500)
	var far := Vector2i(1060, 500)
	t.check(WaypointMarkers.ko_shows(far, home, 100, 100), "a fresh knock-out out of town shows")
	t.check(WaypointMarkers.ko_shows(far, home, 100, 100 + Defs.DAY_TICKS - 1), "still shows just before a game day")
	t.check(not WaypointMarkers.ko_shows(far, home, 100, 100 + Defs.DAY_TICKS), "gone after a game day")
	t.check(not WaypointMarkers.ko_shows(Vector2i(1010, 505), home, 100, 100), "hidden inside the town")

## Item 4: "People N (all working)" while family members stood idle (a family job, no building, no task, no area).
func test_people_line_counts_idle_family_members(t) -> void:
	var c := FakeColony.new()
	var busy := {"id": 1, "b": 0, "gov": 0, "job": DC.Job.COMMONS, "task": {"k": "gather"}}
	var idle := {"id": 2, "b": 0, "gov": 0, "job": DC.Job.COMMONS, "task": {}}
	var area := {"id": 3, "b": 0, "gov": 0, "job": DC.Job.SITE, "task": {"ar": 4}}
	var inside := {"id": 4, "b": 7, "gov": 0, "job": DC.Job.BUILDING, "task": {}}
	var rest := {"id": 5, "b": 0, "gov": 0, "job": DC.Job.NONE, "task": {}}
	var crew := {"id": 6, "b": 0, "gov": 1, "job": DC.Job.CREW, "task": {}}
	c.agents = [busy, area, inside]
	var ip := ColonyHud.idle_parts(c)
	t.check(ip == Vector2i(0, 0) and ColonyHud.colonists_text(c, ip).ends_with("(all working)"),
		"everyone busy: all working (%s)" % str(ip))
	c.agents = [busy, idle, area, inside, rest, crew]
	ip = ColonyHud.idle_parts(c)
	t.check(ip == Vector2i(1, 2), "idle family member and resting one counted, crew unassigned (%s)" % str(ip))
	var line := ColonyHud.colonists_text(c, ip)
	t.check(not line.contains("all working") and line.contains("2 resting") and line.contains("1 unassigned"),
		"the line names them: '%s'" % line)

## Item 6: the research hut's Keep row names what it keeps ("planks"), not "each".
func test_keep_row_names_its_input(t) -> void:
	t.check(AutomationPanel.keep_word({"kind": "research_hut"}) == "planks",
		"research hut keeps planks ('%s')" % AutomationPanel.keep_word({"kind": "research_hut"}))
	t.check(AutomationPanel.keep_word({"kind": "sawmill"}) == "logs", "sawmill keeps logs ('%s')" % AutomationPanel.keep_word({"kind": "sawmill"}))

## Item 7: People rows say the whole plan in one line where they can; a full home's reason is not a contradiction.
func test_people_row_text(t) -> void:
	var PeopleScreen = load("res://ui/people_screen.gd")
	var c := {"crest": 2, "size": 2, "plan": {"state": "supplying", "kind": "forager"}, "home": 1}
	t.check(PeopleScreen.row_text(c) == "Family 2 (2) Supplying forager", "row '%s'" % PeopleScreen.row_text(c))

## Create New World at 1280x720: the Difficulty buttons sit right under World type, so they show before
## the More options list has to scroll (they were the cut-off row above Create / Cancel).
func scene_test_create_form_difficulty_near_top(t) -> void:
	var m = TitleMenu.new()
	m.store = WorldStore.new(t.tmp_dir + "fsfixui_worlds/")
	var p = UiPrefs.new()
	p.path = t.tmp_dir + "fsfixui_prefs.cfg"
	m.prefs = p
	m.version_text = "test build"
	t.root.add_child(m)
	m.open()
	m.show_page("create")
	var chill := m.find_child("Diff_Chill", true, false) as Control
	var typ := m.find_child("Type_Sandbox", true, false) as Control
	t.check(chill != null and typ != null, "the create form has World type and Difficulty buttons")
	if chill != null and typ != null:
		var drow := chill.get_parent()
		var trow := typ.get_parent()
		t.check(drow.get_parent() == trow.get_parent() and drow.get_index() <= trow.get_index() + 2,
			"Difficulty is the row after World type and its note (rows %d / %d)" % [trow.get_index(), drow.get_index()])
	m.get_parent().remove_child(m)
	m.free()

## "Sheltered 22/26 (shelter places 64)" was red with free places: it now says who is out and why, and goes red
## only for a real shortage (nowhere to go), not for people still walking in or working late by a fire.
func test_shelter_line_says_who_is_out(t) -> void:
	var c := FakeTown.new()
	var ag := func(inside: bool, k: String, path: Array, dest: int, w: bool) -> Dictionary:
		return {"inside": inside, "down": false, "path": path, "task": {"k": k, "dest": dest, "w": w}}
	var walking: Array = [ag.call(true, "shelter", [], 7, true), ag.call(false, "shelter", [Vector2i(1, 1)], 7, false),
		ag.call(false, "shelter", [Vector2i(2, 2)], 7, false), ag.call(false, "chop", [], 0, true)]
	var n := SurvivalHud.shelter_out(walking, c)
	t.check(int(n.walk) == 2 and int(n.late) == 1, "two walking in, one working late: %s" % n)
	t.check(SurvivalHud.shelter_why(n) == "2 walking in, 1 working late by a fire", "the reason text: %s" % SurvivalHud.shelter_why(n))
	t.check(not SurvivalHud.shelter_bad(n, 64, 4), "walking in with 64 places is not red")
	var stuck: Array = [ag.call(false, "shelter", [], 9, true), ag.call(false, "shelter", [], 7, true), ag.call(false, "shelter", [], 0, false)]
	var m := SurvivalHud.shelter_out(stuck, c)
	t.check(int(m.fire) == 1 and int(m.stuck) == 2, "one at a campfire, two with no way to a bed: %s" % m)
	t.check(SurvivalHud.shelter_bad(m, 64, 3), "nowhere to go is red")
	t.check(SurvivalHud.shelter_bad({}, 4, 5), "fewer places than people is red")
	t.check(SurvivalHud.shelter_why({}) == "", "nobody out, no reason text")

## fs-fix-ui 11: a public row's + is off only when every place is kept; the text shows a lowered count.
func test_pub_staff_plus_rules(t) -> void:
	t.check(GovScreen.pub_staff_text(1, 2, 2) == "1 of 2" and GovScreen.pub_staff_text(1, 1, 2) == "1 of 2 (keep 1)",
		"full keep: '1 of 2'; lowered: '1 of 2 (keep 1)' (%s)" % GovScreen.pub_staff_text(1, 1, 2))
	t.check(GovScreen.pub_up_tip(2, 2).begins_with("All 2 places here are already kept"), GovScreen.pub_up_tip(2, 2))
	t.check(GovScreen.pub_up_tip(1, 2) == "Keep one more worker here (1 of 2 places kept)", GovScreen.pub_up_tip(1, 2))
