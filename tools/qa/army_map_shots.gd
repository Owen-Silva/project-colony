extends SceneTree
## Lane army-ui: screenshots of the army UI in the real game (main.tscn, main's own Army screen, squad chips and
## army overlays as game/main.gd wires them). QA world setup like tools/qa/army_screen_shots.gd: stock, extra
## colonists, a finished barracks, 6 militia + 4 archers recruited through the real recruit command, sim stepped.
## Every input goes through main (keys) or the overlay's own input entry (world_input / map_input, which main calls
## first), and every order goes out through main._enqueue_ui_command like a player's.
## Per size (1280x720, 1920x1080):
##   screen_recruit / screen_squads   the Army screen (key 8) with the recruited squads, squad 1 selected
##   world_orders                     world view: squad 1 selected, a move + a Shift-queued move (rings, chips, path)
##   map_orders                       map (key 3, zoomed in, centred on the squad): the same orders
##   map_drag                         map: a right-drag formation line in progress
##   world_place                      world view: the palisade tool mid-drag (green run + cost of each tile)
##   map_place_far                    map: a palisade run across the colony's edge (red tiles + the reason)
## Judge by the "AMAP SHOT" lines (14), "AMAP DONE", no SCRIPT ERROR and no "AMAP OVERLAP" (the chip strip on the
## hero's bars or the map's key card); each SHOT line says where the squad is.
## Run: see tools/qa/cloud_army_map_shots.sh.

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const B = preload("res://sim/army/barracks.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const Chips = preload("res://ui/squad_chips.gd")
const Arms = preload("res://sim/army/arms.gd")
const AD = preload("res://sim/army/army_defs.gd")

var main
var out := "shots"
var _q: Array = []
var _t := 0.0
var _shots := 0
var _sq := -1
var _sent := 0
var _tower := Vector2i(-1, -1)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): _boot()])
	_q.append([0.2, func(): _world()])
	_q.append([1.0, func(): _pick()])
	for sz in SIZES:
		_size(sz)
		var tag := str(sz.y)
		# the Army screen with the recruited squads
		_q.append([0.2, func(): _tap(KEY_8); main.army_screen.show_tab(ArmyScreen.T_RECRUIT)])
		_q.append([0.6, func(): _shot("screen_recruit_%s" % tag)])
		_q.append([0.1, func(): main.army_screen.show_tab(ArmyScreen.T_SQUADS)])
		_q.append([0.6, func(): _shot("screen_squads_%s" % tag)])
		_q.append([0.1, func(): _tap(KEY_ESCAPE)])
		# world view: select squad 1, a move order and a Shift-queued one
		_q.append([0.3, func(): main.squad_chips.set_selection([_sq]); _look()])
		_q.append([0.2, func(): _orders(false)])
		_q.append([0.8, func(): _shot("world_orders_%s" % tag)])
		# the map, zoomed in on the squad
		_q.append([0.1, func(): _tap(KEY_3)])
		_q.append([0.3, func(): main.map_view.set_zoom_index(6); _look()])
		_q.append([0.6, func(): _shot("map_orders_%s" % tag)])
		_q.append([0.1, func(): _drag()])
		_q.append([0.5, func(): _shot("map_drag_%s" % tag)])
		_q.append([0.1, func(): main.army_overlay.escape(); _place_far()])
		_q.append([0.5, func(): _shot("map_place_far_%s" % tag)])
		_q.append([0.1, func(): main.army_overlay.cancel_place(); _tap(KEY_M)])   # M closes the map (on it, 1-9 pick squads)
		# world view: the palisade tool mid-drag
		_q.append([0.2, func(): _look()])
		_q.append([0.3, func(): _place_near()])
		_q.append([0.6, func(): _shot("world_place_%s" % tag)])
		_q.append([0.1, func(): main.army_overlay.cancel_place(); _stop()])
		_q.append([0.3, func(): pass])
		# v0.2.1 (L16): left-click my tower = the wall inspector (Upgrade to Bunker + cost, garrison slots), then the
		# pending state (Cancel), then the landmine tool hovering a tile.
		_q.append([0.1, func(): _inspect(false)])
		_q.append([0.5, func(): _click_tower()])
		_q.append([0.5, func(): _shot("wall_inspector_%s" % tag)])
		_q.append([0.1, func(): _inspect(true)])
		_q.append([0.5, func(): _shot("wall_pending_%s" % tag)])
		_q.append([0.1, func(): _cancel_pending(); main.army_overlay.escape(); _mine_tool()])
		_q.append([0.5, func(): _shot("mine_tool_%s" % tag)])
		_q.append([0.1, func(): main.army_overlay.cancel_place()])
	_q.append([0.3, func(): print("AMAP SHOTS total %d orders sent %d queue %d" % [_shots, _sent, main.sim._queue.size()]); print("AMAP DONE")])

func _size(sz: Vector2i) -> void:
	_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4))])
	_q.append([1.0, func(): print("AMAP window %s (asked %s) ui_scale %s" % [root.get_window().size, sz, load("res://ui/game_theme.gd").ui_scale])])

func _process(d: float) -> bool:
	_t += d
	if _q.is_empty():
		return true
	if _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _boot() -> void:
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	main.army_overlay.command.connect(func(c): _sent += 1; print("AMAP CMD %s" % [c]))
	main.squad_chips.command.connect(func(c): _sent += 1; print("AMAP CMD %s" % [c]))
	print("AMAP boot window %s me %d" % [root.get_window().size, int(main.me)])

func _key(k: Key, pressed: bool) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = k
	e.physical_keycode = k
	e.pressed = pressed
	return e

## A key press + release through main's input like the player's (the test files' _tap).
func _tap(k: Key) -> void:
	var e := _key(k, true)
	main._input(e)
	if not root.is_input_handled():
		main._unhandled_input(e)
	main._unhandled_input(_key(k, false))

func _spot(c, kind: String) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	for off: Vector2i in Colony._rings(20):
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not c.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

func _world() -> void:
	var s = main.sim
	var c = s.players[int(main.me)].colony
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 500)
	c.add_colonists(14)   # QA world: room above the work floor for 10 recruits
	# v0.2.1: archers need a bow + arrows from the armoury; landmines for the mine tool; Fortification for the bunker
	var A = Arms.Arms
	for row in [[A.BOW, 0, 8], [A.ARROWS, 0, 200], [A.LANDMINE, 0, 5]]:
		c.arms.add(int(row[0]), int(row[1]), int(row[2]))
	if c.tech != null:
		c.tech.unlock("fortification")
	var p := _spot(c, B.KIND)
	var bid := 0
	if p.x >= 0:
		bid = c.place(B.KIND, p.x, p.y)
		if bid > 0:
			c.complete(c.building(bid))
	print("AMAP barracks %d at %s home %s" % [bid, p, c.home])
	if bid > 0:
		for cmd in [Commands.recruit(s.tick, bid, "militia", 6), Commands.recruit(s.tick, bid, "archer", 4)]:
			s.enqueue(cmd)
		s.apply_due()
		for i in 40:
			s.step()

## A tower of mine 5+ tiles from the squad (placed once), the camera on it, a left-click opens the inspector.
## pending = the sim takes the bunker order (as the wall_upgrade command would) so the card shows Cancel.
func _inspect(pending: bool) -> void:
	var s = main.sim
	var c = s.players[int(main.me)].colony
	if _tower.x < 0:
		var sc := _centre()
		for off: Vector2i in Colony._rings(12):
			if absi(off.x) + absi(off.y) < 5:
				continue
			var x := posmod(int(sc.x) + off.x, Defs.WORLD_W)
			var y: int = int(sc.y) + off.y
			if s._wall_tile_why(c, x, y) == "" and c.walls.place(x, y, "tower", AD.player_faction(int(main.me)), int(main.me)) == "":
				_tower = Vector2i(x, y)
				break
	if _tower.x < 0:
		print("AMAP inspect: no tower tile")
		return
	# Frame the tower in open ground right of the squads, clear of the HUD strips at 720p and 1080p. A look puts its
	# tile at the viewport centre but the camera moves a frame later, so the offset is worked out from the centre and
	# the px per tile (zoom is unchanged), never from a same-frame screen read. The pending shot keeps this framing.
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	var want := vs * Vector2(0.69, 0.61)
	if not pending:
		var a := _scr(Vector2(_tower) + Vector2(0.5, 0.5))
		var ppt: float = maxf(1.0, _scr(Vector2(_tower) + Vector2(1.5, 0.5)).x - a.x)
		var d := (vs * 0.5 - want) / ppt
		main._army_ui_look(_tower.x + 0.5 + d.x, _tower.y + 0.5 + d.y)
	print("AMAP tower %s on screen %s (wanted %s)" % [_tower, _scr(Vector2(_tower) + Vector2(0.5, 0.5)), want])
	if pending:
		print("AMAP upgrade order '%s'" % c.walls.upgrade_order(c.stock, _tower.x, _tower.y, "bunker", int(main.me)))
		main.army_overlay.inspector._last = ""
		main.army_overlay.inspector._refresh()
		return

func _click_tower() -> void:
	if _tower.x < 0:
		return
	var at := _scr(Vector2(_tower) + Vector2(0.5, 0.5))
	_feed(_mb(MOUSE_BUTTON_LEFT, true, at))
	_feed(_mb(MOUSE_BUTTON_LEFT, false, at))
	var ins = main.army_overlay.inspector
	print("AMAP inspector open %s tile %s up '%s' lines '%s'" % [ins.is_open(), ins.tile, ins.up_button.text, ins.lines.text.replace("\n", " | ")])

func _cancel_pending() -> void:
	var c = main.sim.players[int(main.me)].colony
	if _tower.x >= 0:
		c.walls.upgrade_cancel(c.stock, _tower.x, _tower.y, int(main.me))

## The landmine tool (Defences tab "Landmine") hovering a tile 3 east of the tower.
func _mine_tool() -> void:
	main._army_ui_place("landmine")
	var at := _scr(Vector2(_tower) + Vector2(3.5, 0.5))
	_feed(_mm(at, 0))
	print("AMAP mine tool placing '%s' why '%s' mines %d" % [main.army_overlay.placing(), main.army_overlay._why, main.army_overlay.mines_left()])

func _pick() -> void:
	main.squad_chips.refresh()
	var ids: Array = main.army_screen._my_squads()
	_sq = int(ids[0]) if not ids.is_empty() else -1
	print("AMAP squads %s picked %d chips shown %s" % [ids, _sq, main.squad_chips.root.visible])

func _centre() -> Vector2:
	var cs: Vector2i = Chips.squad_centre(main.sim.army, _sq)
	return Vector2(cs) / float(Defs.SUB)

func _look() -> void:
	var c := _centre()
	main._army_ui_look(c.x, c.y)

func _scr(t: Vector2) -> Vector2:
	return main.army_overlay.to_screen(t.x, t.y)

func _mb(btn: MouseButton, pressed: bool, at: Vector2, shift := false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = pressed
	e.position = at
	e.global_position = at
	e.shift_pressed = shift
	return e

func _mm(at: Vector2, mask: int) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	e.button_mask = mask
	return e

func _feed(e: InputEvent) -> void:
	if main.map_view.visible:
		main.army_overlay.map_input(e)
	else:
		main.army_overlay.world_input(e)

## A right-click move 7 tiles east of the squad, then a Shift-queued one 5 tiles south of that.
func _orders(_map: bool) -> void:
	var c := _centre()
	for step in [[Vector2(7, 0), false], [Vector2(7, 5), true]]:
		var at := _scr(c + step[0])
		_feed(_mb(MOUSE_BUTTON_RIGHT, true, at, step[1]))
		_feed(_mb(MOUSE_BUTTON_RIGHT, false, at, step[1]))
	print("AMAP orders squad %d centre %s at %s" % [_sq, c, _scr(c)])

## A right-drag formation line west of the squad, held (not released) for the shot.
func _drag() -> void:
	var c := _centre()
	var a := _scr(c + Vector2(-6, -4))
	var b := _scr(c + Vector2(-6, 6))
	_feed(_mb(MOUSE_BUTTON_RIGHT, true, a))
	for i in 5:
		_feed(_mm(a.lerp(b, (i + 1) / 5.0), MOUSE_BUTTON_MASK_RIGHT))

## Palisade across the colony's edge on the map: from 6 tiles inside COLONY_RADIUS east of home to 6 outside.
func _place_far() -> void:
	var c = main.sim.players[int(main.me)].colony
	var t0 := Vector2(c.home.x + Defs.COLONY_RADIUS - 6, c.home.y) + Vector2(0.5, 0.5)
	main.map_view.center_on(t0.x + 6.0, t0.y)
	main._army_ui_place("palisade")
	var a := _scr(t0)
	var b := _scr(t0 + Vector2(12, 0))
	_feed(_mm(a, 0))
	_feed(_mb(MOUSE_BUTTON_LEFT, true, a))
	_feed(_mm(b, MOUSE_BUTTON_MASK_LEFT))
	print("AMAP place far %s -> %s why '%s' run %d" % [t0, t0 + Vector2(12, 0), main.army_overlay._why, main.army_overlay._run.size()])

## Palisade mid-drag in the world view, 4 tiles south of the squad, 7 tiles long.
func _place_near() -> void:
	var c := _centre() + Vector2(-3, 4)
	main._army_ui_place("palisade")
	var a := _scr(c)
	var b := _scr(c + Vector2(7, 0))
	_feed(_mm(a, 0))
	_feed(_mb(MOUSE_BUTTON_LEFT, true, a))
	_feed(_mm(b, MOUSE_BUTTON_MASK_LEFT))
	print("AMAP place near %s -> %s why '%s' run %d" % [c, c + Vector2(7, 0), main.army_overlay._why, main.army_overlay._run.size()])

## The next size starts clean: the squad stops (a real Stop order through the chip strip) and the selection drops.
func _stop() -> void:
	main.squad_chips.set_selection([_sq])
	var b = main.squad_chips.find_child("ActStop", true, false)
	if b is Button:
		b.emit_signal("pressed")
	main.squad_chips.clear()

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/amap_%s.png" % [out, name])
	_shots += 1
	var vp := Vector2(root.get_window().size)
	var sp := _scr(_centre()) if _sq >= 0 else Vector2(-1, -1)
	var on := sp.x >= 0 and sp.y >= 0 and sp.x <= vp.x and sp.y <= vp.y
	print("AMAP SHOT %s %dx%d squad at %s %s map %s placing '%s' selected %s" % [name, img.get_width(), img.get_height(),
		sp, "on-screen" if on else "OFFSCREEN", main.map_view.visible, main.army_overlay.placing(), main.squad_chips.selected])
	# The chip strip must not sit on the hero's bars or the map's key card.
	var ch = main.squad_chips
	if ch.root.visible:
		var r: Rect2 = ch._row.get_global_rect()
		var w: float = ch._row.get_combined_minimum_size().x
		var strip := Rect2(r.position.x + (r.size.x - w) * 0.5, r.position.y, w, r.size.y)
		for c in [main.hud_survival.hp_bar, main.hud_colony.pack_box, main.map_view.find_child("MapKeys", true, false)]:
			if c != null and c.is_visible_in_tree() and strip.intersects(c.get_global_rect()):
				print("AMAP OVERLAP %s strip %s on %s %s" % [name, strip, c.name, c.get_global_rect()])
