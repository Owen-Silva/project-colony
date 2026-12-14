extends SceneTree
## Lane v021-nostore: the "no storage" softlock from v0.2.1, driven through the REAL controls. The colony's Storage is
## destroyed (script: as a fire or siege does) with the crate full and 0 logs; then, by real key presses and clicks:
## Build mode (its slot key), the Storage row (short: dimmed, tooltip "the site waits for its materials"), a map
## click places the site with 0 logs, a click on the site opens its panel ("Materials: n/40 logs", read against the
## sim), the game runs, the woodcutter's logs go straight to the site, it is built, and logs then reach stock.
## Shots: before, dock, placed, hauling, built. Test only.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/nostore_qa.gd --no-title -- --out=shots
## Cloud: tools/qa/cloud_nostore.sh (xvfb so the real UI draws).
## Output: "NOSTORE PASS|FAIL | <step> | <what> | <got> | <shot>" lines, then
##   "NOSTORE SUMMARY pass=.. fail=.. errors=.. shots=..". Exit code 0 when fail == 0 and errors == 0.

const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const Hauling = preload("res://sim/hauling.gd")
const R = Defs.Res
const T = Defs.Terrain

const CHUNK := 600
const SETTLE_S := 0.6
const BUILD_MAX := 20000
## 30 trees (rows -3..-1 and 1..3, x 6..10): a 12-tree grove ran dry before the 40-log site was built once (1920x1080
## run 49205721407) and the woodcutter waited a full day (STUMP_REGROW_TICKS) for regrowth.
const GROVE := [Vector2i(6, -3), Vector2i(7, -3), Vector2i(8, -3), Vector2i(9, -3), Vector2i(10, -3),
	Vector2i(6, -2), Vector2i(7, -2), Vector2i(8, -2), Vector2i(9, -2), Vector2i(10, -2),
	Vector2i(6, -1), Vector2i(7, -1), Vector2i(8, -1), Vector2i(9, -1), Vector2i(10, -1),
	Vector2i(6, 1), Vector2i(7, 1), Vector2i(8, 1), Vector2i(9, 1), Vector2i(10, 1),
	Vector2i(6, 2), Vector2i(7, 2), Vector2i(8, 2), Vector2i(9, 2), Vector2i(10, 2),
	Vector2i(6, 3), Vector2i(7, 3), Vector2i(8, 3), Vector2i(9, 3), Vector2i(10, 3)]
const WC_SPOTS := [Vector2i(11, -1), Vector2i(11, 0), Vector2i(12, -1), Vector2i(11, 3), Vector2i(5, 3)]
const OLD_SPOTS := [Vector2i(-4, -5), Vector2i(-4, 3), Vector2i(2, 4)]
const SHORT_TIP := "Not enough in stock yet: the site waits for its materials"

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("NOSTORE error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var c
var out := "shots"
var tag := ""
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0
var last_shot := ""

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		if a.begins_with("--tag="):
			tag = a.substr(6) + "_"
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

# --- Plumbing -----------------------------------------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(SETTLE_S).timeout
	await _frames(2)

## Runs the sim n ticks in chunks (paused between, so nothing else steps it); f, when given, stops it early.
func ff(n: int, f = null) -> int:
	var until: int = int(s.tick) + n
	var start: int = int(s.tick)
	while int(s.tick) < until:
		s.paused = false
		var k := 0
		while k < CHUNK and int(s.tick) < until:
			s.step()
			k += 1
			if f != null and f.call():
				until = int(s.tick)
		s.paused = true
		await process_frame
	await settle()
	return int(s.tick) - start

func check(ok: bool, step: String, what: String, got: String) -> bool:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("NOSTORE %s | %s | %s | %s | %s" % ["PASS" if ok else "FAIL", step, what, got.replace("\n", " / "), last_shot])
	return ok

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("nostore_%s%02d_%s.png" % [tag, nshot, name])
	img.save_png(p)
	last_shot = p.get_file()
	print("NOSTORE SHOT %s %s" % [p, img.get_size()])

func key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = k
		e.keycode = k
		e.pressed = down
		Input.parse_input_event(e)
		await process_frame
	await _frames(2)

func _mm(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	Input.parse_input_event(e)
	await _frames(2)

## A real click (motion, press, release) at a screen point. Returns the control the pointer was over ("" = the map).
func click(at: Vector2, btn: MouseButton = MOUSE_BUTTON_LEFT) -> String:
	main.mouse_override = at
	await _mm(at)
	var hov: Control = root.gui_get_hovered_control()
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = btn
		e.pressed = down
		e.position = at
		e.global_position = at
		if down:
			e.button_mask = MOUSE_BUTTON_MASK_LEFT if btn == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		Input.parse_input_event(e)
		await _frames(2)
	return "" if hov == null else String(hov.name)

func srect(ctl: Control) -> Rect2:
	var xf: Transform2D = ctl.get_global_transform_with_canvas()
	return Rect2(xf.origin, ctl.size * xf.get_scale())

func fnd(scope: Node, nm: String) -> Node:
	return scope.find_child(nm, true, false) if scope != null else null

func _slot_key(id: String) -> Key:
	return (KEY_1 + int(main.menus.slot_of(id))) as Key

## Every visible Label / RichTextLabel text under a node, joined with " / ".
func texts(scope: Node) -> String:
	var got: Array = []
	var stack: Array = [scope]
	while not stack.is_empty():
		var n = stack.pop_back()
		if n is CanvasItem and not (n as CanvasItem).is_visible_in_tree():
			continue
		if (n is Label or n is RichTextLabel) and String(n.text).strip_edges() != "":
			got.append(String(n.text).replace("\n", " "))
		for ch in n.get_children():
			stack.push_front(ch)
	return " / ".join(got)

## A building origin near `around` that main.my_placement_error accepts, whose centre is on screen over no UI.
func spot(kind: String, around: Vector2i) -> Array:
	var sz: Vector2i = Defs.bdef(kind).size
	var half := Vector2i((sz.x - 1) / 2, (sz.y - 1) / 2)
	var vr: Rect2 = root.get_visible_rect().grow(-70)
	var dock_r := Rect2()
	if main.build_mode != null and main.build_mode.active and main.build_mode.dock != null and main.build_mode.dock.visible:
		dock_r = main.build_mode.dock.get_global_rect().grow(16)
	var tries := 0
	for off: Vector2i in Colony._rings(10):
		var o := Vector2i(posmod(around.x + off.x, Defs.WORLD_W), around.y + off.y)
		if main.my_placement_error(kind, o.x, o.y) != "":
			continue
		var ctr := Vector2i(posmod(o.x + half.x, Defs.WORLD_W), o.y + half.y)
		var sp: Vector2 = main.tile_to_screen(ctr) + Vector2(2, 2)
		if not vr.has_point(sp) or (dock_r.size.x > 0 and dock_r.has_point(sp)):
			continue
		await _mm(sp)
		tries += 1
		if root.gui_get_hovered_control() == null:
			return [o, sp]
		if tries > 30:
			break
	return []

func _at(dx: int, dy: int) -> Vector2i:
	return Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)

func _ground_logs() -> int:
	var n := 0
	var g = c.ground
	for ck in g.chunks:
		for tk in g.chunks[ck]:
			var p = g.chunks[ck][tk]
			if Hauling.res_of(int(p[Hauling.K])) == R.LOGS:
				n += int(p[Hauling.N])
	return n

func _site():
	for b in c.buildings:
		if b.kind == "storage" and not b.done:
			return b
	return null

func _storages(done: bool) -> int:
	var n := 0
	for b in c.buildings:
		if b.kind == "storage" and bool(b.done) == done:
			n += 1
	return n

## Grass round the crate, a grove east of it and a staffed woodcutter; a finished Storage then destroyed with the
## crate full of stone and 0 logs in stock (the friend's game).
func _world() -> void:
	for dy in range(-7, 8):
		for dx in range(-5, 15):
			var p := _at(dx, dy)
			if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
				s.world.set_tile(p.x, p.y, T.GRASS)
	for off in GROVE:
		var p := _at(off.x, off.y)
		if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
			s.world.set_tile(p.x, p.y, T.FOREST)
	for off in WC_SPOTS:
		var p := _at(off.x, off.y)
		if s.placement_error("woodcutter", p.x, p.y) == "":
			var wc: int = c.place("woodcutter", p.x, p.y)
			c.debug_complete(wc)
			s.enqueue(Commands.set_workers(s.tick, wc, 1))
			break
	for off in OLD_SPOTS:
		var p := _at(off.x, off.y)
		if s.placement_error("storage", p.x, p.y) == "":
			var st: int = c.place("storage", p.x, p.y)
			c.debug_complete(st)
			s.step()
			c._release_all_for(st)
			c._remove_building(c.building(st))
			s.step()
			c.stock[R.LOGS] = 0            # since then the crate filled up and every log went on building
			c.stock[R.STONE] += maxi(0, c.room_for(R.LOGS))
			break

# --- Run --------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(60)
	s = main.sim
	c = s.players[int(main.me)].colony
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	if main.hud_survival != null and main.hud_survival.has_method("close_help"):
		main.hud_survival.close_help()
	s.paused = true
	main.mouse_override = Vector2(640, 360)
	await settle()
	_world()
	await ff(60)
	print("NOSTORE boot window %s me %d tick %d home %s" % [root.get_window().size, int(main.me), s.tick, c.home])
	var st := "setup"
	check(_storages(true) == 0 and _storages(false) == 0, st, "no Storage, no site", "done %d sites %d" % [_storages(true), _storages(false)])
	check(c.room_for(R.LOGS) <= 0 and c.stock[R.LOGS] == 0, st, "storage full, 0 logs",
		"room %d logs %d cap %d stock %d" % [c.room_for(R.LOGS), c.stock[R.LOGS], c.capacity(), c.stock_total()])
	await shot("before")

	# Build mode, the Storage row: short (0 of 40 logs) but pickable.
	st = "dock storage"
	await key(_slot_key("build"))
	await settle()
	var bm = main.build_mode
	if not check(bm != null and bm.active and bm.dock.visible, st, "the Build key opens Build mode with the dock",
			"active=%s" % (bm.active if bm != null else false)):
		_finish()
		return
	var dock: Control = bm.dock
	var row: Control = fnd(dock, "Row_storage")
	if not check(row != null, st, "the dock lists Storage", "row=%s" % row):
		_finish()
		return
	var sc = fnd(dock, "DockScroll")
	if sc is ScrollContainer:
		sc.ensure_control_visible(row)
	await settle()
	var tip := String(row.tooltip_text)
	check(dock.is_short("storage") and tip.contains(SHORT_TIP), st, "the row is short and its tooltip says the site waits",
		"short=%s tip='%s'" % [dock.is_short("storage"), tip])
	await shot("dock")
	var over := await click(srect(row).get_center())
	await settle()
	check(main.build_kind == "storage", st, "a click on the short row picks up Storage", "hand='%s' (pointer over '%s')" % [main.build_kind, over])

	st = "place site"
	var sp := await spot("storage", _at(-3, 3))
	if not check(not sp.is_empty(), st, "a free Storage spot on screen", str(sp)):
		_finish()
		return
	over = await click(sp[1])
	await ff(4)
	var site = _site()
	check(site != null and int(site.delivered[R.LOGS]) == 0 and c.stock[R.LOGS] == 0, st, "a map click places a Storage site with 0 logs (sim)",
		"site %s at %s (pointer over '%s')" % [site.id if site != null else "none", sp[0], over])
	if site == null:
		_finish()
		return
	for i in 2:                            # Esc drops the hand, then leaves Build mode (never a third: the pause menu)
		if main.build_kind != "" or bm.active:
			await key(KEY_ESCAPE)
			await settle()
	check(main.build_kind == "" and not bm.active, st, "Esc drops the hand and leaves Build mode", "hand='%s' active=%s" % [main.build_kind, bm.active])
	await _panel_check(st, site)
	await shot("placed")

	# Run: logs cut by the woodcutter go straight to the site (stock stays 0), then it is built.
	st = "hauling"
	var cost: int = int(Defs.bdef("storage").cost[R.LOGS])
	var ran := await ff(BUILD_MAX, func(): return _trace(site) or int(site.delivered[R.LOGS]) >= cost / 2 or bool(site.done))
	check(int(site.delivered[R.LOGS]) > 0 and c.stock[R.LOGS] == 0, st, "logs reach the site, not stock",
		"delivered %d/%d after %d ticks, stock logs %d, ground logs %d" % [int(site.delivered[R.LOGS]), cost, ran, c.stock[R.LOGS], _ground_logs()])
	await _panel_check(st, site)
	await shot("hauling")

	st = "built"
	var sid := int(site.id)
	ran = await ff(BUILD_MAX, func(): return _trace(site) or bool(site.done))
	check(bool(site.done) and _storages(true) == 1, st, "the Storage is built",
		"done=%s delivered %d/%d progress %d after %d more ticks" % [site.done, int(site.delivered[R.LOGS]), cost, int(site.progress), ran])
	await _panel_check(st, c.building(sid))
	await shot("built")

	st = "after"
	ran = await ff(BUILD_MAX, func(): return c.stock[R.LOGS] >= 6)
	check(c.stock[R.LOGS] >= 6, st, "logs reach stock again", "stock logs %d after %d ticks, room %d" % [c.stock[R.LOGS], ran, c.room_for(R.LOGS)])
	await shot("after")
	_finish()

## Right-clicks the building on the map (within reach of the hero, as a player does), then reads what opens
## against the sim: a site's panel "Materials: n/40 logs"; a built Storage opens the storage screen, whose
## header "Storage  a/b" must match the colony's stock and capacity.
func _panel_check(st: String, b) -> void:
	if b == null:
		check(false, st, "panel", "no building")
		return
	main.deselect()
	var at: Vector2 = main.tile_to_screen(Vector2i(int(b.x), int(b.y))) + Vector2(4, 4)
	var over := await click(at, MOUSE_BUTTON_RIGHT)
	await settle()
	if not b.done:
		var panel = main.hud_colony.panel if main.hud_colony != null else null
		var txt := texts(panel) if panel != null else ""
		var want := "Materials: %d/%d logs" % [int(b.delivered[R.LOGS]), int(Defs.bdef("storage").cost[R.LOGS])]
		check(main.selected_id == int(b.id) and txt.contains(want), st, "a right click on the site opens its panel: '%s'" % want,
			"selected %d (pointer over '%s') panel: %s" % [main.selected_id, over, txt.substr(0, 300)])
		return
	var ss = main.storage_screen
	var head := String(ss.store_head.text) if ss != null and ss.store_head != null else ""
	var want2 := "Storage  %d/%d" % [int(c.stock_total()), int(c.capacity())]
	check(ss != null and ss.is_open() and head == want2, st, "a right click on the built Storage opens storage: '%s'" % want2,
		"open=%s (pointer over '%s') header '%s'" % [ss != null and ss.is_open(), over, head])
	if ss != null and ss.is_open():
		await shot("storage_screen")
		ss.close()
		await settle()

## Every 1500 ticks: what the site is waiting on (never stops the run).
func _trace(site) -> bool:
	if int(s.tick) % 1500 != 0:
		return false
	var trees := 0
	var stumps := 0
	for off in GROVE:
		var p := _at(off.x, off.y)
		var t := int(s.world.tile(p.x, p.y))
		trees += 1 if t == T.FOREST else 0
		stumps += 1 if t == T.STUMP else 0
	print("NOSTORE TRACE tick %d night=%s site %d/%d incoming %d ground logs %d stock logs %d room %d trees %d stumps %d" % [
		int(s.tick), s.is_night(), int(site.delivered[R.LOGS]), int(Defs.bdef("storage").cost[R.LOGS]),
		int(site.incoming[R.LOGS]), _ground_logs(), c.stock[R.LOGS], c.room_for(R.LOGS), trees, stumps])
	return false

func _finish() -> void:
	print("NOSTORE SUMMARY pass=%d fail=%d errors=%d shots=%d" % [npass, nfail, errs.count, nshot])
	quit(0 if nfail == 0 and errs.count == 0 else 1)
