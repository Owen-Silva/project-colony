extends RefCounted
## Lane look-lk5b (LK5 follow-up: six UI problems in files LK5 did not own). "Clean and bright": nothing covers an
## open panel, nothing overlaps, readable text, tooltips that say what the button does.
##  1. The "Board at Dock 1" box stands beside the open Dock panel, never on it, at every window size.
##  2. The Dock panel's "Locked: research ..." line never draws over the next line; full text kept, readable ink.
##  3. A colonist's thought card (citizen tooltip, layer 7) never sits on an open panel; market bubbles draw under it.
##  4. The COMMAND card's title reads in the title ink (>= 4.5:1 on the card), with the CREW chip readable beside it.
##  5. The People screen's town/day log and its other small lines read at >= GameTheme.TEXT_MUTED's ~6.8:1.

const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const BoardPanel = preload("res://ui/transport/board_panel.gd")
const AutomationPanel = preload("res://ui/automation_panel.gd")
const CitizenView = preload("res://game/citizen_view.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")

## The open Dock panel's screen rect at each window size (measured on the BASE transport QA shots; 1366 and 2560 are
## the 1280 panel right-anchored at scale 2 / doubled at scale 4).
const DOCK_RECTS := {
	Vector2(1280, 720): Rect2(650, 98, 620, 277),
	Vector2(1366, 768): Rect2(736, 98, 620, 277),
	Vector2(1920, 1080): Rect2(975, 148, 930, 414),
	Vector2(2560, 1440): Rect2(1300, 196, 1240, 553),
	Vector2(393, 852): Rect2(78, 95, 307, 137),
	Vector2(320, 568): Rect2(5, 95, 303, 137),
}

# --- 1. Board box beside the Dock panel -------------------------------------------------------------------------

## Containers settle over a few passes (wrapping labels change their min height once they have a width).
static func _settle(n: Node) -> void:
	for i in 3:
		for l: Control in n.find_children("*", "Control", true, false):
			l.update_minimum_size()
		_sort_tree(n)

## A real Board window in a SubViewport of window size vp (its own ui scale), filled the way the QA's "waiting at
## dock" step shows it, with a stand-in Dock panel at that size's measured rect, opened with avoid() like PortRow.
func _board_box(t, vp: Vector2) -> Dictionary:
	var sv := SubViewport.new()
	sv.size = Vector2i(vp)
	t.root.add_child(sv)
	var host := Control.new()
	host.size = vp
	sv.add_child(host)
	var dock := PanelContainer.new()
	dock.name = "DockStandIn"
	host.add_child(dock)
	var dr: Rect2 = DOCK_RECTS[vp]
	dock.position = dr.position
	dock.size = dr.size
	var bp = BoardPanel.new()
	sv.add_child(bp)
	for sc in bp.find_children("ThemeScaler", "", true, false):
		sc._check()
	bp._fit()
	bp.title.text = "Board at Dock 1"
	bp.status.text = "Waiting at dock (River barge)"
	bp.note.text = "Already aboard."
	var b := Button.new()
	b.theme_type_variation = &"GameButton"
	b.text = "Board for Dock 2"
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(bp._w, 0))
	bp.list_box.add_child(b)
	bp.visible = true
	bp.avoid(dock)
	for i in 2:
		_settle(bp.root)
		bp._place()
	_settle(bp.root)
	return {"sv": sv, "bp": bp, "dock": dock}

## At every window size: the laid-out box is on screen and never touches the open Dock panel; with the panel
## closed it is centred on the whole window again (as before).
func scene_test_lk5b_board_box_never_covers_the_dock_panel(t) -> void:
	var keep := GameTheme.ui_scale
	for vp: Vector2 in DOCK_RECTS:
		var r: Dictionary = _board_box(t, vp)
		var bp = r.bp
		var dock: Control = r.dock
		var box: Rect2 = bp.panel.get_global_rect()
		var dr: Rect2 = dock.get_global_rect()
		var scr := Rect2(Vector2.ZERO, vp)
		t.check(box.size.x > 40.0 and box.size.y > 40.0, "%s: the box laid out (%s)" % [vp, box])
		t.check(not box.intersects(dr), "%s: box %s does not touch the Dock panel %s" % [vp, box, dr])
		t.check(scr.grow(0.5).encloses(box), "%s: box %s is on screen" % [vp, box])
		var c: CenterContainer = bp.center
		dock.visible = false
		bp._place()
		t.check(c.offset_left == 0.0 and c.offset_right == 0.0 and c.offset_top == 0.0 and c.offset_bottom == 0.0,
			"%s: panel closed: centred on the whole window again" % vp)
		r.sv.free()
	var scr2 := Rect2(0, 0, 1280, 720)
	t.check(BoardPanel.free_rect(scr2, Rect2(), Vector2(400, 160), 12) == scr2, "no panel: the whole window")
	# A window too small for both: the whole window (the old centred box), never an off-screen spot.
	t.check(BoardPanel.free_rect(scr2, Rect2(0, 0, 1280, 700), Vector2(400, 160), 12) == scr2, "no free side: whole window")
	GameTheme.ui_scale = keep

# --- 2. Automation "Locked: ..." line ----------------------------------------------------------------------------

const LOCK_TEXTS := ["Locked: research Work orders and Logistics for more rules",
	"Locked: research Work orders, Logistics and Machine shop priorities for more rules"]

static func _sort_tree(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort_tree(c)

## At every window size (and a narrow room that forces a wrap): the line's rect holds every line it draws, the next
## row starts below it, the text is the full sentence, and its ink reads >= 6.0:1 on the parchment.
func scene_test_lk5b_lock_line_never_overlaps(t) -> void:
	var keep := GameTheme.ui_scale
	var sizes: Array = DOCK_RECTS.keys()
	for vp: Vector2 in sizes:
		for text in LOCK_TEXTS:
			for narrow in [false, true]:
				var k: int = GameTheme.scale_for(vp)
				GameTheme.ui_scale = k
				var col := VBoxContainer.new()
				col.theme = GameTheme.get_theme(k)
				t.root.add_child(col)
				var auto = AutomationPanel.new()
				col.add_child(auto)
				var nxt := Label.new()
				nxt.text = "Dock 1: 1 line"
				GameTheme.set_font(nxt, 1)
				col.add_child(nxt)
				GameTheme.rescale_tree(col)
				var l: Label = auto.lock_summary
				l.visible = true
				l.text = text
				var room: float = (vp.x - AutomationPanel.LOCK_MARGIN * k) if not narrow else 120.0 * k
				var m: Vector2 = AutomationPanel.lock_fit(l, room, k)
				l.autowrap_mode = TextServer.AUTOWRAP_OFF if m.x <= 0.0 else TextServer.AUTOWRAP_WORD_SMART
				l.custom_minimum_size = m
				col.size = Vector2(maxf(col.get_combined_minimum_size().x, m.x), 0)
				_sort_tree(col)
				_sort_tree(col)
				var tag := "%s %s%s" % [vp, text.substr(0, 30), " narrow" if narrow else ""]
				var f := l.get_theme_font(&"font")
				var fs := l.get_theme_font_size(&"font_size")
				var fh: float = f.get_height(fs)
				var lsp: float = l.get_theme_constant(&"line_spacing")
				var lines: int = l.get_line_count()
				var need: float = lines * fh + (lines - 1) * lsp
				t.check(need <= l.size.y + 0.5, "%s: %d line(s) need %.0f px, its rect is %.0f px" % [tag, lines, need, l.size.y])
				t.check(nxt.get_global_rect().position.y >= l.get_global_rect().end.y - 0.5,
					"%s: next row at %.0f, lock line ends at %.0f" % [tag, nxt.get_global_rect().position.y, l.get_global_rect().end.y])
				if m.x <= 0.0:
					t.check(lines == 1, "%s: fits the room on one line, never wrapped (%d lines)" % [tag, lines])
				else:
					t.check(narrow or vp.x < 800, "%s: wraps only on a narrow room" % tag)
				t.check(l.text == text, "%s: full text kept" % tag)
				t.check(l.vertical_alignment == VERTICAL_ALIGNMENT_TOP, "%s: top-aligned" % tag)
				col.free()
	t.check(GameTheme.contrast(GameTheme.TEXT_MUTED, P.PARCHMENT[2]) >= 6.0, "lock line ink >= 6.0:1 on the parchment")
	var a2 = AutomationPanel.new()
	t.check(a2.lock_summary.get_theme_color(&"font_color") == GameTheme.TEXT_MUTED, "the lock line uses GameTheme.TEXT_MUTED")
	a2.free()
	GameTheme.ui_scale = keep

# --- 3. thought cards / bubbles vs open panels ------------------------------------------------------------------------

## Pure placement: every cursor spot along the left edge of a right-docked panel (the QA 12-10 case: a cursor just
## left of the Woodcutter panel) puts the card off the panel, on screen, at every size.
func test_lk5b_tip_spot_never_on_a_panel(t) -> void:
	for vp: Vector2 in DOCK_RECTS:
		var k := float(GameTheme.scale_for(vp))
		var panel := Rect2(vp.x - 4.0 * k - 160.0 * k, 20.0 * k, 160.0 * k, 160.0 * k)
		var sz := Vector2(minf(150.0 * k, vp.x * 0.45), 40.0 * k)
		var bad := 0
		for y in range(0, int(vp.y), int(8 * k)):
			var sp := Vector2(panel.position.x - 3.0, float(y))
			var p := sp + Vector2(14, 14)
			var q := CitizenView.tip_spot(p, sp, sz, vp, [panel])
			var r := Rect2(q, sz)
			if r.intersects(panel) or q.x < 0.0 or q.y < 0.0 or r.end.x > vp.x + 0.5 or r.end.y > vp.y + 0.5:
				bad += 1
		t.check(bad == 0, "%s: tooltip spots on the panel / off screen: %d" % [vp, bad])
	# Desktop: the top bar beside the panel's title too (the ui_thought shot): the card keeps off both.
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080), Vector2(2560, 1440)]:
		var k := float(GameTheme.scale_for(vp))
		var panel := Rect2(vp.x - 4.0 * k - 160.0 * k, 20.0 * k, 160.0 * k, 120.0 * k)
		var top := Rect2(90.0 * k, 0.0, panel.position.x - 92.0 * k, 26.0 * k)
		var sz := Vector2(135.0 * k, 22.0 * k)
		var bad := 0
		for y in range(0, int(panel.end.y), int(4 * k)):
			var sp := Vector2(panel.position.x - 3.0, float(y))
			var r := Rect2(CitizenView.tip_spot(sp + Vector2(14, 14), sp, sz, vp, [panel, top]), sz)
			if r.intersects(panel) or r.intersects(top):
				bad += 1
		t.check(bad == 0, "%s: card on the panel or the top bar: %d spots" % [vp, bad])
	var free := CitizenView.tip_spot(Vector2(100, 100), Vector2(86, 86), Vector2(50, 20), Vector2(1280, 720), [])
	t.check(free == Vector2(100, 100), "no panel near: the usual spot (%s)" % free)

## In the game: the open building panel (right side) and a citizen's card shown with the cursor just left of it, at
## its title. The card stays off the panel; the market bubbles' layer is under every HUD panel layer.
func scene_test_lk5b_thought_card_off_the_open_panel(t) -> void:
	var keep := GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		Sim.citizens_new_worlds = true
		var s = Sim.new()
		s.new_game(4242)
		Sim.citizens_new_worlds = false
		s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
		for i in 3:
			s.step()
		var sv := SubViewport.new()
		sv.size = vp
		t.root.add_child(sv)
		var m = load("res://game/main.gd").new()
		m.show_title = false
		var d = t.get("tmp_dir")
		var dir := (String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()) + "lk5b_tip/"
		m.save_dir = dir + "saves/"
		m.worlds_dir = dir + "worlds/"
		sv.add_child(m)
		m.quick_path = m.save_dir + "quick.json"
		for sc in m.find_children("ThemeScaler", "", true, false):
			sc._check()
		m._attach(s)
		m._process(0.016)
		m.selection._process(0.016)
		var cv = m.selection.cit_view
		cv._process(0.3)
		m.hud_colony.show_building(s, int(s.colony.buildings[0].id))
		_settle(m.hud_colony)
		var panel: Rect2 = m.hud_colony.panel.get_global_rect()
		t.check(m.hud_colony.panel.is_visible_in_tree() and panel.size.x > 0.0 and panel.position.x > 100.0,
			"%s: building panel open on the right (test setup): %s" % [vp, panel])
		var text := "Adult of Family 3\nPlan: build a woodcutter by the river\nWhy: logs are short and the river is near"
		var hits := 0
		for dy in [2.0, 12.0, 30.0, panel.size.y * 0.5]:
			var sp := Vector2(panel.position.x - 6.0, panel.position.y + dy)
			cv._show_tip(text, sp, "agent:1")
			var r := Rect2(cv.tip.position, cv.tip.get_combined_minimum_size())
			if r.intersects(panel):
				hits += 1
				t.check(false, "%s: thought card %s on the panel %s (cursor %s)" % [vp, r, panel, sp])
			var top: Rect2 = m.hud_colony.top_rect()
			t.check(not r.intersects(top), "%s: thought card %s on the top bar %s (cursor %s)" % [vp, r, top, sp])
		t.check(hits == 0, "%s: thought card never on the open building panel (%d hits)" % [vp, hits])
		cv._hide_tip()
		for n in ["hud_colony", "hud_survival"]:
			var l = m.get(n)
			if l is CanvasLayer:
				t.check(int(l.layer) > int(cv.labels.layer), "%s layer %d over the bubbles' layer %d" % [n, l.layer, cv.labels.layer])
		var cmd = m.get("command")
		if cmd != null and cmd.get("ui") is CanvasLayer:
			t.check(int(cmd.ui.layer) > int(cv.labels.layer), "COMMAND card layer over the bubbles' layer")
		sv.free()
	GameTheme.ui_scale = keep

# --- 4. COMMAND title -------------------------------------------------------------------------------------------------

func test_lk5b_title_ink_contrast(t) -> void:
	t.check(GameTheme.TITLE_INK == P.UI_TEXT, "TITLE_INK is the art theme's dark text")
	for bg: Color in [P.PARCHMENT[2], P.PARCHMENT[3]]:
		t.check(GameTheme.contrast(GameTheme.TITLE_INK, bg) >= 4.5, "title ink on %s: %.1f:1" % [bg.to_html(false), GameTheme.contrast(GameTheme.TITLE_INK, bg)])
		t.check(GameTheme.contrast(P.BRASS[0], bg) >= 4.5, "CREW chip on %s: %.1f:1" % [bg.to_html(false), GameTheme.contrast(P.BRASS[0], bg)])

## In the game: enter Command mode; the "COMMAND" label's drawn colour is the title ink.
func scene_test_lk5b_command_title_colour(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var d = t.get("tmp_dir")
	var dir := (String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()) + "lk5b_cmd/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(4242)
	m._attach(s)
	m._process(0.016)
	var cm = m.command
	t.check(cm != null and cm._title != null, "command mode + its title (test setup)")
	if cm == null or cm._title == null:
		m.queue_free()
		return
	var c: Color = cm._title.get_theme_color(&"font_color")
	t.check(c == GameTheme.TITLE_INK, "COMMAND title colour %s == TITLE_INK" % c.to_html(false))
	t.check(GameTheme.contrast(c, P.PARCHMENT[2]) >= 4.5, "COMMAND title >= 4.5:1 on the card (%.1f)" % GameTheme.contrast(c, P.PARCHMENT[2]))
	m.queue_free()

# --- 5. People screen log + small lines -------------------------------------------------------------------------------

## Every coloured label on the People screen (log, header counts, "4 or Esc to close", Approval, jobs line) reads at
## least as dark as GameTheme.TEXT_MUTED (~6.8:1) on its parchment; the log itself at least 6.0 (brief) and TEXT_MUTED.
func test_lk5b_people_screen_ink(t) -> void:
	var ps = PeopleScreen.new()
	var bg: Color = P.PARCHMENT[2]
	var need := GameTheme.contrast(GameTheme.TEXT_MUTED, bg) - 0.001
	var lc: Color = ps.log_label.get_theme_color(&"font_color")
	t.check(GameTheme.contrast(lc, bg) >= 6.0 and GameTheme.contrast(lc, bg) >= need,
		"town/day log %s: %.2f:1 (TEXT_MUTED %.2f)" % [lc.to_html(false), GameTheme.contrast(lc, bg), need])
	var low: Array = []
	var n := 0
	for l: Label in ps.root.find_children("*", "Label", true, false):
		if not l.has_theme_color_override(&"font_color"):
			continue
		n += 1
		var c: Color = l.get_theme_color(&"font_color")
		if GameTheme.contrast(c, bg) < need:
			low.append("%s '%s' %s %.2f" % [l.name, l.text.left(30), c.to_html(false), GameTheme.contrast(c, bg)])
	t.check(n >= 5, "coloured labels found (%d)" % n)
	t.check(low.is_empty(), "People screen lines under %.2f:1: %s" % [need, low])
	t.check(ps.info.get_theme_color(&"font_color") == GameTheme.TEXT_MUTED, "header counts in TEXT_MUTED")
	t.check(ps.d["approval"].get_theme_color(&"font_color") == GameTheme.TEXT_MUTED, "family Approval in TEXT_MUTED")
	ps.free()

# --- 6. Menu bar tooltips -----------------------------------------------------------------------------------------

## Every slot's tooltip on the REAL bar: "Name  (key)" then one short line saying what the screen does, and that
## line names only things the screen really has (its tabs / tools / items). The key in the tooltip opens that screen.
func scene_test_lk5b_menu_bar_tooltips(t) -> void:
	var MenuBar = load("res://ui/menu_bar.gd")
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var d = t.get("tmp_dir")
	var dir := (String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()) + "lk5b_tips/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m.hud_colony.refresh(m.sim, 0)
	m.menu_bar.refresh_locks(m.sim)
	for i in 9:
		var e: Dictionary = m.menus.entry(i)
		var lines: PackedStringArray = String(m.menu_bar.slots[i].tooltip_text).split("\n")
		t.check(lines.size() >= 2 and lines[0] == "%s  (%d)" % [e.get("name", ""), i + 1],
			"slot %d tooltip starts with its name and key: %s" % [i + 1, lines])
		var tip := lines[1] if lines.size() > 1 else ""
		t.check(tip != "" and tip.length() <= 56 and not tip.ends_with("."), "slot %d: one short line ('%s', %d chars)" % [i + 1, tip, tip.length()])
		if m.menus.is_unlocked(i):
			t.check(lines.size() == 2, "slot %d (open): name + one line only: %s" % [i + 1, lines])
	# The words name what the screens really hold.
	var army: String = MenuBar.TIPS["army"].to_lower()
	var tabs: Array = load("res://ui/army_screen.gd").TABS
	for w in ["Recruit", "Squads", "Raids", "Defences", "Arms"]:
		t.check(w.to_lower() in army and w in tabs, "Army tip and the Army screen both have %s" % w)
	var gov_tabs := []
	for p in load("res://ui/gov_screen.gd").TABS:
		gov_tabs.append(String(p[1]).to_lower())
	for w in ["laws", "works crew", "petitions", "stockpile"]:
		t.check(w in MenuBar.TIP_GOV.to_lower() and w in gov_tabs, "Government tip and screen both have %s" % w)
	var econ := ""
	for p in load("res://ui/econ/econ_screen.gd").PAGES:
		econ += String(p[1]).to_lower() + " "
	for w in ["prices", "freight", "taxes", "contracts", "businesses"]:
		t.check(w in MenuBar.TIPS["economy"].to_lower() and w in econ, "Economy tip and screen both have %s" % w)
	var more := ""
	for p in MenuBar.MORE_ITEMS:
		more += String(p[1]).to_lower() + " "
	for w in ["options", "save", "controls", "helper", "console"]:
		t.check(w in MenuBar.TIPS["more"].to_lower() and w in more, "More tip and popup both have %s" % w)
	for k in load("res://game/area_style.gd").KINDS:
		t.check(String(k) in MenuBar.TIPS["command"], "Command tip names the %s tool" % k)
	# Press the real key the Army tooltip names: 8 opens the Army screen.
	var ev := InputEventKey.new()
	ev.keycode = KEY_8
	ev.physical_keycode = KEY_8
	ev.pressed = true
	m._input(ev)
	m._unhandled_input(ev)
	var up: InputEventKey = ev.duplicate()
	up.pressed = false
	m._input(up)
	t.check(m.menus.open_slot() == 7 and m.army_screen != null and m.army_screen.is_open(), "key 8 opens the Army screen")
	# A citizens world puts People (families) and Government on slots 4 and 6: their tooltips follow.
	m.menus.register("economy", {"name": "Government", "icon": "government", "open": func(): pass})
	m.menu_bar.refresh_locks(m.sim)
	t.check(String(m.menu_bar.slots[5].tooltip_text).ends_with(MenuBar.TIP_GOV) or MenuBar.TIP_GOV in String(m.menu_bar.slots[5].tooltip_text),
		"Government slot tooltip: %s" % m.menu_bar.slots[5].tooltip_text)
	t.check(MenuBar.TIP_PEOPLE_CIT in String(m.menu_bar.slots[3].tooltip_text), "citizens People slot tooltip: %s" % m.menu_bar.slots[3].tooltip_text)
	m.queue_free()
