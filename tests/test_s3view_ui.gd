extends RefCounted
## Stage 3 view (lane s3view): the tech tree screen and the automation panel. Both are visual only:
## they must build from the sim's data, emit exactly the contract's Command dicts (sim/commands.gd)
## and never write sim state; the sim must accept what they send.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Tech = preload("res://sim/tech.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const AutomationPanel = preload("res://ui/automation_panel.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const SEED := 4242

func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	s.step()
	return s

## A finished building of `kind` added straight into the colony (no placement rules: UI tests only).
func _building(s, kind: String, x: int, y: int) -> Dictionary:
	var b: Dictionary = s.colony._new_building(kind, x, y)
	b.done = true
	s.colony._add_building(b)
	return b

func _catch(node) -> Array:
	var got: Array = []
	node.command.connect(func(cmd): got.append(cmd))
	return got

# --- Tech screen ----------------------------------------------------------------------------------

func test_s3view_tech_screen_builds_from_nodes(t) -> void:
	var ts = TechScreen.new()
	var all: Array = Tech.NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES   # fs-fix-ui 13, v0.2.10: tech.nodes() with jobs off
	t.check(ts.cards.size() == all.size(), "a card per node: %d of %d" % [ts.cards.size(), all.size()])
	for id in ["boatbuilding", "seafaring", "aviation", "naval_yards", "shipbuilding_heavy", "radar_aa"]:
		t.check(ts.cards.has(id) and String(ts._node(id).desc) != "", "fs-fix-ui 13: a %s card with its words" % id)
	var seen := {}
	for n in Tech.NODES:
		t.check(ts.cards.has(n.id), "card for %s" % n.id)
		var p: Vector2i = ts.layout[n.id]
		t.check(not seen.has(p), "%s has its own cell %s" % [n.id, p])
		seen[p] = true
		for r in n.req:
			t.check(ts.layout[r].x < p.x, "%s sits right of its prereq %s" % [n.id, r])
		for m in Tech.NODES:
			if int(m.col) < int(n.col):
				t.check(ts.layout[m.id].x < p.x, "column order kept: %s before %s" % [m.id, n.id])
			if int(m.row) < int(n.row) and int(m.col) == int(n.col):
				t.check(ts.layout[m.id].y < p.y, "row order kept: %s above %s" % [m.id, n.id])
	t.check(ts.grid.columns == ts.grid_size.x and ts.grid.get_child_count() == ts.grid_size.x * ts.grid_size.y,
		"grid %s holds %d cells" % [ts.grid_size, ts.grid.get_child_count()])
	ts.free()

func test_s3view_tech_screen_emits_contract_dicts(t) -> void:
	var s = _sim()
	var ts = TechScreen.new()
	var got := _catch(ts)
	ts.open(s)
	var tk := int(s.tick)
	ts.click_node("mining", false)                 # available -> research now
	ts.click_node("power", false)                  # locked -> queue with its prereqs
	ts.click_node("smelting", true)                # shift -> queue
	t.check(got.size() == 3, "3 commands, got %d" % got.size())
	if got.size() == 3:
		t.check(got[0] == Commands.research_set(tk, "mining"), "click available = research_set: %s" % str(got[0]))
		t.check(got[1] == Commands.research_queue(tk, "power", "add"), "click locked = queue add: %s" % str(got[1]))
		t.check(got[2] == Commands.research_queue(tk, "smelting", "add"), "shift-click = queue add: %s" % str(got[2]))
	# the sim takes them: mining becomes current, power and its prereqs queue up
	for c in got:
		s.enqueue(c)
	s.step()
	var tech = s.colony.tech
	t.check(tech.current == "mining", "current after the clicks: '%s'" % tech.current)
	t.check(tech.queue.has("power") and tech.queue.has("smelting"), "queue: %s" % str(tech.queue))
	got.clear()
	tk = int(s.tick)
	ts.refresh(s)
	ts.click_node("smelting", true)                # queued -> shift removes it
	ts.click_node("mining", false)                 # the current project: nothing
	ts.stop_research()
	ts.clear_queue()
	t.check(got.size() == 3, "unqueue + stop + clear = 3 commands, got %d: %s" % [got.size(), str(got)])
	if got.size() == 3:
		t.check(got[0] == Commands.research_queue(tk, "smelting", "remove"), "shift on queued = remove: %s" % str(got[0]))
		t.check(got[1] == Commands.research_set(tk, ""), "stop = research_set '': %s" % str(got[1]))
		t.check(got[2] == Commands.research_queue(tk, "", "clear"), "clear: %s" % str(got[2]))
	# done nodes send nothing
	tech.unlock("fire_safety")
	got.clear()
	ts.click_node("fire_safety", false)
	ts.click_node("fire_safety", true)
	t.check(got.is_empty(), "a researched node sends nothing: %s" % str(got))
	ts.free()

func test_s3view_tech_screen_shows_states(t) -> void:
	var s = _sim()
	var tech = s.colony.tech
	var ts = TechScreen.new()
	tech.unlock("mining")
	tech.set_current("smelting")
	tech.points["smelting"] = 12
	tech.queue_add("power")
	ts.open(s)
	t.check(TechScreen.node_state(tech, "mining") == TechScreen.State.DONE, "mining done")
	t.check(TechScreen.node_state(tech, "smelting") == TechScreen.State.RESEARCHING, "smelting researching")
	t.check(TechScreen.node_state(tech, "roads") == TechScreen.State.AVAILABLE, "roads available")
	t.check(TechScreen.node_state(tech, "machining") == TechScreen.State.LOCKED, "machining locked")
	t.check(ts.parts.mining.cost.text == "Done", "mining card: '%s'" % ts.parts.mining.cost.text)
	t.check(ts.parts.smelting.cost.text == "12 / %d" % tech.cost("smelting"), "smelting card: '%s'" % ts.parts.smelting.cost.text)
	t.check(ts.parts.roads.cost.text == "%d pts" % tech.cost("roads"), "roads card: '%s'" % ts.parts.roads.cost.text)
	t.check(ts.parts.smelting.bar.visible and ts.parts.smelting.bar.value == 12, "smelting progress bar")
	t.check(ts.parts.power.badge.text == "#1", "power queued first: '%s'" % ts.parts.power.badge.text)
	t.check(ts.cards.smelting.button_pressed and not ts.cards.roads.button_pressed, "current card pressed")
	t.check(ts.status.text.contains("Smelting") and ts.status.text.contains("Power"), "status line: %s" % ts.status.text)
	t.check(ts.detail.text.contains(tech.node("smelting").desc), "detail shows the current node's desc")
	ts.hovered = "machining"
	ts.refresh(s)
	t.check(ts.detail.text.contains(tech.node("machining").desc) and ts.detail.text.contains("Needs: Power"),
		"hover detail: %s" % ts.detail.text)
	for id in ts.cards:
		ts.hovered = id
		ts.refresh(s)
		t.check(ts.detail.text.contains(tech.node(id).desc), "%s: the strip has its words" % id)
	ts.free()

## The whole screen fits the 640x360 art-px HUD canvas (= 1280x720 at 2x, 1920x1080 at 3x).
func scene_test_s3view_tech_screen_fits_hud(t) -> void:
	var s = _sim()
	var ts = TechScreen.new()
	t.root.add_child(ts)
	ts.open(s)
	var k := float(GameTheme.ui_scale)
	var need: Vector2 = ts.panel.get_combined_minimum_size() / k
	t.check(need.x <= 640.0 and need.y <= 360.0, "tech panel needs %s art px (HUD is 640x360)" % need)
	ts.close()
	t.check(not ts.is_open() and not ts.root.visible, "closes")
	ts.queue_free()

# --- Automation panel -----------------------------------------------------------------------------

func test_s3view_automation_respects_tech_locks(t) -> void:
	var s = _sim()
	var hx: int = s.hero_tile().x + 6
	var hy: int = s.hero_tile().y + 6
	var sm := _building(s, "smelter", hx, hy)
	var ap = AutomationPanel.new()
	var got := _catch(ap)
	ap.show_building(s, sm.id)
	t.check(ap.visible, "panel shows for a smelter")
	for rule in ["target", "restock", "prio"]:
		t.check(AutomationPanel.rule_state(s, sm, rule) == "locked", "%s locked at start" % rule)
	t.check(ap.lock_notes.target.text == "Research Work orders", "target lock note: '%s'" % ap.lock_notes.target.text)
	t.check(ap.lock_notes.restock.text == "Research Logistics", "restock lock note: '%s'" % ap.lock_notes.restock.text)
	t.check(ap.plus.target.disabled and ap.prio_btns[2].disabled and ap.assign_btn.disabled, "locked buttons disabled")
	ap.step("target", 1)
	ap.step("restock", 1)
	ap.set_priority(2)
	ap.toggle_auto_assign()
	t.check(got.is_empty(), "nothing sent while locked: %s" % str(got))
	# work orders: target + priority open, restock + auto-assign still locked
	s.colony.tech.unlock("work_orders")
	ap.refresh(s)
	t.check(not ap.plus.target.disabled and ap.plus.restock.disabled, "work orders opens target only")
	var tk := int(s.tick)
	ap.step("target", 1)
	ap.set_priority(2)
	ap.step("restock", 1)
	ap.toggle_auto_assign()
	t.check(got.size() == 2, "target + priority sent, got %s" % str(got))
	if got.size() == 2:
		t.check(got[0] == Commands.set_target(tk, sm.id, AutomationPanel.TARGET_STEP), "target dict: %s" % str(got[0]))
		t.check(got[1] == Commands.set_priority(tk, sm.id, 2), "priority dict: %s" % str(got[1]))
	t.check(ap.values.target.text == str(AutomationPanel.TARGET_STEP), "pending target shown: '%s'" % ap.values.target.text)
	for c in got:
		s.enqueue(c)
	s.step()
	t.check(int(sm.get("target", 0)) == AutomationPanel.TARGET_STEP and int(sm.get("prio", 1)) == 2,
		"sim applied them: %s" % str([sm.get("target"), sm.get("prio")]))
	# logistics: restock + auto-assign
	s.colony.tech.unlock("logistics")
	got.clear()
	ap.refresh(s)
	tk = int(s.tick)
	ap.step("restock", 1)
	ap.toggle_auto_assign()
	var cap: int = ap._default_cap(sm)
	t.check(got.size() == 2, "restock + auto-assign sent: %s" % str(got))
	if got.size() == 2:
		t.check(got[0] == Commands.set_restock(tk, sm.id, cap + AutomationPanel.RESTOCK_STEP), "restock dict: %s" % str(got[0]))
		t.check(got[1] == Commands.auto_assign(tk, true), "auto-assign dict: %s" % str(got[1]))
	for c in got:
		s.enqueue(c)
	s.step()
	ap.refresh(s)
	t.check(s.colony.auto_assign and ap.assign_btn.text.ends_with("On"), "auto-assign on: '%s'" % ap.assign_btn.text)
	t.check(ap.values.restock.text == str(cap + AutomationPanel.RESTOCK_STEP), "restock shown: '%s'" % ap.values.restock.text)
	ap.free()

func test_s3view_automation_rows_that_dont_apply(t) -> void:
	var s = _sim()
	s.colony.tech.unlock_all()
	var hx: int = s.hero_tile().x + 6
	var hy: int = s.hero_tile().y + 6
	var hut := _building(s, "research_hut", hx, hy)
	var pole := _building(s, "power_pole", hx + 4, hy)
	t.check(AutomationPanel.rule_state(s, hut, "target") == "n/a", "research hut makes nothing to count")
	t.check(AutomationPanel.rule_state(s, hut, "restock") == "", "research hut takes inputs")
	var ap = AutomationPanel.new()
	ap.show_building(s, hut.id)
	t.check(ap.visible and not ap.rows.target.visible and ap.rows.restock.visible, "hut: target row hidden, restock shown")
	ap.show_building(s, pole.id)
	t.check(not ap.visible, "a power pole has nothing to automate")
	t.check(AutomationPanel.stepped("target", 0, -1, false) == 0, "target can't go below off")
	t.check(AutomationPanel.stepped("target", 0, 1, true) == AutomationPanel.TARGET_STEP * AutomationPanel.BIG, "shift step")
	t.check(AutomationPanel.stepped("restock", 0, -1, false, 8) == 8 - AutomationPanel.RESTOCK_STEP, "restock steps from the default")
	t.check(AutomationPanel.stepped("restock", Defs.RESTOCK_MAX, 1, false) == Defs.RESTOCK_MAX, "restock clamps")
	ap.free()
