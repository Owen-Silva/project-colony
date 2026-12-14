extends RefCounted
## v0.2.1 map-command UI: ui/army_map_panel.gd (my squads + order buttons on the M map) and the ui/map_overlays.gd
## order tools, box-select and hotkeys. Scene tests on the tests/test_map_overlays.gd rig (a real Sim, a stub map
## of tiles * PPT around the first squad's soldier) plus a second squad of mine and a bandit squad nearby. Checks
## read the command dicts the overlay emits and run each through the sim's validators (sim/army/commands_army.gd).

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const OA = preload("res://sim/army/orders_army.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AS = preload("res://tests/test_army_screen.gd")
const MO = preload("res://tests/test_map_overlays.gd")
const AMPanel = preload("res://ui/army_map_panel.gd")
const Overlay = preload("res://ui/map_overlays.gd")
const PixelFontW = preload("res://ui/theme/pixel_font.gd")
const SquadChips = preload("res://ui/squad_chips.gd")

const LMASK := MOUSE_BUTTON_MASK_LEFT

## The map-overlays rig + a second squad of mine 6 tiles east and a bandit squad 10 tiles west of the first
## soldier. Returns [rig, my squads (ascending), bandit squad or -1].
func _rig2(t) -> Array:
	var rig: Array = MO.new()._rig(t)
	var s = rig[0]
	var u: int = rig[6]
	if u < 0:
		return [rig, [], -1]
	var ux: int = s.army.x[u] / Defs.SUB
	var uy: int = s.army.y[u] / Defs.SUB
	var before := {}
	for q in s.army.squads.n:
		before[q] = true
	AS._apply_now(s, [CA.army_spawn(0, "militia", AD.Faction.PLAYER, posmod(ux + 6, Defs.WORLD_W), uy, 3),
		CA.army_spawn(0, "militia", AD.Faction.BANDIT, posmod(ux - 10, Defs.WORLD_W), uy, 2)])
	s.step()
	var mine: Array = []
	var bandit := -1
	for q in s.army.squads.n:
		if not s.army.squads.is_live(q):
			continue
		if int(s.army.squads.faction[q]) == AD.player_faction(0):
			mine.append(q)
		elif not before.has(q):
			bandit = q
	mine.sort()
	var got: Array = rig[5]
	rig[3].command.connect(func(c): got.append(c))   # Hold / Home go out through the chips (main: _enqueue_ui_command)
	rig[3].refresh()
	rig[2].panel.refresh()
	return [rig, mine, bandit]

func _ok(t, c: Dictionary, what: String) -> void:
	var why := CA.validate(c)
	var why2 := OA.validate(c)
	t.check(why == "" and why2 == "", "%s passes the sim's checks (%s / %s: %s)" % [what, why, why2, c])

func scene_test_mapcmd_panel_rows(t) -> void:
	var r := _rig2(t)
	var rig: Array = r[0]
	var mine: Array = r[1]
	var bandit: int = r[2]
	var s = rig[0]
	var ov = rig[2]
	var chips = rig[3]
	t.check(mine.size() == 2 and bandit >= 0, "two squads of mine and a bandit squad (%s, %d)" % [mine, bandit])
	if mine.size() < 2:
		MO._free(rig)
		return
	var P = ov.panel
	t.check(P != null and ov.panel_on() and P.visible, "the panel is up on the map with squads of mine")
	t.check(P.rows.size() == 2, "one row per squad of mine (%d)" % P.rows.size())
	t.check(P.is_in_group(&"banner_dodge"), "the STORAGE FULL banner keeps clear of the panel")
	var ids: Array = []
	for row in P.rows:
		ids.append(int(row[0]))
		t.check(String(row[1]) != "" and int(row[3]) >= 1 and int(row[2]) <= int(row[3]), "row has a name and size (%s)" % [row])
		t.check(String(row[5]) != "", "order shown (%s)" % row[5])
	t.check(ids == mine and not ids.has(bandit), "rows are my squads only, never the bandits (%s)" % [ids])
	# Clicks: a row selects its squad, Shift-click adds / removes.
	P.click("row:1", false)
	t.check(chips.selected == PackedInt32Array([mine[1]]), "row click selects that squad (%s)" % [chips.selected])
	P.click("row:0", true)
	t.check(chips.selected == PackedInt32Array(mine), "Shift-click adds (%s)" % [chips.selected])
	P.click("row:0", true)
	t.check(chips.selected == PackedInt32Array([mine[1]]), "Shift-click again removes (%s)" % [chips.selected])
	# Buttons: every tool has a hit rect; Scout arms the scout tool, again disarms it.
	for tl in AMPanel.TOOLS:
		t.check(P.hit_rect("tool:" + String(tl[0])).size.x > 0.0, "button %s laid out" % tl[0])
	P.click("tool:scout", false)
	t.check(ov.active_tool() == "scout", "Scout button arms the tool (%s)" % ov.active_tool())
	P.click("tool:scout", false)
	t.check(ov.active_tool() == "", "pressed again it disarms")
	P.click("tool:all", false)
	t.check(chips.selected == PackedInt32Array(mine), "All selects every squad of mine (%s)" % [chips.selected])
	# Fold hides the rows and buttons.
	P.click("fold", false)
	t.check(P.collapsed and P.hit_rect("tool:move").size.x == 0.0, "fold hides rows and buttons")
	P.click("fold", false)
	t.check(not P.collapsed, "unfold")
	# The order column follows the sim: a scout order reads "scout", a blockade "block".
	var u: int = rig[6]
	var ux: int = s.army.x[u] / Defs.SUB
	var uy: int = s.army.y[u] / Defs.SUB
	var c1: Dictionary = Overlay.scout_cmd(s.tick, [mine[0]], Vector2i(posmod(ux + 3, Defs.WORLD_W), uy), 6, false)
	var c2: Dictionary = Overlay.blockade_cmd(s.tick, [mine[1]], Vector2i(posmod(ux + 4, Defs.WORLD_W), uy - 3),
		Vector2i(posmod(ux + 4, Defs.WORLD_W), uy + 3), false)
	c1["by"] = 0
	c2["by"] = 0
	AS._apply_now(s, [c1, c2])
	s.step()
	t.check(AMPanel.order_name(s.army, mine[0]) == "scout", "scouting squad reads scout (%s)" % AMPanel.order_name(s.army, mine[0]))
	t.check(AMPanel.order_name(s.army, mine[1]) == "block", "blockading squad reads block (%s)" % AMPanel.order_name(s.army, mine[1]))
	# v0.2.1 polish: the squad chips show the same word as the panel (one source: SquadChips.order_name), not the op.
	chips.refresh()
	for sq in [mine[0], mine[1]]:
		var ci: int = chips._ids.find(int(sq))
		var want := AMPanel.order_name(s.army, int(sq))
		var txt: String = chips._chips[ci].text if ci >= 0 else ""
		t.check(txt.contains("  " + want), "chip of squad %d says the panel's '%s' (%s)" % [sq, want, txt])
	t.check(SquadChips.chip_text(0, "Militia", 5, 5, "scout", false) == "1  Militia 5/5  scout", "chip text: digit, kind, count, order")
	t.check(SquadChips.chip_text(9, "Archer", 3, 4, "idle", true) == "Archer 3/4  hungry", "chip text: idle left out, no digit past 9")
	# Hidden: the map closed or the HUD off.
	rig[4].map_view.visible = false
	P.refresh()
	t.check(not P.visible and not ov.panel_on(), "no panel off the map")
	rig[4].map_view.visible = true
	chips.shown = false
	P.refresh()
	t.check(not P.visible, "no panel with the HUD hidden")
	chips.shown = true
	MO._free(rig)

func scene_test_mapcmd_select_all_and_box(t) -> void:
	var r := _rig2(t)
	var rig: Array = r[0]
	var mine: Array = r[1]
	var bandit: int = r[2]
	var s = rig[0]
	var ov = rig[2]
	var chips = rig[3]
	if mine.size() < 2:
		t.check(false, "rig: two squads of mine (%s)" % [mine])
		MO._free(rig)
		return
	ov.select_all()
	t.check(chips.selected == PackedInt32Array(mine), "select all = my squads only (%s)" % [chips.selected])
	chips.clear()
	t.check(ov.map_key(MO._key(KEY_A)) == false, "plain A is not select-all")
	var ca: InputEventKey = MO._key(KEY_A)
	ca.ctrl_pressed = true
	t.check(ov.map_key(ca) and chips.selected == PackedInt32Array(mine), "Ctrl+A selects every squad of mine")
	chips.set_selection([bandit])
	t.check(chips.selected.is_empty(), "a bandit squad can never be selected (%s)" % [chips.selected])
	# box_ids: the whole screen holds both of mine, never the bandits.
	var all: PackedInt32Array = ov.box_ids(Rect2(0, 0, 1280, 720))
	t.check(all == PackedInt32Array(mine), "box over the screen = my squads (%s)" % [all])
	var u: int = rig[6]
	var sp: Vector2 = ov.to_screen(s.army.x[u] / float(Defs.SUB), s.army.y[u] / float(Defs.SUB))
	var one: PackedInt32Array = ov.box_ids(Rect2(sp - Vector2(3, 3), Vector2(6, 6)))
	t.check(one == PackedInt32Array([mine[0]]), "small box on the first soldier = his squad (%s)" % [one])
	# Input: left press on empty ground, drag (the map does not pan), release = box-select.
	var e0 := Vector2(4, 4)
	t.check(ov.unit_at(e0, true) < 0, "box corner is empty ground")
	chips.clear()
	t.check(not ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, e0)), "the press itself passes through")
	t.check(ov.map_input(MO._move(Vector2(1276, 716), LMASK)), "dragging is the box's (no pan)")
	t.check(ov._boxing, "box shown")
	t.check(ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, Vector2(1276, 716))), "release is used")
	t.check(chips.selected == PackedInt32Array(mine), "box selects my squads (%s)" % [chips.selected])
	# A plain click (no drag) still passes on (main's building click) and drops the selection.
	t.check(not ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, e0)), "press passes")
	t.check(not ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, e0)), "release without a drag passes")
	t.check(not chips.has_selection(), "click on the ground drops the squads")
	# Shift-box adds to the selection.
	chips.pick(mine[1], false)
	var b0 := sp + Vector2(-24, -40)
	var b1 := sp + Vector2(24, 40)
	t.check(ov.unit_at(b0, true) < 0 and ov.unit_at(b0, false) < 0, "Shift-box corner is empty ground")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, b0, true))
	ov.map_input(MO._move(b1, LMASK))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, b1, true))
	t.check(chips.selected.has(mine[0]) and chips.selected.has(mine[1]), "Shift-box adds (%s)" % [chips.selected])
	# Folded panel: left-drag is the map's pan again.
	ov.panel.collapsed = true
	t.check(not ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, e0)), "folded: press passes")
	t.check(not ov.map_input(MO._move(Vector2(200, 200), LMASK)), "folded: drag pans the map")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, Vector2(200, 200)))
	ov.panel.collapsed = false
	MO._free(rig)

func scene_test_mapcmd_tools_emit_valid_orders(t) -> void:
	var r := _rig2(t)
	var rig: Array = r[0]
	var mine: Array = r[1]
	var bandit: int = r[2]
	var s = rig[0]
	var ov = rig[2]
	var chips = rig[3]
	var got: Array = rig[5]
	if mine.size() < 2:
		t.check(false, "rig: two squads of mine (%s)" % [mine])
		MO._free(rig)
		return
	var u: int = rig[6]
	var ux: int = s.army.x[u] / Defs.SUB
	var uy: int = s.army.y[u] / Defs.SUB
	var at := func(dx: int, dy: int) -> Vector2: return MO._at(ov, posmod(ux + dx, Defs.WORLD_W), uy + dy)
	chips.set_selection(mine)
	# No selection: tools do not arm.
	chips.clear()
	ov.start_tool("scout")
	t.check(ov.active_tool() == "", "no tool without squads selected")
	chips.set_selection(mine)
	# Scout: a drag sets the radius.
	ov.start_tool("scout")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at.call(3, -8)))
	ov.map_input(MO._move(at.call(8, -8), LMASK))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at.call(8, -8)))
	t.check(got.size() == 1, "scout drag = one command (%d)" % got.size())
	if got.size() >= 1:
		var c: Dictionary = got[0]
		t.check(c.op == "scout" and int(c.x) == posmod(ux + 3, Defs.WORLD_W) and int(c.y) == uy - 8, "scout at the press (%s)" % [c])
		t.check(int(c.arg) == 5 and c.squads == mine and not bool(c.q), "radius = drag length 5 (%s)" % [c])
		_ok(t, c, "scout")
	t.check(ov.active_tool() == "", "the tool closes after an order")
	# Scout click: radius 0 (the sim's default).
	ov.start_tool("scout")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at.call(2, 2)))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at.call(2, 2), true))
	t.check(got.size() == 2 and int(got[1].arg) == 0 and bool(got[1].q), "scout click, Shift = queued, default radius (%s)" % [got.back()])
	t.check(ov.active_tool() == "scout", "Shift keeps the tool armed")
	ov.escape()
	t.check(ov.active_tool() == "", "Esc disarms the tool")
	# Blockade: a dragged line.
	ov.start_tool("blockade")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at.call(4, -3)))
	ov.map_input(MO._move(at.call(4, 3), LMASK))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at.call(4, 3)))
	t.check(got.size() == 3, "blockade drag = one command (%d)" % got.size())
	if got.size() >= 3:
		var c: Dictionary = got[2]
		t.check(c.op == "blockade" and int(c.y) == uy - 3 and int(c.y2) == uy + 3 and int(c.x2) == int(c.x), "the dragged line (%s)" % [c])
		_ok(t, c, "blockade line")
	# Blockade click: across the way (no second end).
	ov.start_tool("blockade")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at.call(5, 0)))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at.call(5, 0)))
	t.check(got.size() == 4 and got[3].op == "blockade" and int(got[3].x2) == -1, "blockade click (%s)" % [got.back()])
	if got.size() >= 4:
		_ok(t, got[3], "blockade click")
	# Patrol: three points, right-click sends the route (first replaces, the rest queue).
	ov.start_tool("patrol")
	for p in [Vector2i(0, -6), Vector2i(6, -6), Vector2i(6, 0)]:
		ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at.call(p.x, p.y)))
		ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at.call(p.x, p.y)))
	t.check(got.size() == 4 and ov.active_tool() == "patrol" and ov._pts.size() == 3, "patrol points collect (%d)" % ov._pts.size())
	ov.map_input(MO._btn(MOUSE_BUTTON_RIGHT, true, at.call(0, 0)))
	ov.map_input(MO._btn(MOUSE_BUTTON_RIGHT, false, at.call(0, 0)))
	t.check(got.size() == 7, "three patrol commands (%d)" % got.size())
	if got.size() >= 7:
		t.check(got[4].op == "patrol" and not bool(got[4].q) and bool(got[5].q) and bool(got[6].q), "first replaces, rest queue")
		t.check(int(got[6].x) == posmod(ux + 6, Defs.WORLD_W) and int(got[6].y) == uy, "last point (%s)" % [got[6]])
		for i in range(4, 7):
			_ok(t, got[i], "patrol %d" % i)
	t.check(ov.active_tool() == "", "the route closes the tool")
	var pc: Array = Overlay.patrol_cmds(0, [mine[0]], [Vector2i(1, 2), Vector2i(3, 4)], true)
	t.check(pc.size() == 2 and bool(pc[0].q) and bool(pc[1].q), "Shift-finished route queues all")
	# Attack: on a bandit = attack him; on ground = engage there.
	var bu := MO._member(s, bandit)
	if bu >= 0:
		ov.start_tool("attack")
		var bp: Vector2 = ov.to_screen(s.army.x[bu] / float(Defs.SUB), s.army.y[bu] / float(Defs.SUB))
		ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, bp))
		ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, bp))
		t.check(got.size() == 8 and got[7].op == "attack" and int(got[7].target) == bu, "attack the bandit (%s)" % [got.back()])
		if got.size() >= 8:
			_ok(t, got[7], "attack")
	else:
		t.check(false, "no standing bandit to attack")
	var n0 := got.size()
	ov.start_tool("attack")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at.call(0, 12)))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at.call(0, 12)))
	t.check(got.size() == n0 + 1 and got.back().op == "engage", "attack on ground = engage (%s)" % [got.back()])
	# Move, Hold, Home.
	ov.start_tool("move")
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at.call(2, 9)))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at.call(2, 9)))
	t.check(got.back().op == "move" and int(got.back().y) == uy + 9, "move (%s)" % [got.back()])
	ov.start_tool("hold")
	t.check(got.back().op == "hold" and got.back().squads == mine, "Hold orders at once (%s)" % [got.back()])
	ov.start_tool("retreat")
	t.check(got.back().op == "retreat", "Home = retreat (%s)" % [got.back()])
	for c in got:
		t.check(not c.squads.has(bandit), "never orders the bandits")
	MO._free(rig)

func scene_test_mapcmd_hotkeys(t) -> void:
	var r := _rig2(t)
	var rig: Array = r[0]
	var mine: Array = r[1]
	var ov = rig[2]
	var chips = rig[3]
	var got: Array = rig[5]
	if mine.size() < 2:
		t.check(false, "rig: two squads of mine (%s)" % [mine])
		MO._free(rig)
		return
	t.check(not ov.map_key(MO._key(KEY_E)), "E without a selection is not ours (the Build picker keeps it)")
	chips.set_selection(mine)
	var want := {KEY_G: "move", KEY_F: "attack", KEY_E: "scout", KEY_B: "blockade", KEY_R: "patrol"}
	for k in want:
		t.check(ov.map_key(MO._key(k)) and ov.active_tool() == want[k], "%s arms %s (%s)" % [OS.get_keycode_string(k), want[k], ov.active_tool()])
		ov.cancel_tool()
	t.check(ov.map_key(MO._key(KEY_H)) and got.back().op == "hold", "H = hold")
	t.check(ov.map_key(MO._key(KEY_X)) and got.back().op == "retreat", "X = home")
	t.check(not ov.map_key(MO._key(KEY_G, false)), "key release ignored")
	var cg: InputEventKey = MO._key(KEY_G)
	cg.ctrl_pressed = true
	t.check(not ov.map_key(cg), "Ctrl+G is not ours")
	rig[4].map_view.visible = false
	t.check(not ov.map_key(MO._key(KEY_G)), "off the map the letters are the world's")
	rig[4].map_view.visible = true
	ov.map_key(MO._key(KEY_E))
	t.check(ov.escape() and ov.active_tool() == "" and chips.has_selection(), "Esc drops the tool first, then the squads")
	t.check(ov.escape() and not chips.has_selection(), "second Esc drops the squads")
	MO._free(rig)

## v0.2.1 polish (a): the cursor label (patrol / scout hint) slides off waypoint names, and leaves a clear spot alone.
func test_mapcmd_cursor_label_clears_wp_names(t) -> void:
	var asc := 12.0
	var h := 34.0
	var w := 300.0
	var home := Rect2(100.0, 95.0, 60.0, 16.0)                 # "Home" name box, overlay coordinates
	var boxes: Array[Rect2] = [home, Rect2(140.0, 113.0, 50.0, 16.0)]   # a second name right under it
	var at := Vector2(110.0, 104.0)                            # baseline right on top of "Home"
	var got := Overlay.label_clear_of(at, w, asc, h, boxes, Vector2.ZERO, 2.0)
	var blk := Rect2(got.x, got.y - asc, w, h)
	var clear := true
	for b in boxes:
		if b.grow(2.0).intersects(blk):
			clear = false
	t.check(clear, "label block %s clears every name box" % blk)
	t.check(got.x == at.x and got.y > at.y, "it only slides down (%s -> %s)" % [at, got])
	var off := Vector2(0.0, 40.0)                              # the overlay sits 40 px lower than this canvas
	var got2 := Overlay.label_clear_of(at, w, asc, h, boxes, off, 2.0)
	t.check(not Rect2(got2.x, got2.y - asc, w, h).intersects(Rect2(home.position + off, home.size)), "boxes are moved by the offset")
	var free := Vector2(110.0, 400.0)
	t.check(Overlay.label_clear_of(free, w, asc, h, boxes, Vector2.ZERO, 2.0) == free, "a clear spot is left alone")
	var none: Array[Rect2] = []
	t.check(Overlay.label_clear_of(at, w, asc, h, none, Vector2.ZERO, 2.0) == at, "no names: unchanged")

## v0.2.2: a cursor label wider than the screen (the bridge drag's "too long" reason at 1280) wraps at spaces into
## lines that each fit, keeping every word; a label that fits stays one line.
func test_mapcmd_cursor_label_wraps(t) -> void:
	var f: Font = PixelFontW.get_font_outlined()
	var fs := PixelFontW.size_for(2)
	var text := "Wooden footbridge - too long: a wooden footbridge spans at most 8 tiles of water and this one is 16"
	var full := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var one := Overlay.wrap_text(f, text, fs, full + 1.0)
	t.check(one.size() == 1 and one[0] == text, "fits: one line unchanged (%d lines)" % one.size())
	var maxw := full * 0.4
	var lines := Overlay.wrap_text(f, text, fs, maxw)
	t.check(lines.size() >= 3, "wraps into %d lines" % lines.size())
	var fit := true
	for ln in lines:
		if f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > maxw:
			fit = false
	t.check(fit, "every line fits %.0f px: %s" % [maxw, lines])
	t.check(" ".join(lines) == text, "no word lost: '%s'" % " ".join(lines))
