extends RefCounted
## Lane map-click: on the M map a left click on a building of mine opens it, also with soldiers of mine near or on it
## (play test 12-21, N9: each click picked the squad). Every click is a real InputEventMouseButton pushed into the
## viewport of a real main (1280x720 SubViewport), so it takes the player's path: HUD, main._unhandled_input,
## main._map_input, the army overlay, main._map_click. Soldiers have no mark of their own on the M map: the only one
## drawn is the ring round a SELECTED squad (one per squad, at its centre).

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CmdArmy = preload("res://sim/army/commands_army.gd")
const AS = preload("res://tests/test_army_screen.gd")
const MapView = preload("res://game/map_view.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const VP := Vector2i(1280, 720)
const SEED := 6161
const USUAL := 3                 # MapView.ZOOMS[3] = 3 px a tile, the zoom every open starts at
const KINDS := ["barracks", "campfire", "house", "stone_house", "storage", "coal_generator", "university"]

var _keep := 1

## [main, sim, viewport, building ids]: a small town, the M map open on it at 3 px a tile, `n` squads of 5 militia.
func _rig(t, n: int) -> Array:
	_keep = GameTheme.ui_scale
	var sv := SubViewport.new()
	sv.size = VP
	sv.gui_disable_input = false
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "map_click_saves/"
	m.worlds_dir = t.tmp_dir + "map_click_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = AS._with_barracks(SEED)[0]
	var c = s.colony
	for k in KINDS:
		if not Defs.BUILDINGS.has(k):
			continue
		var p := AS._spot(c, k)
		var id: int = c.place(k, p.x, p.y) if p.x >= 0 else 0
		if id > 0:
			c.complete(c.building(id))
	for i in n:
		AS._apply_now(s, [CmdArmy.army_spawn(s.tick, "militia", AD.player_faction(0), posmod(c.home.x + 8 + i, Defs.WORLD_W), c.home.y, 5)])
	m._attach(s)
	m._process(0.016)
	m.open_map()
	m.map_view.set_zoom_index(USUAL)
	m.map_view.center_on(c.home.x, c.home.y)
	m.squad_chips.refresh()
	var ids: Array = []
	for b in c.buildings:
		ids.append(int(b.id))
	return [m, s, sv, ids]

func _done(rig: Array) -> void:
	rig[0].mouse_override = null
	rig[0].queue_free()
	rig[2].queue_free()
	GameTheme.ui_scale = _keep

static func _mouse(rig: Array, btn: MouseButton, down: bool, at: Vector2, shift := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = down
	e.position = at
	e.global_position = at
	e.shift_pressed = shift
	e.button_mask = (1 << (btn - 1)) if down else 0
	rig[0].mouse_override = at
	rig[2].push_input(e, true)

static func _click(rig: Array, at: Vector2, shift := false, btn := MOUSE_BUTTON_LEFT) -> void:
	_mouse(rig, btn, true, at, shift)
	_mouse(rig, btn, false, at, shift)

static func _clear(rig: Array) -> void:
	rig[0].squad_chips.clear()
	rig[0].deselect()

static func _mine(rig: Array) -> Array:
	var out := PackedInt32Array()
	rig[0].squad_chips._mine(rig[1].army, out)
	return Array(out)

## Every soldier of squad `sq` stands at tile position `p`.
static func _stand(rig: Array, sq: int, p: Vector2) -> void:
	var a = rig[1].army
	for u in a.squads.members[sq]:
		a.x[u] = posmod(roundi(p.x * Defs.SUB), Defs.WORLD_W_SUB)
		a.y[u] = roundi(p.y * Defs.SUB)

static func _mid(b: Dictionary) -> Vector2:
	return Vector2(b.x + b.w * 0.5, b.y + b.h * 0.5)

static func _scr(rig: Array, p: Vector2) -> Vector2:
	return rig[0].map_view.tile_pos_to_screen(p.x, p.y)

static func _barracks(rig: Array) -> Dictionary:
	for b in rig[1].colony.buildings:
		if b.kind == "barracks":
			return b
	return {}

static func _state(rig: Array) -> String:
	return "building %d, squads %s" % [rig[0].selected_id, rig[0].squad_chips.selected]

func scene_test_map_click_building_beside_a_squad(t) -> void:
	var rig := _rig(t, 1)
	var m = rig[0]
	var b := _barracks(rig)
	var mine := _mine(rig)
	t.check(not b.is_empty() and mine.size() == 1 and is_equal_approx(m.map_view.ppt, 3.0), "a barracks, one squad (%s), 3 px a tile" % [mine])
	if b.is_empty() or mine.is_empty():
		_done(rig)
		return
	var sq := int(mine[0])
	var at := _scr(rig, _mid(b))
	# Control: with the soldiers far off, the same click opens it (so the rig itself works).
	_stand(rig, sq, _mid(b) + Vector2(60, 0))
	_click(rig, at)
	t.check(m.selected_id == int(b.id), "soldiers far away: the click opens the barracks (%s)" % _state(rig))
	_clear(rig)
	# N9: a soldier 3 tiles from it (9 px).
	_stand(rig, sq, _mid(b) + Vector2(3, 0))
	_click(rig, at)
	t.check(m.selected_id == int(b.id) and not m.squad_chips.has_selection(), "a squad 3 tiles away: it still opens (%s)" % _state(rig))
	t.check(m.hud_colony.panel.visible, "its panel is up")
	_clear(rig)
	# With the squad selected (by its key), a click on the building drops it and goes on to the building, as before.
	_stand(rig, sq, _mid(b) + Vector2(5, 0))
	m.squad_chips.select_only(sq)
	_click(rig, at)
	t.check(m.selected_id == int(b.id) and not m.squad_chips.has_selection(), "squad selected: dropped, the building opens (%s)" % _state(rig))
	_done(rig)

func scene_test_map_click_soldiers_on_a_building(t) -> void:
	var rig := _rig(t, 1)
	var m = rig[0]
	var b := _barracks(rig)
	var mine := _mine(rig)
	if b.is_empty() or mine.is_empty():
		t.check(false, "a barracks and a squad")
		_done(rig)
		return
	var sq := int(mine[0])
	var at := _scr(rig, _mid(b))
	_stand(rig, sq, _mid(b))
	_click(rig, at)
	t.check(m.selected_id == int(b.id) and not m.squad_chips.has_selection(), "a click opens the building (%s)" % _state(rig))
	_clear(rig)
	_click(rig, at, true)
	t.check(m.squad_chips.selected == PackedInt32Array([sq]) and m.selected_id == 0, "Shift-click picks the squad on it (%s)" % _state(rig))
	_click(rig, at, true)
	t.check(not m.squad_chips.has_selection(), "Shift-click again lets it go (%s)" % _state(rig))
	# A box dragged from the building over them (the army panel is up).
	_clear(rig)
	t.check(m.army_overlay.panel_on() and not m.army_overlay.panel.collapsed, "the army panel is up")
	_mouse(rig, MOUSE_BUTTON_LEFT, true, at - Vector2(3, 3))
	for i in [6.0, 20.0]:
		var mv := InputEventMouseMotion.new()
		mv.position = at + Vector2(i, i)
		mv.global_position = mv.position
		mv.button_mask = MOUSE_BUTTON_MASK_LEFT
		rig[2].push_input(mv, true)
	_mouse(rig, MOUSE_BUTTON_LEFT, false, at + Vector2(20, 20))
	t.check(m.squad_chips.selected == PackedInt32Array([sq]) and m.selected_id == 0, "a box started on the building selects them (%s)" % _state(rig))
	_done(rig)

func scene_test_map_click_ring_and_open_ground(t) -> void:
	var rig := _rig(t, 2)
	var m = rig[0]
	var b := _barracks(rig)
	var mine := _mine(rig)
	if b.is_empty() or mine.size() < 2:
		t.check(false, "a barracks and two squads")
		_done(rig)
		return
	var sq := int(mine[0])
	var other := int(mine[1])
	var at := _scr(rig, _mid(b))
	# The ring (radius 7 at 3 px a tile) is drawn over the building's middle: its squad keeps the click.
	_stand(rig, sq, _mid(b) - Vector2(8.0 / 3.0, 0))
	_stand(rig, other, _mid(b) + Vector2(60, 0))
	m.squad_chips.set_selection([sq, other])
	_click(rig, at)
	t.check(m.squad_chips.selected == PackedInt32Array([sq]) and m.selected_id == 0, "a click on the ring picks its squad (%s)" % _state(rig))
	# Not selected = no ring drawn = the building.
	_clear(rig)
	_click(rig, at)
	t.check(m.selected_id == int(b.id), "no ring there: the building opens (%s)" % _state(rig))
	# Inside the ring, not on it: the building.
	_clear(rig)
	_stand(rig, sq, _mid(b))
	m.squad_chips.select_only(sq)
	_click(rig, at)
	t.check(m.selected_id == int(b.id) and not m.squad_chips.has_selection(), "inside the ring the building opens (%s)" % _state(rig))
	# Open ground: only a click on the soldier (map-1222; it was 14 px round him).
	_clear(rig)
	var far := _mid(b) + Vector2(60, 0)
	_click(rig, _scr(rig, far) + Vector2(5, 0))
	t.check(m.squad_chips.selected == PackedInt32Array([other]), "open ground, 5 px from a soldier: his squad (%s)" % _state(rig))
	_clear(rig)
	_click(rig, _scr(rig, far) + Vector2(9, 0))
	t.check(not m.squad_chips.has_selection() and m.selected_id == 0, "9 px beside him: nothing (%s)" % _state(rig))
	# Right-click on a foreign soldier beside my building still attacks him.
	var got: Array = []
	m.army_overlay.command.connect(func(c): got.append(c))
	var fp := _mid(b) + Vector2(1.5, 0)
	var foe: int = rig[1].army.spawn("militia", AD.Faction.BANDIT, posmod(roundi(fp.x * Defs.SUB), Defs.WORLD_W_SUB), roundi(fp.y * Defs.SUB))
	m.squad_chips.select_only(other)
	_click(rig, at, false, MOUSE_BUTTON_RIGHT)
	t.check(got.size() == 1 and int(got[0].get("target", -1)) == foe, "right-click beside my building: attack him (%s)" % [got])
	# map-1222: a right-click beside him goes where the player pointed, not to him.
	got.clear()
	m.squad_chips.select_only(other)
	_click(rig, _scr(rig, fp) + Vector2(10, 0), false, MOUSE_BUTTON_RIGHT)
	t.check(got.size() == 1 and String(got[0].get("op", "")) == "move", "right-click 10 px beside him: walk there (%s)" % [got])
	_done(rig)

## Zoomed in on the world nothing changes: a soldier on a building is picked.
func scene_test_map_click_world_view_unchanged(t) -> void:
	var rig := _rig(t, 1)
	var m = rig[0]
	var b := _barracks(rig)
	var mine := _mine(rig)
	if b.is_empty() or mine.is_empty():
		t.check(false, "a barracks and a squad")
		_done(rig)
		return
	m.close_map()
	_stand(rig, int(mine[0]), _mid(b))
	var ov = m.army_overlay
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.position = ov.to_screen(_mid(b).x, _mid(b).y)
	t.check(ov.world_input(e) and m.squad_chips.selected == PackedInt32Array([int(mine[0])]), "world view: the soldier on it is picked (%s)" % _state(rig))
	# map-1222: his head and shoulders are him; the ground beside his feet is not.
	m.squad_chips.clear()
	m.deselect()
	var feet: Vector2 = e.position
	var ppt: float = ov._px_per_tile()
	t.check(ov.unit_at(feet + Vector2(0, -0.6 * ppt), true) >= 0, "world view: a click on his head picks him")
	t.check(ov.unit_at(feet + Vector2(maxf(7.0, 0.42 * ppt), 0), true) < 0, "world view: a click beside him does not (%s px a tile)" % ppt)
	_done(rig)

## The click at `at` opened a building whose drawn box is under it (at 0.5 px a tile the 5 px boxes overlap).
static func _opened_there(rig: Array, at: Vector2) -> bool:
	var b = rig[1].colony.building(rig[0].selected_id) if rig[0].selected_id != 0 else null
	return b != null and MapView.building_rect(rig[0].map_view, b).grow(0.01).has_point(at)

## The click at `at` picked one squad, and a soldier of it stands within 1 px (at 0.5 px a tile they overlap).
static func _picked_there(rig: Array, at: Vector2) -> bool:
	var sel: PackedInt32Array = rig[0].squad_chips.selected
	if sel.size() != 1:
		return false
	for u in rig[1].army.squads.members[sel[0]]:
		if _scr(rig, Vector2(rig[1].army.x[u], rig[1].army.y[u]) / float(Defs.SUB)).distance_to(at) <= 1.0:
			return true
	return false

## Brief step 5: 40 soldiers in and round a town, 20 clicks per aim, at the smallest and the usual zoom. Prints
## "MAPCLICK <px a tile> <aim> <hits>/20" (the before / after numbers of the lane).
func scene_test_map_click_counts(t) -> void:
	var rig := _rig(t, 8)
	var m = rig[0]
	var a = rig[1].army
	var c = rig[1].colony
	var mine := _mine(rig)
	var rows: Array = []
	for sq in mine:
		for u in a.squads.members[sq]:
			rows.append(u)
	t.check(mine.size() == 8 and rows.size() == 40 and rig[3].size() >= 4, "8 squads, 40 soldiers (%d), %d buildings" % [rows.size(), rig[3].size()])
	if mine.size() < 8 or rows.size() < 40:
		_done(rig)
		return
	# A golden-angle spiral out to 14 tiles, squad by squad: some stand on buildings, most between them.
	for i in rows.size():
		var p := Vector2(c.home) + Vector2(0.5, 0.5) + Vector2.from_angle(i * 2.399963) * (14.0 * sqrt((i + 0.5) / 40.0))
		a.x[rows[i]] = posmod(roundi(p.x * Defs.SUB), Defs.WORLD_W_SUB)
		a.y[rows[i]] = roundi(p.y * Defs.SUB)
	for zi in [0, USUAL]:
		m.map_view.set_zoom_index(zi)
		m.map_view.center_on(c.home.x, c.home.y)
		var tag := "%s px a tile" % m.map_view.ppt
		var hit := {"building": 0, "building, a squad selected": 0, "soldier": 0, "soldier, Shift": 0, "ring": 0}
		var over := 0
		var over_ok := 0
		var ringed := 0
		var wrong := 0
		for i in 20:
			var b: Dictionary = c.buildings[i % c.buildings.size()]
			var k: int = i / c.buildings.size()
			var at := _scr(rig, Vector2(b.x + k % int(b.w) + 0.5, b.y + (k / int(b.w)) % int(b.h) + 0.5)).round()   # whole pixels, as a cursor
			_clear(rig)
			_click(rig, at)
			hit["building"] += int(_opened_there(rig, at))
			_clear(rig)
			m.squad_chips.select_only(int(mine[i % 8]))
			_click(rig, at)
			var opened: bool = _opened_there(rig, at) and not m.squad_chips.has_selection()
			hit["building, a squad selected"] += int(opened)
			# the one exception: the click is on the line of that squad's ring (2 px wide, 3 px dark line 1 px outside)
			var rd := _scr(rig, Vector2(SquadChips.squad_centre(a, int(mine[i % 8]))) / float(Defs.SUB)).distance_to(at) - maxf(7.0, m.map_view.ppt * 1.6)
			var on_ring := rd >= -1.0 and rd <= 2.5
			ringed += int(on_ring)
			wrong += int(opened == on_ring)
			# a soldier (nothing is drawn where he stands): his squad is picked
			var u: int = rows[i * 2]
			at = _scr(rig, Vector2(a.x[u], a.y[u]) / float(Defs.SUB)).round()
			var on := false
			for bb in c.buildings:
				on = on or MapView.building_rect(m.map_view, bb).has_point(at)
			_clear(rig)
			_click(rig, at)
			hit["soldier"] += int(_picked_there(rig, at))
			over += int(on)
			over_ok += int(on and _opened_there(rig, at))
			_clear(rig)
			_click(rig, at, true)
			hit["soldier, Shift"] += int(_picked_there(rig, at))
			# the drawn ring of a selected squad: a click on its line keeps that squad
			var sq := int(mine[i % 8])
			_clear(rig)
			m.squad_chips.select_only(sq)
			var ctr := SquadChips.squad_centre(a, sq)
			at = _scr(rig, Vector2(ctr) / float(Defs.SUB)) + Vector2.from_angle(i * 2.399963) * maxf(7.0, m.map_view.ppt * 1.6)
			_click(rig, at)
			hit["ring"] += int(m.squad_chips.selected == PackedInt32Array([sq]))
		for k in hit:
			print("MAPCLICK %s, aimed at %s: %d/20" % [tag, k, hit[k]])
		print("MAPCLICK %s, soldiers aimed at that stand over a building: %d, of those opened the building: %d" % [tag, over, over_ok])
		print("MAPCLICK %s, of the clicks on a building with a squad selected, on its ring's line: %d" % [tag, ringed])
		t.check(wrong == 0, "%s: a squad selected: the building opens unless the click is on the ring's line (%d wrong)" % [tag, wrong])
		t.check(hit["building"] == 20, "%s: every click on a building opens it (%d/20)" % [tag, hit["building"]])
		t.check(over_ok == over and hit["soldier"] == 20 - over, "%s: soldiers on open ground are picked (%d), over a building it opens (%d of %d)" % [tag, hit["soldier"], over_ok, over])
		t.check(hit["soldier, Shift"] == 20, "%s: Shift-click picks every soldier's squad (%d/20)" % [tag, hit["soldier, Shift"]])
	_done(rig)

## Lane ui-left: a building in hand goes down where you click, also right beside your own soldiers (map and world).
func scene_test_map_click_places_beside_a_squad(t) -> void:
	var rig := _rig(t, 1)
	var m = rig[0]
	var s = rig[1]
	var c = s.colony
	var mine := _mine(rig)
	for in_map in [true, false]:
		var tag := "map" if in_map else "world"
		if not in_map:
			m.close_map()
			m._process(0.016)
		_clear(rig)
		m.set_hand("campfire")
		t.check(m.build_kind == "campfire", "%s: a campfire is in hand ('%s')" % [tag, m.build_kind])
		var p := AS._spot(c, "campfire")
		t.check(p.x >= 0, "%s: a free tile" % tag)
		_stand(rig, mine[0], Vector2(p) + Vector2(0.5, 0.5))
		m._process(0.016)
		var before: int = c.buildings.size()
		var at: Vector2 = m.army_overlay.to_screen(p.x + 0.5, p.y + 0.5).round()
		_click(rig, at)
		s.step()
		s.step()
		t.check(not m.squad_chips.has_selection(), "%s: the squad stays unpicked (%s)" % [tag, _state(rig)])
		t.check(c.buildings.size() == before + 1, "%s: the campfire went down (%d, was %d)" % [tag, c.buildings.size(), before])
		m.set_hand("")
	_done(rig)

## Lane ui-left: a wall piece of mine opens on a plain click like a building does; the ring and Shift-click pick squads.
func scene_test_map_click_wall_beside_a_squad(t) -> void:
	var rig := _rig(t, 1)
	var m = rig[0]
	var s = rig[1]
	var c = s.colony
	var sq: int = _mine(rig)[0]
	c.tech.unlock_all(true)
	var p := AS._spot(c, "campfire")
	t.check(p.x >= 0 and c.walls.place(p.x, p.y, "stone_wall", AD.player_faction(0), 0) == "", "fixture: a stone wall at %s" % p)
	t.check(m.map_view.can_place(), "this zoom opens things")
	var mid := Vector2(p) + Vector2(0.5, 0.5)
	var insp = m.army_overlay.inspector
	_stand(rig, sq, mid)
	_clear(rig)
	_click(rig, _scr(rig, mid).round())
	t.check(insp.is_open() and not m.squad_chips.has_selection(), "a click on the wall opens it, soldiers on it (open %s, %s)" % [insp.is_open(), _state(rig)])
	insp.close()
	_click(rig, _scr(rig, mid).round(), true)
	t.check(m.squad_chips.selected == PackedInt32Array([sq]), "Shift-click picks the squad (%s)" % _state(rig))
	insp.close()
	# selected, the squad beside the wall: one click on the wall opens it and drops the squad
	_stand(rig, sq, mid + Vector2(6, 0))
	m.squad_chips.select_only(sq)
	_click(rig, _scr(rig, mid).round())
	t.check(insp.is_open() and not m.squad_chips.has_selection(), "a squad selected: one click opens the wall (open %s, %s)" % [insp.is_open(), _state(rig)])
	insp.close()
	# the wall under the ring's line: the ring wins
	var r := maxf(7.0, m.map_view.ppt * 1.6)
	_stand(rig, sq, mid + Vector2(r / m.map_view.ppt, 0))
	m.squad_chips.select_only(sq)
	_click(rig, _scr(rig, Vector2(SquadChips.squad_centre(s.army, sq)) / float(Defs.SUB)) - Vector2(r, 0))
	t.check(m.squad_chips.selected == PackedInt32Array([sq]) and not insp.is_open(), "on the ring: the squad stays (open %s, %s)" % [insp.is_open(), _state(rig)])
	_done(rig)
