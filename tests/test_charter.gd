extends RefCounted
## Lane charter: the Town Hall and the town charter (sim/charter.gd, Defs town_hall, Tech "civics", ui/charter_panel.gd).
## Tech gate, build, sign through the building panel's action, econ chartered, Economy menu unlocked, a second sign
## refused, the econ_charter command refused without a finished hall, one hall per colony, and a save made by main
## 3fd5885 (before this lane) loading and reaching the charter.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const CharterPanel = preload("res://ui/charter_panel.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const Inventory = preload("res://ui/inventory.gd")
const TechScreen = preload("res://ui/tech_screen.gd")

const SEED := 4242
const PRE_SAVE := "res://tests/fixtures/charter_pre_save_3fd5885.json"

static func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	return s

## A finished Town Hall near the crate (Civics researched first). Returns its id (0 = no spot).
static func _hall(s) -> int:
	var c = s.colony
	c.tech.unlock("civics")
	var p: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
	if p.x < 0:
		return 0
	var id: int = c.place_checked(Charter.KIND, p.x, p.y)
	if id != 0:
		c.debug_complete(id)
	return id

static func _send(s, cmd: Dictionary) -> void:
	cmd["tick"] = s.tick
	s.enqueue(cmd)
	s.step()

static func _last_event(s) -> String:
	return String(s.events[s.events.size() - 1]) if not s.events.is_empty() else ""

func test_charter_defs_and_tech_node(t) -> void:
	var d: Dictionary = Defs.bdef("town_hall")
	t.check(Defs.BUILD_ORDER_S3.has("town_hall") and d.size == Vector2i(3, 3) and d.tech == "civics", "town_hall def: %s" % d)
	t.check(d.cost.size() == Defs.RES_COUNT and not Defs.burns("town_hall") and bool(d.get("unique", false)), "cost padded, stone, unique")
	var tech = Tech.new()
	var n: Dictionary = tech.node("civics")
	t.check(not n.is_empty() and n.req == ["logistics"] and n.kinds == ["town_hall"], "civics node: %s" % n)
	# Prereqs come earlier in NODES (the tree's rule), and civics sits next to logistics, not at the end (merge-friendly).
	var ids: Array = []
	for x in Tech.NODES:
		ids.append(String(x.id))
	t.check(ids.find("logistics") < ids.find("civics") and ids.find("civics") < ids.size() - 1, "civics after logistics: %s" % [ids])
	for x in Tech.NODES:
		if String(x.id) != "civics":
			t.check(not (int(x.col) == int(n.col) and int(x.row) == int(n.row)), "civics' cell is free (%s)" % x.id)

func test_charter_tech_gate_and_build(t) -> void:
	var s = _sim()
	var c = s.colony
	var p: Vector2i = Vector2i(c.home.x + 4, c.home.y + 4)
	t.check(c.placement_error("town_hall", p.x, p.y).begins_with("locked: research Civics"), "locked before Civics: '%s'" % c.placement_error("town_hall", p.x, p.y))
	t.check(not c.tech.available("civics"), "civics needs logistics first")
	c.tech.unlock("work_orders")
	c.tech.unlock("logistics")
	t.check(c.tech.available("civics"), "civics researchable after logistics")
	t.check(c.tech.set_current("civics") == "", "civics can be the current project")
	c.tech.add_points(c.tech.cost("civics"))
	t.check(c.tech.unlocked("civics") and c.tech.kind_unlocked("town_hall"), "civics researched: town hall unlocked")
	var spot: Vector2i = Sandbox._spot(s, "town_hall", c.home)
	t.check(spot.x >= 0, "a spot for the hall")
	var n0: int = c.buildings.size()
	_send(s, Commands.place(s.tick, "town_hall", spot.x, spot.y))
	t.check(c.buildings.size() == n0 + 1 and c.buildings[n0].kind == "town_hall" and not c.buildings[n0].done, "placed as a construction site")
	var spot2: Vector2i = Vector2i(spot.x + 6, spot.y)
	t.check(c.placement_error("town_hall", spot2.x, spot2.y) == "the colony already has a Town Hall", "only one: '%s'" % c.placement_error("town_hall", spot2.x, spot2.y))
	# Not finished yet: the command is refused (sim/charter.gd) and the town stays a camp.
	_send(s, CE.charter(s.tick))
	t.check(not Charter.chartered(c) and _last_event(s).begins_with("Finish the Town Hall"), "site: refused ('%s')" % _last_event(s))
	c.debug_complete(int(c.buildings[n0].id))
	t.check(Charter.hall_done(c), "hall finished")

func test_charter_refused_without_hall(t) -> void:
	var s = _sim()
	_send(s, CE.charter(s.tick))
	t.check(s.colony.econ == null and _last_event(s).begins_with("Build the Town Hall first"), "no hall: refused ('%s')" % _last_event(s))
	# Console /charter stays a cheat (no hall needed).
	_send(s, Commands.cheat(s.tick, "charter", []))
	t.check(Charter.chartered(s.colony), "/charter still charters")

func test_charter_sign_twice_refused(t) -> void:
	var s = _sim()
	t.check(_hall(s) != 0, "hall built")
	_send(s, CE.charter(s.tick))
	var c = s.colony
	t.check(Charter.chartered(c) and Charter.currency_name(c) != "", "chartered, currency %s (%s)" % [Charter.currency_name(c), Charter.currency_symbol(c)])
	t.check(_last_event(s).contains(Charter.currency_name(c)), "the sim says so: '%s'" % _last_event(s))
	var h0: int = c.econ.h
	_send(s, CE.charter(s.tick))
	t.check(_last_event(s) == "The town already has a charter.", "second sign refused: '%s'" % _last_event(s))
	t.check(Charter.chartered(c) and c.econ.h == h0, "economy untouched by the second sign")

## Lane charter-handover (was v016's refusal): a self-running citizens world signs at its finished Town Hall. The panel's
## Sign button is enabled and says what signing does to the families; the command charters the economy and the
## citizens layer hands over (every good public, no claims left). The same seed without citizens still signs.
## (The handover in depth: tests/test_citizens_charter.gd.)
func test_charter_signs_in_citizens_world(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	s.step()                       # the landing party arrives on the first step
	var c = s.colony
	t.check(c.cit != null and Charter.citizens_world(c), "citizens world")
	var id := _hall(s)
	t.check(id != 0 and Charter.hall_done(c), "finished Town Hall")
	var fams: int = c.cit.household_ids().size()
	var cp = CharterPanel.new()
	var sent: Array = []
	cp.command.connect(func(cmd: Dictionary): sent.append(cmd))
	cp.show_building(s, id)
	t.check(cp.visible and cp.sign_btn.visible and not cp.sign_btn.disabled, "hall panel: Sign shown and enabled")
	t.check(cp.info.text.contains(Charter.CITIZENS_NOTE), "what signing does is shown: '%s'" % cp.info.text)
	cp.press_sign()
	cp.press_confirm()
	t.check(sent.size() == 1 and String(sent[0].get("type", "")) == "econ_charter", "the panel sends the charter: %s" % str(sent))
	cp.free()
	t.check(Charter.refusal(c) == "", "not refused: '%s'" % Charter.refusal(c))
	_send(s, CE.charter(s.tick))
	t.check(c.econ != null and Charter.chartered(c), "signed: the economy runs (econ %s)" % c.econ)
	t.check(c.cit != null and c.cit.household_ids().size() == fams and c.cit.chartered, "families kept, handed over (%d)" % fams)
	t.check(c.cit.check_ledger() == "", "stock == public stores: '%s'" % c.cit.check_ledger())
	# Without citizens the same seed still signs, and the Sign button is enabled.
	var s2 = _sim()
	var id2 := _hall(s2)
	t.check(s2.colony.cit == null and id2 != 0, "non-citizens world with a hall")
	var cp2 = CharterPanel.new()
	cp2.show_building(s2, id2)
	t.check(cp2.sign_btn.visible and not cp2.sign_btn.disabled and cp2.info.text == CharterPanel.EXPLAIN, "non-citizens: Sign enabled")
	cp2.free()
	_send(s2, CE.charter(s2.tick))
	t.check(Charter.chartered(s2.colony), "non-citizens world: chartered")

const HALL_DESC := "The seat of the town. One per colony. Sign the town charter here to start money, taxes and businesses."

## Lane th-text: a citizens world (setup as test_charter_refused_in_citizens_world) and the same seed without citizens.
static func _worlds() -> Array:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	s.step()                       # the landing party arrives on the first step
	var s2 = _sim()
	s2.step()
	return [s, s2]

## Lane th-text: the Town Hall's text the player sees (Charter.desc) in a self-running citizens world says what signing
## does to the families (lane charter-handover); a world without citizens keeps Defs' text exactly; other kinds never change.
func test_charter_hall_text_by_world(t) -> void:
	var w := _worlds()
	var c = w[0].colony
	var c2 = w[1].colony
	t.check(Charter.citizens_world(c) and not Charter.citizens_world(c2), "one citizens world, one without")
	var base := String(Defs.BUILDINGS_S3[Charter.KIND].desc)
	t.check(base == HALL_DESC, "Defs text unchanged: '%s'" % base)
	var txt := Charter.desc(Charter.KIND, base, Charter.citizens_world(c))
	t.check(txt == Charter.CITIZENS_DESC and txt.ends_with(Charter.CITIZENS_NOTE), "citizens: the handover told: '%s'" % txt)
	t.check(txt.contains("business") and not txt.contains("charter here") and not txt.contains("start money"),
		"citizens: says what signing does: '%s'" % txt)
	t.check(Charter.desc(Charter.KIND, base, Charter.citizens_world(c2)) == HALL_DESC, "non-citizens: unchanged")
	var well := String(Defs.BUILDINGS_S3["well"].desc)
	t.check(Charter.desc("well", well, true) == well, "citizens: another kind's text unchanged")

const CIVICS_DESC := "Plan a Town Hall, where the camp can sign its town charter: money, taxes, wages and businesses."

## Lane th-text: the Civics tech's text (Charter.tech_desc: the tech screen's card tooltip and detail strip) doesn't tell
## a citizens world to sign the charter; a world without citizens keeps Tech's text exactly; other nodes never change.
func test_charter_civics_text_by_world(t) -> void:
	var w := _worlds()
	var s = w[0]
	var s2 = w[1]
	var base := String(s.colony.tech.node(Charter.CIVICS).desc)
	t.check(base == CIVICS_DESC, "Tech text unchanged: '%s'" % base)
	var txt := Charter.tech_desc(Charter.CIVICS, base, Charter.citizens_world(s.colony))
	t.check(txt == Charter.CIVICS_CITIZENS_DESC and txt.ends_with(Charter.CITIZENS_NOTE), "citizens: the handover told: '%s'" % txt)
	t.check(not txt.contains("can sign") and not txt.contains("money, taxes"), "citizens: no invitation to sign: '%s'" % txt)
	t.check(Charter.tech_desc(Charter.CIVICS, base, Charter.citizens_world(s2.colony)) == CIVICS_DESC, "non-citizens: unchanged")
	var roads := String(s.colony.tech.node("roads").desc)
	t.check(Charter.tech_desc("roads", roads, true) == roads, "citizens: another node's text unchanged")
	var ts = TechScreen.new()
	ts.hovered = Charter.CIVICS
	ts.refresh(s)
	t.check(String(ts.cards[Charter.CIVICS].tooltip_text) == Charter.CIVICS_CITIZENS_DESC, "citizens: card tooltip: %s" % ts.cards[Charter.CIVICS].tooltip_text)
	t.check(ts.detail.text.contains(Charter.CIVICS_CITIZENS_DESC) and not ts.detail.text.contains(CIVICS_DESC),
		"citizens: detail strip: %s" % ts.detail.text)
	t.check(String(ts.cards["roads"].tooltip_text) == roads, "citizens: roads card tooltip unchanged")
	ts.refresh(s2)                 # citizens off now: back to Tech's text
	t.check(String(ts.cards[Charter.CIVICS].tooltip_text) == CIVICS_DESC, "non-citizens: card tooltip: %s" % ts.cards[Charter.CIVICS].tooltip_text)
	t.check(ts.detail.text.contains(CIVICS_DESC), "non-citizens: detail strip: %s" % ts.detail.text)
	ts.free()

## Lane th-text: the same through the UI: the build dock's row tooltip and E's picker's hover tooltip for the Town Hall.
func scene_test_charter_hall_text_in_ui(t) -> void:
	var w := _worlds()
	var s = w[0]
	var s2 = w[1]
	var dock = BuildDock.new()
	t.root.add_child(dock)
	dock.refresh(s)
	var tip := String(dock.rows[Charter.KIND].tooltip_text)
	t.check(tip.contains(Charter.CITIZENS_DESC) and not tip.contains(HALL_DESC), "citizens: dock tooltip: %s" % tip)
	dock.refresh(s2)
	tip = String(dock.rows[Charter.KIND].tooltip_text)
	t.check(tip.contains(HALL_DESC) and not tip.contains(Charter.CITIZENS_NOTE), "non-citizens: dock tooltip: %s" % tip)
	t.root.remove_child(dock)
	dock.free()
	var inv = Inventory.new()
	t.root.add_child(inv)
	inv.open(s)
	inv._hover(Charter.KIND, inv.tiles[Charter.KIND])
	t.check(inv._tip_desc.text == Charter.CITIZENS_DESC, "citizens: picker tooltip: %s" % inv._tip_desc.text)
	inv.refresh(s2)                # citizens off now: the open tooltip is redrawn
	t.check(inv._tip_desc.text == HALL_DESC, "non-citizens: picker tooltip: %s" % inv._tip_desc.text)
	inv.close()
	t.root.remove_child(inv)
	inv.free()

## The building panel's action, headless: the panel shows only for a finished hall; Sign -> confirm -> the command.
func test_charter_panel_action(t) -> void:
	var s = _sim()
	var id := _hall(s)
	var c = s.colony
	var cp = CharterPanel.new()
	var sent: Array = []
	cp.command.connect(func(cmd: Dictionary): sent.append(cmd))
	cp.show_building(s, int(c.buildings[0].id))       # the crate
	t.check(not cp.visible, "hidden on the crate")
	cp.show_building(s, id)
	t.check(cp.visible and cp.sign_btn.visible and not cp.confirm_row.visible, "hall: Sign button")
	for w in ["money", "treasury", "taxes", "interest rate", "wages", "businesses"]:
		t.check(cp.info.text.contains(w), "explains '%s'" % w)
	cp.press_sign()
	t.check(cp.confirm_row.visible and not cp.sign_btn.visible and sent.is_empty(), "first press asks, sends nothing")
	t.check(cp.info.text.contains("Only %d people" % c.population()), "small-town warning under %d people" % Charter.WARN_POP)
	cp.press_cancel()
	t.check(cp.sign_btn.visible and not cp.confirm_row.visible and sent.is_empty(), "Not yet: back, nothing sent")
	cp.press_sign()
	cp.press_confirm()
	t.check(sent.size() == 1 and String(sent[0].type) == "econ_charter", "confirm sends econ_charter: %s" % [sent])
	cp.press_confirm()
	t.check(sent.size() == 1, "one command per confirm")
	t.check(cp.info.text.begins_with("Signing") and not cp.sign_btn.visible, "signing...")
	s.enqueue(sent[0])
	s.step()
	cp.refresh(s)
	t.check(Charter.chartered(c), "chartered through the panel's command")
	t.check(cp.info.text.contains("Signed") and cp.info.text.contains(Charter.currency_name(c)) and not cp.sign_btn.visible
		and not cp.confirm_row.visible, "after: signed + currency ('%s')" % cp.info.text)
	# simp-b: the goals column collapses while a building panel is open, so the pointer says to close this panel
	t.check(not CharterPanel.first_open(c) or cp.info.text.contains(CharterPanel.FIRST_HINT), "first steps open: the hint is shown")
	t.check(CharterPanel.FIRST_HINT.begins_with("Close this panel"), "the hint says to close the panel first")
	cp.free()

func test_charter_warning_threshold(t) -> void:
	var s = _sim()
	var c = s.colony
	t.check(CharterPanel.warning(c) != "", "warns at %d people" % c.population())
	c.add_colonists(Charter.WARN_POP - c.population())
	t.check(c.population() == Charter.WARN_POP and CharterPanel.warning(c) == "", "no warning at %d" % Charter.WARN_POP)

## A save written by main 3fd5885 (tools: a 600-tick Chill game, seed 4242, work orders + logistics researched,
## big storage in progress) loads, keeps its research, and can then research Civics, build the hall and sign.
func test_charter_old_save_loads(t) -> void:
	var text := FileAccess.get_file_as_string(PRE_SAVE)
	t.check(text.length() > 1000, "fixture readable (%d chars)" % text.length())
	var s = Sim.new()
	var err: String = SaveSystem.from_json(text, s)
	t.check(err == "", "old save loads: '%s'" % err)
	if err != "":
		return
	var c = s.colony
	t.check(s.tick == 600 and c.population() == 5 and c.buildings.size() == 1, "state kept: tick %d, %d people, %d buildings" % [s.tick, c.population(), c.buildings.size()])
	t.check(c.tech.unlocked("logistics") and c.tech.current == "big_storage" and c.tech.progress("big_storage") == 12, "research kept")
	t.check(not c.tech.unlocked("civics") and c.tech.available("civics") and c.econ == null and Charter.hall(c) == null, "civics open, no hall, no charter")
	for i in 30:
		s.step()
	var again = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), again) == "" and again.state_hash() == s.state_hash(), "re-save round trip")
	t.check(_hall(s) != 0, "hall built in the old world")
	_send(s, CE.charter(s.tick))
	t.check(Charter.chartered(c), "old world chartered at its hall")

## The real wiring: main's building panel -> hud command -> sim -> econ; the Economy menu unlocks.
func scene_test_charter_panel_unlocks_economy(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "charter_saves/"
	m.worlds_dir = t.tmp_dir + "charter_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var i: int = m.menus.slot_of("economy")
	t.check(not m.menus.is_unlocked(i) and m.menus.hint(i) == MenuRegistry.HINT_ECONOMY, "economy locked: '%s'" % m.menus.hint(i))
	t.check("Civics" in MenuRegistry.HINT_ECONOMY and "Town Hall" in MenuRegistry.HINT_ECONOMY, "the hint names the real path")
	var id := _hall(m.sim)
	t.check(id != 0, "hall built")
	m.hud_colony.show_building(m.sim, id)
	var cp = m.hud_colony.charter
	t.check(m.hud_colony.panel.visible and cp.visible and cp.sign_btn.visible, "the hall's panel has the Sign action")
	cp.press_sign()
	cp.press_confirm()
	for k in 3:
		m.sim.step()
	t.check(m.econ_chartered(), "signed through the panel: chartered")
	m.hud_colony.refresh(m.sim, id)
	m.hud_colony.menu_bar.refresh_locks(m.sim)
	t.check(m.menus.is_unlocked(i), "economy menu unlocked")
	t.check(cp.info.text.contains(Charter.currency_name(m.sim.colony)), "panel shows the currency: '%s'" % cp.info.text)
	m.queue_free()
