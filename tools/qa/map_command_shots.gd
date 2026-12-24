extends SceneTree
## v0.2.1 map-command: screenshots of directing the army from the M map in the real game (main.tscn as game/main.gd
## wires it: the army panel ui/army_map_panel.gd, the order tools in ui/map_overlays.gd, main's keys). QA world: stock,
## three squads of mine spawned near home (militia, archers, swordsmen), a road east of home. Every key goes through
## main (_input / _unhandled_input, so the map-command hook in main._screen_key is exercised) and every click through
## the overlay's map_input (which main calls first); every order goes out through the overlay / chip signals like a
## player's and main sends it to the sim.
## Per size (1280x720, 1920x1080):
##   mc_panel       the map with the army panel, all squads selected (Ctrl+A), the Scout tool armed (E) mid-drag
##   mc_scout       squad 1 scouting an unexplored spot: dashed sweep circle, fog revealed around it
##   mc_blockade    squad 2 holding a blockade across the road (the wooden barrier)
##   mc_patrol_set  the Patrol tool (R) with 4 points clicked (route preview, not sent yet)
##   mc_patrol      squad 3 on that patrol route (sent by right-click), selected
## Judge by the "MC SHOT" lines (18), "MC DONE", no SCRIPT ERROR, no "MC OVERLAP" (panel on the map's key card or the
## chip strip), "MC scout explored" growing, "MC blockade manned true", the "MC CMD" lines' ops.
## Run: tools/qa/cloud_map_command.sh.

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const SMALL := [Vector2i(393, 852), Vector2i(320, 568)]     # the Shell tool only (reach-2)
const MID := [Vector2i(1024, 768), Vector2i(1280, 720)]    # ... and the pointer beside the key card (reach-3)
const Defs = preload("res://sim/defs.gd")
const CmdArmy = preload("res://sim/army/commands_army.gd")
const OA = preload("res://sim/army/orders_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Chips = preload("res://ui/squad_chips.gd")
const Industry = preload("res://sim/industry.gd")
const GT = preload("res://ui/game_theme.gd")
const PF = preload("res://ui/theme/pixel_font.gd")

var main
var out := "shots"
var _q: Array = []
var _t := 0.0
var _shots := 0
var _sent := 0
var _sqs: Array = []          # my squads: [scout, blockade, patrol]
var _scout_at := Vector2i(-1, -1)
var _road := Vector2i(-1, -1)  # the road tile the blockade crosses
var _route: Array = []        # patrol points (tiles)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): _boot()])
	_q.append([0.2, func(): _world()])
	_q.append([0.5, func(): _tap(KEY_3); main.map_view.set_zoom_index(5)])   # 3 opens the M map
	_q.append([0.3, func(): _orders()])
	_q.append([0.3, func(): _run_sim()])
	for sz in SIZES:
		_size(sz)
		var tag := str(sz.y)
		# the panel: Ctrl+A selects every squad, E arms Scout, a drag shows the sweep radius
		_q.append([0.2, func(): main.squad_chips.clear(); _look(_home()); _ctrl_a(); _tap(KEY_E); _scout_drag()])
		_q.append([0.6, func(): _shot("mc_panel_%s" % tag)])
		_q.append([0.1, func(): main.army_overlay.escape()])
		# a scout sweeping, fog revealed
		_q.append([0.2, func(): _select(0); main.map_view.set_zoom_index(5); _look(Vector2(_scout_at) + Vector2(0.5, 0.5))])
		_q.append([0.6, func(): _shot("mc_scout_%s" % tag)])
		# the blockade on the road
		_q.append([0.2, func(): _select(1); main.map_view.set_zoom_index(6); _look(Vector2(_road) + Vector2(0.5, 0.5))])
		_q.append([0.6, func(): _shot("mc_blockade_%s" % tag)])
		# the patrol tool with points set, then the sent route
		_q.append([0.2, func(): _select(2); main.map_view.set_zoom_index(6); _look(_centre(2)); _patrol_points()])
		_q.append([0.6, func(): _shot("mc_patrol_set_%s" % tag)])
		_q.append([0.1, func(): _patrol_send()])
		_q.append([0.3, func(): _step(40)])
		_q.append([0.6, func(): _shot("mc_patrol_%s" % tag)])
		_shell_shots(tag)
		_q.append([0.1, func(): main.squad_chips.clear()])
	for sz in SMALL + MID:
		_size(sz)
		_shell_shots("%dx%d" % [sz.x, sz.y])
		_keys_shots("%dx%d" % [sz.x, sz.y])
	_q.append([0.3, func(): print("MC SHOTS total %d orders sent %d" % [_shots, _sent]); print("MC DONE")])

## reach-2: the Shell tool armed with every squad picked (K), then the barrage of the mortar squad on the map.
func _shell_shots(tag: String) -> void:
	_q.append([0.2, func(): _mortar(); main.squad_chips.clear(); main.map_view.set_zoom_index(5); _look(_home()); _ctrl_a(); _tap(KEY_K)])
	_q.append([0.2, func(): main.army_overlay.map_input(_mm(_scr(_home() + Vector2(3, 6)), 0))])
	_q.append([0.6, func(): _shot("mc_shell_set_%s" % tag)])
	_q.append([0.2, func(): var a := _scr(_home() + Vector2(3, 6)); _click_drag(a, a, false)])
	_q.append([0.3, func(): _step(20); _select(3)])
	_q.append([0.6, func(): _shot("mc_shell_%s" % tag)])

## reach-3: the pointer beside the key card with a tool armed; in a narrow window the "Keys" button pressed open too.
func _keys_shots(tag: String) -> void:
	_q.append([0.2, func(): _ctrl_a(); _tap(KEY_K)])
	_q.append([0.2, func(): main.army_overlay.map_input(_mm(_by_keys(), 0))])
	_q.append([0.6, func(): _shot("mc_keys_hint_%s" % tag)])
	_q.append([0.1, func(): main.army_overlay.escape()])
	_q.append([0.2, func(): _fold(true)])
	_q.append([0.6, func(): _shot("mc_keys_open_%s" % tag)])
	_q.append([0.1, func(): _fold(false)])

func _by_keys() -> Vector2:
	var c = main.map_view.find_child("MapKeys", true, false)
	return c.get_global_rect().position + Vector2(-30, 24) if c is Control and c.is_visible_in_tree() else Vector2(root.get_window().size) * 0.6

func _fold(open: bool) -> void:
	var b = main.map_view.find_child("MapKeysBtn", true, false)
	if b is Button and b.is_visible_in_tree():
		b.button_pressed = open

## A mortar squad of mine beside home, once (it is squad 3 of _sqs).
func _mortar() -> void:
	if _sqs.size() != 3:
		return
	var s = main.sim
	var h: Vector2i = s.players[int(main.me)].colony.home
	s.enqueue(CmdArmy.army_spawn(s.tick, "mortar", AD.player_faction(int(main.me)), posmod(h.x + 3, Defs.WORLD_W), h.y - 4, 2))
	s.apply_due()
	_step(5)
	main.squad_chips.refresh()
	var mine := PackedInt32Array()
	main.squad_chips._mine(s.army, mine)
	for sq in mine:
		if not _sqs.has(sq):
			_sqs.append(sq)
	print("MC mortar squads %s" % [_sqs])

func _size(sz: Vector2i) -> void:
	_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4))])
	_q.append([1.0, func(): print("MC window %s (asked %s) ui_scale %s" % [root.get_window().size, sz, load("res://ui/game_theme.gd").ui_scale])])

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
	main.army_overlay.command.connect(func(c): _sent += 1; print("MC CMD %s" % [c]))
	main.squad_chips.command.connect(func(c): _sent += 1; print("MC CMD %s" % [c]))
	print("MC boot window %s me %d" % [root.get_window().size, int(main.me)])

func _home() -> Vector2:
	var c = main.sim.players[int(main.me)].colony
	return Vector2(c.home) + Vector2(0.5, 0.5)

## QA world: stock, a road 10 tiles south-east of home, three squads of mine spawned beside home.
func _world() -> void:
	var s = main.sim
	var me := int(main.me)
	var c = s.players[me].colony
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 500)
	# the road: along x, 18 tiles, the first passable row 8..14 south of home
	for dy in range(8, 15):
		var y: int = c.home.y + dy
		var x0: int = c.home.x + 6
		var ok := true
		for dx in 18:
			if not Industry.road_ground(c.world, posmod(x0 + dx, Defs.WORLD_W), y):
				ok = false
				break
		if not ok:
			continue
		var why: String = Industry.road(c, posmod(x0, Defs.WORLD_W), y, posmod(x0 + 17, Defs.WORLD_W), y)
		if why != "" or not c.is_road(posmod(x0 + 9, Defs.WORLD_W), y):
			for dx in 18:
				c.roads[Defs.tkey(posmod(x0 + dx, Defs.WORLD_W), y)] = 1
		_road = Vector2i(posmod(x0 + 9, Defs.WORLD_W), y)
		print("MC road y %d x %d..%d why '%s' road at %s %s" % [y, x0, x0 + 17, why, _road, c.is_road(_road.x, _road.y)])
		break
	if _road.x < 0:
		print("MC road: no clear row south of home")
		_road = Vector2i(posmod(c.home.x + 15, Defs.WORLD_W), c.home.y + 10)
	var fac := AD.player_faction(me)
	var spawns := [["militia", 5, -4, -6], ["archer", 4, 2, -6], ["swordsman", 4, -4, 4]]
	for row in spawns:
		s.enqueue(CmdArmy.army_spawn(s.tick, String(row[0]), fac, posmod(c.home.x + int(row[2]), Defs.WORLD_W),
			c.home.y + int(row[3]), int(row[1])))
	s.apply_due()
	for i in 5:
		s.step()
	main.squad_chips.refresh()
	var mine := PackedInt32Array()
	main.squad_chips._mine(s.army, mine)
	_sqs = Array(mine)
	print("MC squads %s home %s" % [_sqs, c.home])

## Real orders through the tools: squad 1 scouts an unexplored spot (radius 9 by a drag), squad 2 blockades the road
## (a drag across it). Both by keys + clicks on the map.
func _orders() -> void:
	if _sqs.size() < 3:
		print("MC orders: only %d squads" % _sqs.size())
		return
	var s = main.sim
	var ex = s.players[int(main.me)].explore
	var h := _home()
	for r in range(26, 60, 2):
		for k in 16:
			var a := TAU * k / 16.0
			var tx := posmod(int(h.x + cos(a) * r), Defs.WORLD_W)
			var ty := int(h.y + sin(a) * r)
			if ty < 4 or ty >= Defs.WORLD_H - 4 or ex.is_explored(tx, ty) or not s.players[int(main.me)].colony.world.passable(tx, ty):
				continue
			_scout_at = Vector2i(tx, ty)
			break
		if _scout_at.x >= 0:
			break
	if _scout_at.x < 0:
		_scout_at = Vector2i(posmod(int(h.x) + 30, Defs.WORLD_W), int(h.y))
	print("MC scout target %s explored %s" % [_scout_at, ex.is_explored(_scout_at.x, _scout_at.y)])
	main.map_view.set_zoom_index(3)
	# scout: select squad 1 (panel row click), E, drag 9 tiles from the spot
	_select(0)
	_look(Vector2(_scout_at) + Vector2(0.5, 0.5))
	_tap(KEY_E)
	var a := _scr(Vector2(_scout_at) + Vector2(0.5, 0.5))
	var b := _scr(Vector2(_scout_at) + Vector2(9.5, 0.5))
	_click_drag(a, b, false)
	# blockade: squad 2, B, drag a 7-tile line across the road
	_select(1)
	_look(Vector2(_road) + Vector2(0.5, 0.5))
	_tap(KEY_B)
	_click_drag(_scr(Vector2(_road) + Vector2(0.5, -2.5)), _scr(Vector2(_road) + Vector2(0.5, 4.5)), false)
	main.squad_chips.clear()

## Let the sim run until the scout is sweeping its spot and the blockade is manned (bounded).
func _run_sim() -> void:
	var s = main.sim
	var n := 0
	while n < 3000:
		_step(50)
		n += 50
		if _sqs.size() < 3:
			break
		var near := Vector2(_centre(0)).distance_to(Vector2(_scout_at) + Vector2(0.5, 0.5)) < 6.0
		var manned: bool = s.army.orders.blockade_manned(s.army, int(_sqs[1]))
		if near and manned and n >= 300:
			break
	_report(n)

func _report(n: int) -> void:
	var s = main.sim
	var ex = s.players[int(main.me)].explore
	var cnt := 0
	for dy in range(-12, 13):
		for dx in range(-12, 13):
			if ex.is_explored(posmod(_scout_at.x + dx, Defs.WORLD_W), _scout_at.y + dy):
				cnt += 1
	var heads := []
	for sq in _sqs:
		heads.append([sq, _order_name(int(sq))])
	print("MC sim stepped %d: scout centre %s target %s, scout explored %d/625 around it, blockade manned %s, orders %s" % [n,
		_centre(0), _scout_at, cnt, s.army.orders.blockade_manned(s.army, int(_sqs[1])) if _sqs.size() > 1 else false, heads])

func _order_name(sq: int) -> String:
	return preload("res://ui/army_map_panel.gd").order_name(main.sim.army, sq)

func _step(n: int) -> void:
	for i in n:
		main.sim.step()

## Patrol: squad 3 selected, R, 4 clicks around it (the route preview stays up for the shot).
func _patrol_points() -> void:
	if _sqs.size() < 3:
		return
	_tap(KEY_R)
	var c := _centre(2)
	_route = [c + Vector2(-8, -6), c + Vector2(8, -6), c + Vector2(8, 6), c + Vector2(-8, 6)]
	for p in _route:
		var at := _scr(p)
		main.army_overlay.map_input(_mb(MOUSE_BUTTON_LEFT, true, at))
		main.army_overlay.map_input(_mb(MOUSE_BUTTON_LEFT, false, at))
	main.army_overlay.map_input(_mm(_scr(_route[0]) + Vector2(6, 6), 0))
	print("MC patrol tool '%s' points %d" % [main.army_overlay.active_tool(), main.army_overlay._pts.size()])

func _patrol_send() -> void:
	var at := _scr(_centre(2))
	main.army_overlay.map_input(_mb(MOUSE_BUTTON_RIGHT, true, at))
	main.army_overlay.map_input(_mb(MOUSE_BUTTON_RIGHT, false, at))
	print("MC patrol sent, tool '%s' order '%s'" % [main.army_overlay.active_tool(), _order_name(int(_sqs[2])) if _sqs.size() > 2 else ""])

## Ctrl+A through main like the player's key.
func _ctrl_a() -> void:
	var e := _key(KEY_A, true)
	e.ctrl_pressed = true
	main._input(e)
	main._unhandled_input(e)   # (not gated on root.is_input_handled(): a synthetic call never resets that flag)
	_release(KEY_A)
	print("MC ctrl+a selected %s" % [main.squad_chips.selected])

## A scout drag in progress (held) 6 tiles from the home spot, for the panel shot.
func _scout_drag() -> void:
	var a := _scr(_home() + Vector2(10, -4))
	main.army_overlay.map_input(_mb(MOUSE_BUTTON_LEFT, true, a))
	main.army_overlay.map_input(_mm(_scr(_home() + Vector2(16, -4)), MOUSE_BUTTON_MASK_LEFT))

## Select squad i by clicking its row on the army panel (the panel's own click entry, as its _gui_input does).
func _select(i: int) -> void:
	main.squad_chips.clear()
	if i >= _sqs.size():
		return
	var P = main.army_overlay.panel
	P.refresh()
	for r in P.rows.size():
		if int(P.rows[r][0]) == int(_sqs[i]):
			P.click("row:%d" % r, false)
	print("MC select %d -> %s" % [i, main.squad_chips.selected])

func _click_drag(a: Vector2, b: Vector2, shift: bool) -> void:
	main.army_overlay.map_input(_mb(MOUSE_BUTTON_LEFT, true, a, shift))
	for k in 4:
		main.army_overlay.map_input(_mm(a.lerp(b, (k + 1) / 4.0), MOUSE_BUTTON_MASK_LEFT))
	main.army_overlay.map_input(_mb(MOUSE_BUTTON_LEFT, false, b, shift))

func _key(k: Key, pressed: bool) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = k
	e.physical_keycode = k
	e.pressed = pressed
	return e

func _tap(k: Key) -> void:
	var e := _key(k, true)
	main._input(e)
	main._unhandled_input(e)   # (not gated on root.is_input_handled(): a synthetic call never resets that flag)
	_release(k)

## The key-up through main._input too: main tracks held keys there (_held), and a held A or D pans the map
## every frame (run 4's shots drifted west off the island after Ctrl+A).
func _release(k: Key) -> void:
	var u := _key(k, false)
	main._input(u)
	main._unhandled_input(u)

func _centre(i: int) -> Vector2:
	if i >= _sqs.size():
		return _home()
	var cs: Vector2i = Chips.squad_centre(main.sim.army, int(_sqs[i]))
	return Vector2(cs) / float(Defs.SUB)

func _look(t: Vector2) -> void:
	main._army_ui_look(t.x, t.y)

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

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/%s.png" % [out, name])
	_shots += 1
	var P = main.army_overlay.panel
	var pr: Rect2 = P.get_global_rect() if P != null else Rect2()
	print("MC SHOT %s %dx%d map %s panel %s rect %s rows %d tool '%s' selected %s orders %s" % [name, img.get_width(),
		img.get_height(), main.map_view.visible, P.visible if P != null else false, pr, P.rows.size() if P != null else 0,
		main.army_overlay.active_tool(), main.squad_chips.selected, _sqs.map(func(sq): return _order_name(int(sq)))])
	_check_banner_and_hint(name)
	if P == null or not P.visible:
		return
	var vp := Vector2(root.get_window().size)
	if pr.end.x > vp.x + 0.5 or pr.end.y > vp.y + 0.5 or pr.position.x < 0 or pr.position.y < 0:
		print("MC OVERLAP %s panel off the window %s" % [name, pr])
	var keys = main.map_view.find_child("MapKeys", true, false)
	if keys is Control and keys.is_visible_in_tree() and pr.intersects(keys.get_global_rect()):
		print("MC OVERLAP %s panel on the map key card %s" % [name, keys.get_global_rect()])
	var ch = main.squad_chips
	if ch.root.visible and pr.intersects(ch._row.get_global_rect()):
		print("MC OVERLAP %s panel on the chip strip %s" % [name, ch._row.get_global_rect()])

## v0.2.1 polish: on the map the STORAGE FULL banner is a strip that keeps off the map's centre, the ARMY panel and the
## waypoint list; the cursor label's spot (map_overlays.label_clear_of) is off every waypoint name.
func _check_banner_and_hint(name: String) -> void:
	if not main.map_view.visible:
		return
	var hint: Rect2 = main.army_overlay.hint_rect if main.army_overlay.get("hint_rect") != null and main.army_overlay._tool != "" else Rect2()
	print("MC HINT %s %s" % [name, hint])
	var goods: Rect2 = main.hud_colony.top_rect()
	var keys = main.map_view.find_child("MapKeys", true, false)
	var pr: Rect2 = main.army_overlay.panel.get_global_rect() if main.army_overlay.panel.is_visible_in_tree() else Rect2()
	if keys is Control and keys.is_visible_in_tree() and hint.intersects(keys.get_global_rect()):
		print("MC OVERLAP %s hint on the map key card" % name)
	if pr.intersects(goods) or hint.intersects(goods):
		print("MC OVERLAP %s goods bar %s on panel or hint" % [name, goods])
	var br: Rect2 = main.hud_survival.banner_rect() if main.hud_survival != null else Rect2()
	print("MC BANNER %s %s" % [name, br])
	if br.has_area():
		var vp := Vector2(root.get_window().size)
		if br.grow(-1.0).has_point(vp * 0.5):
			print("MC OVERLAP %s storage banner on the map centre %s" % [name, br])
		for n in [main.army_overlay.panel, main.map_view.find_child("WaypointPanel", true, false)]:
			if n is Control and n.is_visible_in_tree() and br.grow(-1.0).intersects(n.get_global_rect()):
				print("MC OVERLAP %s storage banner on %s %s" % [name, n.name, n.get_global_rect()])
	# The goal strip / "Goals" button keeps off the map cards and the squad chips (ui/goal_cards.gd map_rects).
	var al = main.get_node_or_null("Alerts")
	var g = al.goal_ui if al != null else null
	if g != null and (g.col.is_visible_in_tree() or g.wait_btn.is_visible_in_tree()):
		print("MC GOALS %s %s %s" % [name, g.shown, g.placed])
		for r: Rect2 in g.map_rects():
			if g.placed.grow(-1.0).intersects(r):
				print("MC OVERLAP %s goal %s on a map card %s" % [name, g.shown, r])
	var ov = main.army_overlay
	if ov.active_tool() == "" or ov._font == null or not main.map_view.has_method("wp_label_boxes"):
		return
	var k := float(GT.ui_scale)
	var fs: int = PF.size_for(GT.ui_scale)
	var font: Font = ov._font
	var at: Vector2 = ov._mouse + Vector2(10.0, 18.0) * k
	at = ov._off_wp_labels(at, 400.0 * k, fs, k)
	var blk := Rect2(at.x, at.y - font.get_ascent(fs), 400.0 * k, 2.0 * fs + 2.0 * k)
	var off: Vector2 = main.map_view.overlay_origin()
	for b: Rect2 in main.map_view.wp_label_boxes():
		if Rect2(b.position + off, b.size).intersects(blk):
			print("MC OVERLAP %s cursor label on a waypoint name %s" % [name, b])
