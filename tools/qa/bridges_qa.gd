extends SceneTree
## Lane v022-bridges: bridges driven through the REAL build menu in the running game (main.tscn).
## The player's path: Build mode (the dock), a real click on the "Wooden footbridge" row, a real mouse drag from one
## bank to the other (press, motion, release pushed into the viewport), the building panel's real "Upgrade to ..."
## button. Nothing here sends a bridge command itself; sites are finished with colony.debug_complete (no builders wait).
##
## One seeded world, painted east of my home: grass dx 4..44, dy -14..14; a 4-wide river dx 22..25 for dy -14..2 and
## a 16-wide lake dx 16..31 for dy 3..14.
##   pick      the dock lists the bridge row; a click holds it (the army overlay places "bridge_wood").
##   valid     drag dx 19 -> 28 on dy -4: label "Wooden footbridge, 4 tiles: <price>" = Bridges.error "" + the per-tile
##             price x 4; shot; release -> one bridge site of 4 tiles.
##   invalid   drag dx 14 -> 33 on dy 8 (16 of water): label ends " - " + Bridges.error(...) (too long); shot; release
##             -> nothing sent.
##   kinds     the wood site finished (shot), the panel's Upgrade button text = ColonyHud.upgrade_text and a real
##             click starts the stone upgrade (the site keeps "was"), finished (shot), again to steel (shot).
##   cross     colonists and the hero on the deck (shot).
##   damaged   siege damage half its hp (shot).  broken: a stone bridge across the lake removed (ruin shot).
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/bridges_qa.gd --no-title -- --out=shots --tag=1280x720
## Output: "BRIDGEQA PASS/FAIL/INFO/SHOT", then "BRIDGEQA SUMMARY pass=N fail=M shots=K res=<tag>". Exit 0 when fail == 0.

const Defs = preload("res://sim/defs.gd")
const SimS = preload("res://sim/sim.gd")
const Bridges = preload("res://sim/bridges.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const Contract = preload("res://ui/contract.gd")

const SEED := 6262
const SETTLE_S := 0.4
const W := Defs.Terrain.WATER
const G := Defs.Terrain.GRASS

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("BRIDGEQA error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var c
var ov
var out := "shots"
var tag := "x"
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0
var h0 := Vector2i.ZERO

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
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

func run_ticks(n: int) -> void:
	s.paused = false
	for i in n:
		s.step()
	s.paused = true

func ok(name: String, cond: bool, why := "") -> bool:
	if cond:
		npass += 1
		print("BRIDGEQA PASS %s" % name)
	else:
		nfail += 1
		print("BRIDGEQA FAIL %s %s" % [name, why])
	return cond

func info(t: String) -> void:
	print("BRIDGEQA INFO " + t)

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("bridges_%s_%s.png" % [name, tag])
	img.save_png(p)
	nshot += 1
	print("BRIDGEQA SHOT %s %s" % [p, img.get_size()])

func press(b) -> String:
	if b == null:
		return "missing"
	if not b.is_visible_in_tree():
		return "hidden"
	if b.disabled:
		return "disabled"
	b.pressed.emit()
	return ""

func _mouse_move(at: Vector2, held: bool) -> void:
	main.mouse_override = at
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	mv.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(mv, true)
	await process_frame

func _mouse_button(at: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = at
	e.global_position = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	root.push_input(e, true)
	await process_frame

## A real mouse-wheel notch down at `at` (the dock list scrolls like a player's wheel does).
func _wheel_down(at: Vector2) -> void:
	main.mouse_override = at
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_WHEEL_DOWN
		e.pressed = down
		e.factor = 1.0
		e.position = at
		e.global_position = at
		root.push_input(e, true)
	await process_frame

## True when the whole of `cn` sits inside the dock's scroll window (a click there lands on it, not the clip).
func _in_scroll_view(dock, cn: Control) -> bool:
	var view: Rect2 = dock.scroll.get_global_rect()
	return view.encloses(cn.get_global_rect())

## A real left click at the control's centre.
func click(cn: Control) -> void:
	var at: Vector2 = cn.get_global_transform_with_canvas() * (cn.size * 0.5)
	await _mouse_move(at, false)
	await _mouse_button(at, true)
	await _mouse_button(at, false)

func tile_at(dx: int, dy: int) -> Vector2i:
	return Vector2i(Defs.wrap_x(h0.x + dx), h0.y + dy)

## Screen point of the centre of tile (dx, dy) from my home.
func scr(dx: int, dy: int) -> Vector2:
	var t := tile_at(dx, dy)
	return ov.to_screen(float(t.x) + 0.5, float(t.y) + 0.5)

func paint(x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	var w = s.world
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			var t := tile_at(x, y)
			if w.blocked.has(Defs.tkey(t.x, t.y)):
				continue
			w.tile(t.x, t.y)
			w.set_tile(t.x, t.y, terr)

## A real drag from tile a to tile b (dx, dy from home): press, motion in steps, and the label read before the release.
func drag(a: Vector2i, b: Vector2i, shot_name: String) -> String:
	var p0 := scr(a.x, a.y)
	var p1 := scr(b.x, b.y)
	await _mouse_move(p0, false)
	await _mouse_button(p0, true)
	for i in range(1, 5):
		await _mouse_move(p0.lerp(p1, float(i) / 4.0), true)
	await settle()
	var label: String = ov.place_label()
	await shot(shot_name)
	await _mouse_button(p1, false)
	await _frames(2)
	return label

func bridges_of() -> Array:
	var r: Array = []
	for b in c.buildings:
		if Defs.is_bridge(String(b.kind)):
			r.append(b)
	return r

## The hero (and so the camera when not steering) at tile (dx, dy).
func look(dx: int, dy: int) -> void:
	var t := tile_at(dx, dy)
	var hx := t.x * Defs.SUB + Defs.SUB / 2
	var hy := t.y * Defs.SUB + Defs.SUB / 2
	s.hero_x = hx; s.prev_x = hx; s.hero_y = hy; s.prev_y = hy

## The build-mode free camera centred on tile (dx, dy) (unwrapped world px next to my home).
func cam_to(dx: int, dy: int) -> void:
	var t := tile_at(dx, dy)
	var hx: float = float(s.hero_x) / float(Defs.SUB) * Defs.TILE_PX
	var tx: float = (float(t.x) + 0.5) * Defs.TILE_PX
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	tx = hx + (fposmod(tx - hx + wpx * 0.5, wpx) - wpx * 0.5)
	main.build_mode._cx = tx
	main.build_mode._cy = (float(t.y) + 0.5) * Defs.TILE_PX

func per_tile_price(kind: String, n: int) -> String:
	var per: Array = Defs.BUILDINGS_BRIDGE[kind].cost
	var tot: Array = []
	for r in per.size():
		tot.append(int(per[r]) * n)
	return Contract.cost_text(tot)

# --- Cases --------------------------------------------------------------------------------------------------------

func build_world() -> void:
	s = SimS.new()
	s.new_game(SEED)
	s.players[0].name = "Owen"
	c = s.players[0].colony
	h0 = c.home
	paint(4, -14, 44, 14, G)
	paint(22, -14, 25, 2, W)
	paint(16, 3, 31, 14, W)
	c.tech.done["roads"] = true
	c.tech.done["steelmaking"] = true
	info("seed=%d home=%s" % [SEED, h0])

func case_place() -> int:
	look(18, 0)
	main._set_zoom(1.0)
	await settle()
	main.build_mode.enter()
	await settle()
	main._set_zoom(1.0)
	cam_to(21, 2)
	await settle()
	var dock = main.build_mode.dock
	var row = dock.find_child("Row_bridge_wood", true, false) if dock != null else null
	if not ok("dock_row", row != null and row.is_visible_in_tree(), "no visible Row_bridge_wood in the Build dock"):
		var rows: Array = []
		if dock != null:
			rows = dock.rows.keys()
		info("dock rows: %s" % str(rows))
		return 0
	ok("dock_row_unlocked", not dock.is_locked("bridge_wood"), "the wooden footbridge row is locked")
	# The bridge rows sit below the fold of the Build list: wheel it down over the list, as a player would.
	var notches := 0
	var over: Vector2 = dock.scroll.get_global_rect().get_center()
	while not _in_scroll_view(dock, row) and notches < 60:
		await _wheel_down(over)
		notches += 1
	await settle()
	ok("wheel_brings_row_into_view", _in_scroll_view(dock, row), "row %s outside the list %s after %d notches" % [row.get_global_rect(), dock.scroll.get_global_rect(), notches])
	info("wheel notches to the bridge row: %d" % notches)
	await click(row)
	await settle()
	if not ok("row_click_holds_bridge", ov.placing() == "bridge_wood", "placing='%s' after a real click" % ov.placing()):
		dock.pick("bridge_wood")
		await settle()
	await shot("pick")
	# Valid: 4 tiles of river, bank to bank.
	var a := Vector2i(19, -4)
	var b := Vector2i(28, -4)
	var ta := tile_at(a.x, a.y)
	var tb := tile_at(b.x, b.y)
	var n0: int = bridges_of().size()
	var err: String = Bridges.error(c, "bridge_wood", ta.x, ta.y, tb.x, tb.y)   # before the release places the site
	var lab := await drag(a, b, "preview_valid")
	var want := "Wooden footbridge, 4 tiles: %s" % per_tile_price("bridge_wood", 4)
	info("valid label='%s' sim error='%s'" % [lab, err])
	ok("valid_label_matches_sim", err == "" and lab == want, "label '%s' want '%s' (sim error '%s')" % [lab, want, err])
	run_ticks(3)
	var bl := bridges_of()
	var bid := 0
	if ok("valid_release_places_site", bl.size() == n0 + 1, "%d bridges, was %d" % [bl.size(), n0]):
		var bb: Dictionary = bl[bl.size() - 1]
		bid = int(bb.id)
		ok("site_is_wood_4_tiles", String(bb.kind) == "bridge_wood" and not bb.done and Bridges.span_len(bb) == 4,
			"kind=%s done=%s span=%d" % [bb.kind, bb.done, Bridges.span_len(bb)])
	# Invalid: 16 tiles of lake is too long for wood.
	var ia := Vector2i(14, 8)
	var ib := Vector2i(33, 8)
	var tia := tile_at(ia.x, ia.y)
	var tib := tile_at(ib.x, ib.y)
	var n1: int = bridges_of().size()
	var err2: String = Bridges.error(c, "bridge_wood", tia.x, tia.y, tib.x, tib.y)
	var lab2 := await drag(ia, ib, "preview_invalid")
	info("invalid label='%s' sim error='%s'" % [lab2, err2])
	ok("invalid_label_says_why", err2 != "" and lab2.ends_with(" - " + err2) and err2.begins_with("too long"),
		"label '%s' sim '%s'" % [lab2, err2])
	run_ticks(3)
	ok("invalid_release_sends_nothing", bridges_of().size() == n1, "%d bridges, was %d" % [bridges_of().size(), n1])
	ok("tool_stays_active", ov.placing() == "bridge_wood", "placing='%s'" % ov.placing())
	ov.cancel_place()
	main.build_mode.leave(true)
	await settle()
	return bid

## Selects as a click on the building does (main.select_building opens the panel; selected_id alone doesn't).
func select(bid: int) -> void:
	main.select_building(bid)
	await settle()

func case_kinds(bid: int) -> void:
	look(20, -4)
	main._set_zoom(2.0)
	c.debug_complete(bid)
	run_ticks(2)
	var b = c.building(bid)
	ok("wood_done", b != null and b.done and c.world.is_deck(tile_at(23, -4).x, tile_at(23, -4).y), "the deck is not there")
	await select(bid)
	await shot("kind_wood")
	for to in ["bridge_stone", "bridge_steel"]:
		b = c.building(bid)
		var up = main.hud_colony.find_child("BridgeUpgrade", true, false)
		# Built here from the defs (not the HUD's own upgrade_text): the button names THIS step's kind and its real
		# price (per-tile cost x the 4-tile span), so a panel still showing the old step can't pass.
		var want := "Upgrade to %s (%s)" % [String(Defs.BUILDINGS_BRIDGE[to].name), per_tile_price(to, 4)]
		ok("upgrade_text_%s" % to, ColonyHud.upgrade_text(c, b) == want,
			"HUD upgrade_text '%s' want '%s' (kind now %s)" % [ColonyHud.upgrade_text(c, b), want, b.kind if b != null else "?"])
		if not ok("upgrade_button_%s" % to, up != null and up.is_visible_in_tree() and up.text == want and not up.disabled,
				"button=%s visible=%s disabled=%s text='%s' want '%s'" % [up != null, up != null and up.is_visible_in_tree(), up != null and up.disabled, up.text if up != null else "", want]):
			break               # the next step starts from this one: no upgrade here = nothing to test above it
		await click(up)
		await _frames(2)
		run_ticks(3)
		b = c.building(bid)
		ok("upgrade_click_%s" % to, b != null and String(b.kind) == to and not b.done and b.has("was"),
			"kind=%s done=%s" % [b.kind if b != null else "?", b.done if b != null else "?"])
		await shot("upgrading_%s" % to.substr(7))
		c.debug_complete(bid)
		run_ticks(2)
		await select(bid)              # click it again: the panel now shows the finished kind
		b = c.building(bid)
		var lv := Bridges.level_of(to)
		ok("deck_level_%s" % to, b != null and b.done and int(c.world.decks.get(Defs.tkey(tile_at(23, -4).x, tile_at(23, -4).y), 0)) == lv,
			"deck level %d want %d" % [int(c.world.decks.get(Defs.tkey(tile_at(23, -4).x, tile_at(23, -4).y), 0)), lv])
		await shot("kind_%s" % to.substr(7))
	b = c.building(bid)
	var up2 = main.hud_colony.find_child("BridgeUpgrade", true, false)
	ok("steel_has_no_upgrade", up2 == null or not up2.is_visible_in_tree(), "an upgrade button past steel")
	var lines: Array = ColonyHud.bridge_lines(s, b)
	info("panel lines: %s" % str(lines))

func case_cross(bid: int) -> void:
	main.deselect()
	var n := 0
	for ag in c.agents:
		if n >= 3:
			break
		var dx: int = [21, 23, 25][n]
		var t := tile_at(dx, -4 + (n % 2))
		ag.x = t.x * Defs.SUB + Defs.SUB / 2
		ag.y = (h0.y - 4) * Defs.SUB + Defs.SUB / 2
		ag.path = [Defs.tkey(tile_at(28, -4).x, h0.y - 4), Defs.tkey(tile_at(27, -4).x, h0.y - 4),
			Defs.tkey(tile_at(26, -4).x, h0.y - 4)]
		n += 1
	look(24, -4)
	run_ticks(2)
	await settle()
	var on := 0
	for ag in c.agents:
		if c.world.is_deck(int(ag.x) / Defs.SUB, int(ag.y) / Defs.SUB):
			on += 1
	ok("units_on_deck", on >= 1 and n >= 1, "%d colonists on the deck (%d placed)" % [on, n])
	await shot("crossing")

func case_damaged(bid: int) -> void:
	var b = c.building(bid)
	var hp := Bridges.hp_of(b)
	s.relations.add_bld_damage(0, bid, hp * 6 / 10)
	look(20, -4)
	await select(bid)
	var lines: Array = ColonyHud.bridge_lines(s, b)
	var has_hp := false
	for l in lines:
		has_hp = has_hp or String(l).contains("Health: %d / %d" % [hp - hp * 6 / 10, hp])
	ok("panel_health_matches_sim", has_hp, "lines %s hp %d" % [str(lines), hp])
	await shot("damaged")
	s.relations.clear_bld(0, bid)

func case_broken() -> void:
	main.deselect()
	var a := tile_at(14, 9)
	var b := tile_at(33, 9)
	var e: String = Bridges.error(c, "bridge_stone", a.x, a.y, b.x, b.y)
	ok("stone_spans_lake", e == "", "stone over 16: '%s'" % e)
	var id: int = Bridges.place(c, "bridge_stone", a.x, a.y, b.x, b.y)
	c.debug_complete(id)
	look(14, 6)
	main._set_zoom(1.0)
	run_ticks(1)
	await settle()
	await shot("stone_lake")
	ok("removed", c.deconstruct(id) == "", "deconstruct refused")
	run_ticks(2)
	await settle()
	ok("deck_back_to_water", c.world.tile(tile_at(24, 9).x, tile_at(24, 9).y) == W and not c.world.is_deck(tile_at(24, 9).x, tile_at(24, 9).y), "the lake deck is still there")
	await shot("broken")

# --- Run --------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	build_world()
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var vs: Vector2 = root.get_visible_rect().size
	main.mouse_override = vs * 0.5
	s.paused = true
	ov = main.army_overlay
	await settle()
	run_ticks(20)
	await settle()
	var bid := await case_place()
	if bid != 0:
		await case_kinds(bid)
		await case_cross(bid)
		await case_damaged(bid)
	await case_broken()
	if errs.count > 0:
		ok("script_errors", false, "%d engine/script errors logged" % errs.count)
	print("BRIDGEQA SUMMARY pass=%d fail=%d shots=%d res=%s" % [npass, nfail, nshot, tag])
	quit(0 if nfail == 0 else 1)
