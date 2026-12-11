extends RefCounted
## v0.2.1 lane arms2: public vs private, told apart in both modes (Owen: "there needs to be an abvious thing so you
## can tell public stuff from private stuff the government cant use").
##   - the family number (ViewApi.crest) with citizens off: the owner id, stable, never a UI-side fallback
##   - "Private - run by Family N" on a private thing's panel in both modes, once (ownership_view.with_own_line)
##   (the family pennant on the map: tests/test_arms2_pennant.gd)

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const OwnView = preload("res://game/ownership_view.gd")
const MarketPanel = preload("res://ui/arms_market_panel.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const AS = preload("res://tests/test_army_screen.gd")
const UI = preload("res://tests/test_arms_market_ui.gd")
const CV = preload("res://tests/test_citizen_view.gd")

const SEED := 7272

## [sim, family smithy ids (owners 2, 3, 5), a public smithy id] in a citizens-off world.
static func _world() -> Array:
	var s = AS._with_barracks(SEED)[0]
	var c = s.colony
	if c.get("arms_market") == null:
		ColonyArmy.arms_init(c)
	if c.tech != null:
		c.tech.unlock_all(true)
	var fam := UI.family_shops(c)
	var p := UI._spot(c, "smithy")
	var pid: int = c.place("smithy", p.x, p.y) if p.x >= 0 else 0
	if pid > 0:
		c.complete(c.building(pid))
	return [s, fam, pid]

func test_arms2_family_number_citizens_off(t) -> void:
	var w := _world()
	var s = w[0]
	var fam: Array = w[1]
	t.check(ViewApi.cit(s) == null and fam.size() == 3, "a citizens-off world with 3 family smithies")
	if fam.size() < 3:
		return
	for k in 3:
		var own := int(s.colony.building(int(fam[k])).own)
		t.check(ViewApi.crest(s, own) == own and own == [2, 3, 5][k], "family %d: its number is its id (%d)" % [own, ViewApi.crest(s, own)])
		t.check(MarketPanel.family_n(s, own) == own, "the market panel shows the same number")
	t.check(ViewApi.crest(s, 0) == 0 and ViewApi.crest(s, -3) == 0, "no household: 0")
	t.check(ViewApi.crest(null, 5) == 0, "no sim: 0")
	# stable: the number is what the building saves
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	var b2 = s2.colony.building(int(fam[2]))
	t.check(b2 != null and ViewApi.crest(s2, int(b2.own)) == 5, "after save / load: still Family 5")

func test_arms2_family_number_citizens_on(t) -> void:
	var cs = CV._cit_sim(4242, 3)
	var c = ViewApi.cit(cs)
	t.check(c != null, "citizens on")
	if c == null:
		return
	for hid in c.hh.crest.size():
		if c.hh.is_alive(hid):
			t.check(ViewApi.crest(cs, hid) == int(c.hh.crest[hid]), "citizens on: the household's crest")
			break

func test_arms2_own_line_both_modes(t) -> void:
	var w := _world()
	var s = w[0]
	var fam: Array = w[1]
	var pid: int = w[2]
	if fam.size() < 3 or pid <= 0:
		t.check(false, "test setup (%d shops, public %d)" % [fam.size(), pid])
		return
	var fb = s.colony.building(int(fam[2]))
	var pb = s.colony.building(pid)
	t.check(OwnView.own_line(s, fb) == OwnMarks.PRIVATE_LINE % 5, "citizens off: a family thing says whose (%s)" % OwnView.own_line(s, fb))
	t.check(OwnView.with_own_line(s, fb, "x") == OwnMarks.PRIVATE_LINE % 5 + "\nx", "on top of the panel text")
	t.check(OwnView.own_line(s, pb) == "" and OwnView.with_own_line(s, pb, "x") == "x", "citizens off: public things say nothing")
	t.check(OwnView.own_line(s, null) == "", "no building: nothing")

func scene_test_arms2_shop_panel_one_private_line(t) -> void:
	var w := _world()
	var s = w[0]
	var fam: Array = w[1]
	if fam.size() < 3:
		t.check(false, "test setup")
		return
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	hud.show_building(s, int(fam[2]))
	var txt := String(hud._info.text)
	t.check(txt.begins_with(OwnMarks.PRIVATE_LINE % 5), "leads with Family 5's line:\n%s" % txt)
	t.check(txt.count("Private") == 1, "one private line, not two:\n%s" % txt)
	t.check(txt.contains("government can't use its arms"), "the shop line still says the arms aren't the government's")
	hud.queue_free()
