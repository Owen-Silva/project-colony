extends RefCounted
## Lane army-ui: ui/map_overlays.gd (rings, order paths, formation drag, army placement tool) and the game/main.gd
## hooks (1-9 pick squads on the map, Esc order, right-click orders reach the sim's queue). Scene tests: a real Sim
## with 3 recruited militia (tests/test_army_screen.gd helpers); the overlay drives a stub map whose screen is
## tiles * PPT around a centre tile, so every click lands on a known tile. Checks read only what the overlay emits.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const AS = preload("res://tests/test_army_screen.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const Overlay = preload("res://ui/map_overlays.gd")

const SEED := 6161
const PPT := 8.0
const CENTRE := Vector2(640, 360)

## The map view surface the overlay reads (tile_pos_to_screen / screen_to_tile_f / ppt / can_place / visible).
class StubMap extends RefCounted:
	var visible := true
	var ppt := 8.0
	var origin := Vector2()            # tile at the screen centre
	var centre := Vector2(640, 360)
	var place_ok := true
	func tile_pos_to_screen(tx: float, ty: float) -> Vector2:
		return (Vector2(tx, ty) - origin) * ppt + centre
	func screen_to_tile_f(sp: Vector2) -> Array:
		var t := (sp - centre) / ppt + origin
		return [t.x, t.y]
	func can_place() -> bool:
		return place_ok

class StubMain extends Node:
	var map_view = null
	var camera = null
	var chunks = null
	var zoom := 1.0

static func _btn(b: MouseButton, pressed: bool, at: Vector2, shift := false, ctrl := false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = b
	e.pressed = pressed
	e.position = at
	e.shift_pressed = shift
	e.ctrl_pressed = ctrl
	return e

static func _move(at: Vector2, mask := 0) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.button_mask = mask
	return e

## A standing row of squad `sq` (-1 none).
static func _member(s, sq: int) -> int:
	var a = s.army
	for u in a.n:
		var st: int = a.state[u]
		if int(a.squad[u]) == sq and st != AD.St.FREE and st != AD.St.DOWNED and st != AD.St.GARRISON:
			return u
	return -1

## [sim, squads, overlay, chips, stub main, got commands, member row]; the map is centred on the member.
func _rig(t) -> Array:
	var r := AS._with_squad(SEED)
	var s = r[0]
	var sqs: Array = r[2]
	var chips = SquadChips.new()
	t.root.add_child(chips)
	chips.setup(s, 0)
	var m := StubMain.new()
	m.map_view = StubMap.new()
	t.root.add_child(m)
	var ov = Overlay.new()
	t.root.add_child(ov)
	ov.setup(m, chips, s, 0)
	var got: Array = []
	ov.command.connect(func(c): got.append(c))
	var u := -1 if sqs.is_empty() else _member(s, int(sqs[0]))
	if u >= 0:
		m.map_view.origin = Vector2(s.army.x[u] / float(Defs.SUB), s.army.y[u] / float(Defs.SUB))
	return [s, sqs, ov, chips, m, got, u]

static func _free(rig: Array) -> void:
	rig[2].queue_free()
	rig[3].queue_free()
	rig[4].queue_free()

## Screen point of the middle of tile (tx, ty).
static func _at(ov, tx: int, ty: int) -> Vector2:
	return ov.to_screen(tx + 0.5, ty + 0.5)

func scene_test_overlay_click_selects_and_orders(t) -> void:
	var rig := _rig(t)
	var s = rig[0]
	var sqs: Array = rig[1]
	var ov = rig[2]
	var chips = rig[3]
	var got: Array = rig[5]
	var u: int = rig[6]
	t.check(sqs.size() >= 1 and u >= 0, "a recruited squad with a standing soldier (%s, row %d)" % [sqs, u])
	if u < 0:
		_free(rig)
		return
	var sq := int(sqs[0])
	var sp: Vector2 = ov.to_screen(s.army.x[u] / float(Defs.SUB), s.army.y[u] / float(Defs.SUB))
	t.check(ov.unit_at(sp, true) >= 0 and ov.unit_at(sp, false) == -1, "my soldier is picked as mine only")
	# No selection: right-click is not ours (the map / world keep it).
	t.check(not ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, sp)), "right-click with nothing selected passes through")
	t.check(ov.map_input(_btn(MOUSE_BUTTON_LEFT, true, sp)), "left-click on my soldier is used")
	t.check(chips.selected == PackedInt32Array([sq]), "it selects his squad (%s)" % [chips.selected])
	# Right-click an empty tile 6 east: move there.
	var home: Vector2 = ov.to_tile(sp)
	var tx := posmod(floori(home.x) + 6, Defs.WORLD_W)
	var ty := floori(home.y)
	var dst := _at(ov, tx, ty)
	t.check(ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, dst)), "right press with a selection is used")
	t.check(ov.map_input(_btn(MOUSE_BUTTON_RIGHT, false, dst)), "right release is used")
	t.check(got.size() == 1, "one command (%d)" % got.size())
	if got.size() == 1:
		var c: Dictionary = got[0]
		t.check(c.type == "army_order" and c.op == "move" and c.squads == [sq], "a move order for the squad (%s)" % [c])
		t.check(int(c.x) == tx and int(c.y) == ty and not bool(c.q), "to the clicked tile, not queued (%s)" % [c])
		t.check(int(c.x2) == -1 and int(c.target) == -1, "no line, no target")
		t.check(int(c.tick) == int(s.tick), "stamped with the sim tick")
	# Shift = queue; Ctrl = engage (attack-move).
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, dst, true))
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, false, dst, true))
	t.check(got.size() == 2 and bool(got[1].q) and got[1].op == "move", "Shift queues the move (%s)" % [got.back()])
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, dst, false, true))
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, false, dst, false, true))
	t.check(got.size() == 3 and got[2].op == "engage" and int(got[2].x) == tx, "Ctrl sends engage (%s)" % [got.back()])
	# Left-click on empty ground drops the selection and is not used (the click does what it did before).
	t.check(not ov.map_input(_btn(MOUSE_BUTTON_LEFT, true, dst)), "left-click on the ground passes through")
	t.check(not chips.has_selection(), "and clears the squads")
	t.check(not ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, dst)), "right-click after that is the map's again")
	t.check(got.size() == 3, "no stray commands (%d)" % got.size())
	_free(rig)

func scene_test_overlay_formation_drag_and_attack(t) -> void:
	var rig := _rig(t)
	var s = rig[0]
	var sqs: Array = rig[1]
	var ov = rig[2]
	var chips = rig[3]
	var got: Array = rig[5]
	var u: int = rig[6]
	if u < 0:
		t.check(false, "no standing soldier")
		_free(rig)
		return
	var sq := int(sqs[0])
	chips.select_only(sq)
	var home: Vector2 = ov.to_tile(ov.to_screen(s.army.x[u] / float(Defs.SUB), s.army.y[u] / float(Defs.SUB)))
	var ax := posmod(floori(home.x) + 4, Defs.WORLD_W)
	var ay := floori(home.y) - 3
	var p0 := _at(ov, ax, ay)
	var p1 := p0 + Vector2(PPT * 8, PPT * 2)   # 8 tiles east, 2 south
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, p0))
	t.check(ov.map_input(_move(p0 + Vector2(3, 0), MOUSE_BUTTON_MASK_RIGHT)), "motion while the right button is down is used")
	t.check(not ov._dragging, "a few px is still a click")
	ov.map_input(_move(p1, MOUSE_BUTTON_MASK_RIGHT))
	t.check(ov._dragging and ov._wants_draw(), "past DRAG_PX it is a formation line, drawn")
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, false, p1))
	t.check(got.size() == 1, "one command for the line (%d)" % got.size())
	if got.size() == 1:
		var c: Dictionary = got[0]
		t.check(c.op == "move" and int(c.x) == ax and int(c.y) == ay, "line starts at the press tile (%s)" % [c])
		t.check(int(c.x2) == posmod(ax + 8, Defs.WORLD_W) and int(c.y2) == ay + 2, "and ends at the release tile (%s)" % [c])
	t.check(not ov._dragging and not ov._rdown, "released: no drag left")
	# Esc mid-drag drops the drag first, then the squads.
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, p0))
	ov.map_input(_move(p1, MOUSE_BUTTON_MASK_RIGHT))
	t.check(ov.escape() and not ov._dragging and chips.has_selection(), "Esc drops the drag, keeps the squads")
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, false, p1))
	t.check(got.size() == 1, "the release after Esc sends nothing (%d)" % got.size())
	t.check(ov.escape() and not chips.has_selection(), "Esc again clears the squads")
	t.check(not ov.escape(), "Esc with nothing left is not used")
	# Right-click on an enemy soldier: attack him (Ctrl forces engage to the ground instead).
	chips.select_only(sq)
	var ex := posmod(floori(home.x) - 9, Defs.WORLD_W)
	var ey := floori(home.y) + 7
	var foe: int = s.army.spawn("militia", AD.Faction.BANDIT, ex * Defs.SUB + Defs.SUB / 2, ey * Defs.SUB + Defs.SUB / 2)
	var fp := _at(ov, ex, ey)
	t.check(ov.unit_at(fp, false) == foe and ov.unit_at(fp, true) == -1, "the bandit is picked as not mine")
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, fp))
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, false, fp))
	t.check(got.size() == 2 and got[1].op == "attack" and int(got[1].target) == foe, "right-click on him = attack (%s)" % [got.back()])
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, fp, false, true))
	ov.map_input(_btn(MOUSE_BUTTON_RIGHT, false, fp, false, true))
	t.check(got.size() == 3 and got[2].op == "engage" and int(got[2].target) == -1, "Ctrl on him = engage the ground (%s)" % [got.back()])
	_free(rig)

func scene_test_overlay_placement_tool(t) -> void:
	var rig := _rig(t)
	var s = rig[0]
	var ov = rig[2]
	var m = rig[4]
	var got: Array = rig[5]
	var home: Vector2i = s.colony.home
	m.map_view.origin = Vector2(home.x, home.y)
	var done := [0]
	ov.placed_done.connect(func(): done[0] += 1)
	ov.start_place("farm")
	t.check(ov.placing() == "", "only army pieces start the tool")
	# A palisade run: press, drag 4 tiles, release = one wall command a -> b.
	var a := Vector2i(posmod(home.x + 5, Defs.WORLD_W), home.y + 5)
	ov.start_place("palisade")
	t.check(ov.placing() == "palisade" and ov._wants_draw(), "palisade tool on, drawn")
	t.check(ov.map_input(_btn(MOUSE_BUTTON_LEFT, true, _at(ov, a.x, a.y))), "press used")
	t.check(ov.map_input(_move(_at(ov, a.x + 4, a.y), MOUSE_BUTTON_MASK_LEFT)), "drag used")
	t.check(ov._run.size() == 5, "the preview covers the run (%d tiles)" % ov._run.size())
	t.check(got.is_empty(), "nothing sent before the release")
	t.check(ov.map_input(_btn(MOUSE_BUTTON_LEFT, false, _at(ov, a.x + 4, a.y))), "release used")
	t.check(got.size() == 1, "one command for the run (%d)" % got.size())
	if got.size() == 1:
		var c: Dictionary = got[0]
		t.check(c.type == "wall" and c.kind == "palisade", "a wall command (%s)" % [c])
		t.check(int(c.x) == a.x and int(c.y) == a.y and int(c.x2) == posmod(a.x + 4, Defs.WORLD_W) and int(c.y2) == a.y, "a -> b (%s)" % [c])
	t.check(ov.placing() == "palisade", "the wall tool stays on for the next run")
	t.check(not ov.map_input(_btn(MOUSE_BUTTON_WHEEL_UP, true, _at(ov, a.x, a.y))), "the wheel still zooms")
	# Map zoomed too far out: a click does nothing (the label says zoom in).
	m.map_view.place_ok = false
	t.check(ov.map_input(_btn(MOUSE_BUTTON_LEFT, true, _at(ov, a.x, a.y))), "zoomed out: the click is used")
	ov.map_input(_btn(MOUSE_BUTTON_LEFT, false, _at(ov, a.x, a.y)))
	t.check(got.size() == 1, "zoomed out: nothing placed (%d)" % got.size())
	m.map_view.place_ok = true
	# Right-click stops the tool.
	t.check(ov.map_input(_btn(MOUSE_BUTTON_RIGHT, true, _at(ov, a.x, a.y))) and ov.placing() == "", "right-click stops the tool")
	t.check(done[0] == 1, "placed_done once (%d)" % done[0])
	# Spike traps: a run too, as a trap command.
	ov.start_place("spike_trap")
	var b := Vector2i(a.x, a.y + 2)
	ov.map_input(_btn(MOUSE_BUTTON_LEFT, true, _at(ov, b.x, b.y)))
	ov.map_input(_move(_at(ov, b.x, b.y + 2), MOUSE_BUTTON_MASK_LEFT))
	ov.map_input(_btn(MOUSE_BUTTON_LEFT, false, _at(ov, b.x, b.y + 2)))
	t.check(got.size() == 2 and got[1].type == "trap" and int(got[1].y) == b.y and int(got[1].y2) == b.y + 2, "a trap run (%s)" % [got.back()])
	# One-tile pieces: placed on the press.
	ov.start_place("tower")
	ov.map_input(_btn(MOUSE_BUTTON_LEFT, true, _at(ov, a.x - 3, a.y)))
	t.check(got.size() == 3 and got[2].type == "wall" and got[2].kind == "tower", "a tower on the press (%s)" % [got.back()])
	if got.size() == 3:
		t.check(int(got[2].x) == int(got[2].x2) and int(got[2].y) == int(got[2].y2), "one tile (%s)" % [got[2]])
	t.check(ov.escape() and ov.placing() == "", "Esc stops the tool")
	# Barracks: the click is the footprint's centre; one place command, then the tool closes.
	ov.start_place(B.KIND)
	var cx := posmod(home.x - 6, Defs.WORLD_W)
	ov.map_input(_btn(MOUSE_BUTTON_LEFT, true, _at(ov, cx, home.y + 6)))
	t.check(got.size() == 4 and got[3].type == "place" and got[3].kind == "barracks", "a barracks place command (%s)" % [got.back()])
	if got.size() == 4:
		t.check(int(got[3].x) == posmod(cx - 1, Defs.WORLD_W) and int(got[3].y) == home.y + 5, "top-left of a 3x3 around the click (%s)" % [got[3]])
	t.check(ov.placing() == "", "the barracks tool closes once placed")
	t.check(done[0] == 3, "placed_done for each close (%d)" % done[0])
	t.check(not ov.escape(), "Esc after that is not the tool's")
	_free(rig)

func scene_test_overlay_preview_reasons(t) -> void:
	var rig := _rig(t)
	var s = rig[0]
	var ov = rig[2]
	var m = rig[4]
	var home: Vector2i = s.colony.home
	m.map_view.origin = Vector2(home.x, home.y)
	ov.start_place("stone_wall")
	var far := Vector2i(posmod(home.x + Defs.COLONY_RADIUS + 10, Defs.WORLD_W), home.y)
	ov.map_input(_move(_at(ov, far.x, far.y)))
	t.check(ov._run.size() == 1 and ov._run_ok[0] == 0, "out of reach: the tile is red")
	t.check(ov._why == "too far from your colony", "with the sim's reason (%s)" % ov._why)
	ov.root.queue_redraw()   # drawing the label must not error
	ov.cancel_place()
	t.check(not ov._wants_draw(), "nothing to draw once the tool is off and nothing is selected")
	_free(rig)

# --- game/main.gd hooks ----------------------------------------------------------------------------------------

static func _key(k: Key, pressed := true, shift := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = k
	e.physical_keycode = k
	e.pressed = pressed
	e.shift_pressed = shift
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

## The strip's chips and buttons as one screen rect (the row spans the width and centres them).
func _strip(ch) -> Rect2:
	var r: Rect2 = ch._row.get_global_rect()
	var w: float = ch._row.get_combined_minimum_size().x
	return Rect2(r.position.x + (r.size.x - w) * 0.5, r.position.y, w, r.size.y)

func _clear_of(ch, c) -> bool:
	return c == null or not c.is_visible_in_tree() or not _strip(ch).intersects(c.get_global_rect())

## Info only (no check): a strip that overlaps a bar or the key card before the HUDs had a frame to lay out.
func _note_overlap(m, view: String) -> void:
	for c in [m.hud_survival.hp_bar, m.hud_colony.pack_box, m.map_view.find_child("MapKeys", true, false)]:
		if not _clear_of(m.squad_chips, c):
			print("  info army-ui no-frame %s: strip %s on %s %s" % [view, _strip(m.squad_chips), c.name, c.get_global_rect()])

func scene_test_main_digits_pick_squads_on_the_map(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "armyui_saves/"
	m.worlds_dir = t.tmp_dir + "armyui_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = m.sim
	var c = s.colony
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000
	c.add_colonists(10)
	var p := AS._spot(c, B.KIND)
	var id: int = c.place(B.KIND, p.x, p.y) if p.x >= 0 else 0
	t.check(id > 0, "a barracks was placed")
	if id <= 0:
		m.queue_free()
		return
	c.complete(c.building(id))
	AS._apply_now(s, [Commands.recruit(0, id, "militia", 3)])
	for i in 5:
		s.step()
	m.squad_chips.refresh()
	t.check(m.squad_chips.has_squads(), "the chips show my squad")
	var sq: int = m.squad_chips._ids[0] if m.squad_chips.has_squads() else -1
	# Where the strip lands needs laid-out HUDs (container sorts and theme fonts arrive a frame late; this test runs
	# inside one frame): tools/qa/army_map_shots.gd checks it on real frames (AMAP OVERLAP), test_squad_chips.gd checks
	# the placement maths with plain controls. Here: main hands the right controls over (a no-frame overlap is logged).
	t.check(m.squad_chips.above.has(m.hud_survival.hp_bar) and m.squad_chips.above.has(m.hud_colony.pack_box),
		"main tells the chips about the health and pack bars")
	_note_overlap(m, "world")
	# World view: 1 is still the Build menu.
	_tap(m, KEY_1)
	t.check(not m.squad_chips.has_selection(), "in the world view 1 does not pick a squad")
	_tap(m, KEY_1)   # 1 again closes Build mode
	_tap(m, KEY_3)
	t.check(m.map_view.visible, "3 opens the map")
	_tap(m, KEY_1)
	t.check(m.squad_chips.selected == PackedInt32Array([sq]), "on the map 1 picks squad chip 1 (%s)" % [m.squad_chips.selected])
	t.check(m.map_view.visible and m.menus.open_slot() == 2, "and the map stays open (slot %d)" % m.menus.open_slot())
	t.check(m.army_screen._selected == PackedInt32Array([sq]), "the Army screen follows the selection (%s)" % [m.army_screen._selected])
	m.squad_chips.refresh()
	var keys = m.map_view.find_child("MapKeys", true, false)
	t.check(keys != null and m.squad_chips.beside.has(keys), "main hands the map's key card to the chips")
	_note_overlap(m, "map")
	# A right-click on the map now orders the squad through the command queue.
	var u := _member(s, sq)
	var before := 0
	for q in s._queue:
		if q.get("type") == "army_order":
			before += 1
	if u >= 0:
		var tx := posmod(int(s.army.x[u] / Defs.SUB) + 3, Defs.WORLD_W)
		var ty := int(s.army.y[u] / Defs.SUB)
		var sp: Vector2 = m.army_overlay.to_screen(tx + 0.5, ty + 0.5)
		m._map_input(_btn(MOUSE_BUTTON_RIGHT, true, sp))
		m._map_input(_btn(MOUSE_BUTTON_RIGHT, false, sp))
		var orders: Array = []
		for q in s._queue:
			if q.get("type") == "army_order":
				orders.append(q)
		t.check(orders.size() == before + 1, "one army_order queued on the sim (%d -> %d)" % [before, orders.size()])
		if orders.size() == before + 1:
			t.check(orders.back().squads == [sq] and orders.back().op == "move", "for the squad (%s)" % [orders.back()])
	# Esc clears the squads before it closes the map.
	_tap(m, KEY_ESCAPE)
	t.check(not m.squad_chips.has_selection(), "Esc clears the squads")
	t.check(m.map_view.visible, "the map is still open after the first Esc")
	m.queue_free()
