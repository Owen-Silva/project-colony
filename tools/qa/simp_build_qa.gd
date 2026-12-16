extends SceneTree
## Lane v021-simp-build: defences in Build mode and the Army window clean-up, driven through the REAL controls in the
## running game (main.tscn), the way a player does it. Keys are real InputEventKey events, map and tile clicks are real
## InputEventMouseButton events fed through Input.parse_input_event at the control's / tile's screen point, and the
## Army tab / Place buttons are fired with the same `pressed` signal a click fires. The sim is held paused and stepped
## by hand after each placement, then checked: the wall piece / building is really in the sim at the clicked tile.
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/simp_build_qa.gd --no-title -- --out=shots
## Cloud: tools/qa/cloud_simp_build.sh (xvfb so the real UI draws).
## Output: "SIMPBUILD PASS|FAIL | <step> | <what> | <got> | <shot>" lines, then
##   "SIMPBUILD SUMMARY pass=.. fail=.. errors=.. shots=..". Exit code 0 when fail == 0 and errors == 0.

const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const Walls = preload("res://sim/army/walls.gd")
const Arms = preload("res://sim/army/arms.gd")
const B = preload("res://sim/army/barracks.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")

const CHUNK := 600
const SETTLE_S := 0.6

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("SIMPBUILD error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var c
var out := "shots"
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

func ff(n: int) -> void:
	var until: int = int(s.tick) + n
	while int(s.tick) < until:
		s.paused = false
		var k := 0
		while k < CHUNK and int(s.tick) < until:
			s.step()
			k += 1
		s.paused = true
		await process_frame
	await settle()

func check(ok: bool, step: String, what: String, got: String) -> bool:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("SIMPBUILD %s | %s | %s | %s | %s" % ["PASS" if ok else "FAIL", step, what, got.replace("\n", " / "), last_shot])
	return ok

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("simpbuild_%02d_%s.png" % [nshot, name])
	img.save_png(p)
	last_shot = p.get_file()
	print("SIMPBUILD SHOT %s %s" % [p, img.get_size()])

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

## Fires a button the way a click does ("" = pressed) or says why it could not be clicked.
func press(b) -> String:
	if b == null:
		return "missing"
	if not (b is BaseButton):
		return "not a button"
	if not b.is_visible_in_tree():
		return "hidden"
	if b.disabled:
		return "disabled"
	b.pressed.emit()
	return ""

func srect(ctl: Control) -> Rect2:
	var xf: Transform2D = ctl.get_global_transform_with_canvas()
	return Rect2(xf.origin, ctl.size * xf.get_scale())

func fnd(scope: Node, nm: String) -> Node:
	return scope.find_child(nm, true, false) if scope != null else null

## Every visible Label / Button with text under scope: inside the viewport, inside the panel, not trimmed, no overlaps
## (govqa.gd's check, cut down).
func layout(step: String, scope: Control, panel: Control) -> void:
	var vr: Rect2 = root.get_visible_rect()
	var pr: Rect2 = srect(panel).grow(2)
	var leaves: Array = []
	var bad: Array = []
	var stack: Array = [scope]
	while not stack.is_empty():
		var n = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if not (n is Control) or not n.is_visible_in_tree():
			continue
		if not ((n is Label) or (n is Button)) or String(n.text).strip_edges() == "":
			continue
		if _scrolled_out(n):
			continue
		var r := srect(n)
		leaves.append([n, r])
		if not vr.grow(1).encloses(r):
			bad.append("off-screen %s '%s' %s" % [n.name, _short(n.text), r])
		elif not pr.encloses(r):
			bad.append("outside panel %s '%s' %s" % [n.name, _short(n.text), r])
		var f: Font = n.get_theme_font(&"font")
		var fs: int = n.get_theme_font_size(&"font_size")
		var wrap: bool = (n is Label) and n.autowrap_mode != TextServer.AUTOWRAP_OFF
		if f != null and not wrap:
			var w := 0.0
			for ln in String(n.text).split("\n"):
				w = maxf(w, f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
			var room: float = n.size.x - ((16.0 if n is Button else 0.0))
			if w > room + 2.0 and (n.clip_text or n.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
				# govqa's rule: an ellipsis whose full text is one hover away (the label's or its row's tooltip) is fine
				var tip := String(n.tooltip_text)
				var up: Node = n.get_parent()
				for _k in 3:
					if tip != "" or not (up is Control):
						break
					tip = String(up.tooltip_text)
					up = up.get_parent()
				if not (n.text_overrun_behavior in [TextServer.OVERRUN_TRIM_ELLIPSIS, TextServer.OVERRUN_TRIM_WORD_ELLIPSIS]
						and tip != ""):
					bad.append("trimmed %s '%s' needs %d px has %d" % [n.name, _short(n.text), int(w), int(room)])
	var ov := 0
	for i in leaves.size():
		for j in range(i + 1, leaves.size()):
			var a: Control = leaves[i][0]
			var b: Control = leaves[j][0]
			if a.is_ancestor_of(b) or b.is_ancestor_of(a):
				continue
			var x: Rect2 = (leaves[i][1] as Rect2).intersection(leaves[j][1])
			if x.size.x > 3 and x.size.y > 3:
				ov += 1
				if ov <= 6:
					bad.append("overlap %s '%s' x %s '%s'" % [a.name, _short(a.text), b.name, _short(b.text)])
	check(bad.is_empty(), step, "layout: texts inside screen + panel, none trimmed or overlapping",
		"%d texts ok" % leaves.size() if bad.is_empty() else "%d issue(s): %s" % [bad.size(), "; ".join(bad.slice(0, 8))])

func _scrolled_out(ctl: Node) -> bool:
	var p = ctl.get_parent()
	while p != null:
		if p is ScrollContainer:
			return not srect(p).grow(2).intersects(srect(ctl))
		p = p.get_parent()
	return false

func _short(t) -> String:
	var x := String(t).replace("\n", " ")
	return x if x.length() <= 40 else x.substr(0, 37) + "..."

# --- World and spots ------------------------------------------------------------------------------------------------

func _world() -> void:
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 600)
	c.add_colonists(24)
	if c.tech != null:
		c.tech.unlock_all(true)
	c.arms.add(Arms.Arms.LANDMINE, 0, 6)

## A tile for `kind` near `around` whose screen point is on screen and over no UI. mode "wall": a free wall tile (the
## sim's own _wall_tile_why); "bld": a building footprint main.my_placement_error accepts. reach > 0: the clicked
## (centre) tile stays within that many tiles of the hero. Returns [origin, screen point] or [] when none.
func spot(kind: String, around: Vector2i, mode: String, reach := 0, skip: Array = []) -> Array:
	var sz: Vector2i = Defs.bdef(kind).size if mode == "bld" else Vector2i(1, 1)
	var half := Vector2i((sz.x - 1) / 2, (sz.y - 1) / 2)
	var vr: Rect2 = root.get_visible_rect().grow(-70)
	var dock_r := Rect2()
	if main.build_mode != null and main.build_mode.active and main.build_mode.dock != null and main.build_mode.dock.visible:
		dock_r = main.build_mode.dock.get_global_rect().grow(16)
	var tries := 0
	for off: Vector2i in Colony._rings(14):
		var o := Vector2i(posmod(around.x + off.x, Defs.WORLD_W), around.y + off.y)
		if o in skip:
			continue
		var ctr := Vector2i(posmod(o.x + half.x, Defs.WORLD_W), o.y + half.y)
		if mode == "wall":
			if s._wall_tile_why(c, o.x, o.y) != "" or c.is_road(o.x, o.y):
				continue
			if main.building_at(o) != 0:
				continue
		else:
			if main.my_placement_error(kind, o.x, o.y) != "":
				continue
		if reach > 0 and Defs.tile_dist(main.my_hero_tile(), ctr) > reach:
			continue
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

func building_kind_at(t: Vector2i) -> String:
	var bid: int = main.building_at(t)
	if bid == 0:
		return ""
	var b = c.building(bid)
	return String(b.get("kind", "")) if b is Dictionary else ""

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
	print("SIMPBUILD boot window %s me %d tick %d home %s hero %s" % [root.get_window().size, int(main.me), s.tick,
		c.home, main.my_hero_tile()])
	await t_era_before()
	_world()
	await settle()
	await t_army_place_workshop()
	await t_dock_wall()
	await t_picker_tower()
	await t_picker_workshop()
	await t_army_tabs("after")
	await t_army_full()
	_finish()

func _finish() -> void:
	print("SIMPBUILD SUMMARY pass=%d fail=%d errors=%d shots=%d" % [npass, nfail, errs.count, nshot])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

func _slot_key(id: String) -> Key:
	return (KEY_1 + int(main.menus.slot_of(id))) as Key

## E picker before any research: the deep workshops are not listed yet (their era), the Defence group is.
func t_era_before() -> void:
	var st := "era (start)"
	await key(KEY_E)
	var inv = main.inventory
	check(inv.is_open(), st, "E opens the picker", "open=%s" % inv.is_open())
	await settle()
	await shot("picker_start")
	var h = fnd(inv.root, "Heading_Defence")
	check(h != null and h.is_visible_in_tree(), st, "Defence heading shown", "found=%s" % (h != null))
	var af = fnd(inv.root, "Tile_arms_factory")
	check(af != null and not af.is_visible_in_tree(), st, "Arms factory not listed before its era",
		"tile=%s visible=%s" % [af != null, af != null and af.is_visible_in_tree()])
	var pal = fnd(inv.root, "Tile_palisade")
	check(pal != null and pal.is_visible_in_tree(), st, "Palisade tile listed", "found=%s" % (pal != null))
	layout(st, inv.panel, inv.panel)
	await key(KEY_E)
	check(not inv.is_open(), st, "E closes the picker", "open=%s" % inv.is_open())

## Army -> Arms with no workshops: the "Place arms workshop" button holds one; a right-click near the hero places it.
func t_army_place_workshop() -> void:
	var st := "army place workshop"
	var scr = main.army_screen
	await key(_slot_key("army"))
	await settle()
	check(scr.is_open(), st, "Army key opens Army", "open=%s" % scr.is_open())
	var tb: Array = scr.tab_buttons
	check(not tb[ArmyScreen.T_SUPPLY].visible, st, "Supply tab hidden (no squads, no turrets)",
		"visible=%s" % tb[ArmyScreen.T_SUPPLY].visible)
	check(not tb[ArmyScreen.T_RELATIONS].visible, st, "Relations tab hidden (single player)",
		"visible=%s" % tb[ArmyScreen.T_RELATIONS].visible)
	var r := press(tb[ArmyScreen.T_ARMS])
	await settle()
	check(r == "" and scr.tab == ArmyScreen.T_ARMS, st, "Arms tab opens", "press=%s tab=%d" % [r, scr.tab])
	var how = fnd(scr, "ArmsHowTo")
	check(how != null and how.is_visible_in_tree(), st, "Arms how-to line shown", "found=%s" % (how != null))
	var btn = fnd(scr, "PlaceArmsShop")
	var row = fnd(scr, "NoShops")
	await shot("army_arms_noshops")
	check(row != null and btn != null, st, "No-workshops row has 'Place arms workshop'",
		"row=%s btn=%s text=%s" % [row != null, btn != null, btn.text if btn != null else ""])
	layout(st, scr.panel, scr.panel)
	r = press(btn)
	await settle()
	var held := String(main.build_kind)
	check(r == "" and held in ArmyScreen.ARMS_SHOP_KINDS and not scr.is_open(), st,
		"button closes Army and holds an arms workshop", "press=%s hand=%s army_open=%s" % [r, held, scr.is_open()])
	if held == "":
		return
	var sp := await spot(held, main.my_hero_tile(), "bld", 7)   # main.PLACE_REACH is 8
	if not check(not sp.is_empty(), st, "a free spot near the hero", str(sp)):
		return
	await shot("army_workshop_in_hand")
	var over := await click(sp[1], MOUSE_BUTTON_LEFT)   # simp-a: left click places
	await ff(4)
	var got := building_kind_at(sp[0])
	check(got == held, st, "right-click places the %s (sim)" % held, "at %s: '%s' (pointer over '%s')" % [sp[0], got, over])
	await shot("army_workshop_placed")
	await key(KEY_Q)

## Build mode (1): the dock lists the Defence group; a Palisade row click starts the army placement tool and a map
## click puts a wall piece into the sim.
func t_dock_wall() -> void:
	var st := "dock palisade"
	await key(_slot_key("build"))
	await settle()
	var bm = main.build_mode
	check(bm.active and bm.dock.visible, st, "1 opens Build mode with the dock", "active=%s" % bm.active)
	var dock: Control = bm.dock
	var hd = fnd(dock, "Heading_Defence")
	var row: Control = fnd(dock, "Row_palisade")
	check(hd != null and row != null and fnd(dock, "Row_tower") != null and fnd(dock, "Row_barracks") != null
		and fnd(dock, "Row_landmine") != null, st, "dock Defence group: palisade, tower, barracks, landmine",
		"heading=%s palisade=%s" % [hd != null, row != null])
	if row == null:
		return
	var sc = fnd(dock, "DockScroll")
	if sc is ScrollContainer:
		sc.ensure_control_visible(row)   # the player's scroll down to the Defence group
	await settle()
	await shot("dock_defence")
	layout(st, dock, dock)
	var over := await click(srect(row).get_center())
	await settle()
	check(main.army_overlay.placing() == "palisade" and main.build_kind == "", st,
		"row click starts the Palisade placement tool", "placing=%s hand=%s (pointer over '%s')" % [
		main.army_overlay.placing(), main.build_kind, over])
	var sp := await spot("palisade", c.home + Vector2i(4, 3), "wall")
	if not check(not sp.is_empty(), st, "a free wall tile on screen", str(sp)):
		return
	over = await click(sp[1])
	await ff(4)
	var k: int = c.walls.kind_at(sp[0].x, sp[0].y)
	check(Walls.kind_name(k) == "palisade", st, "map click puts a palisade piece in the sim",
		"at %s: kind '%s' (pointer over '%s')" % [sp[0], Walls.kind_name(k), over])
	await shot("dock_palisade_placed")
	await click(sp[1] + Vector2(0, -40), MOUSE_BUTTON_RIGHT)
	check(main.army_overlay.placing() == "", st, "right-click ends the tool", "placing='%s'" % main.army_overlay.placing())

## E picker in Build mode: Defence -> Watchtower tile, then a map click.
func t_picker_tower() -> void:
	var st := "picker tower"
	var inv = main.inventory
	await key(KEY_E)
	await settle()
	check(inv.is_open(), st, "E opens the picker", "open=%s" % inv.is_open())
	var t: Control = fnd(inv.root, "Tile_tower")
	var grp := _tile_group(t)
	check(t != null and t.is_visible_in_tree() and grp == "Defence", st, "Watchtower tile in the Defence group",
		"group=%s" % grp)
	if t != null:
		inv.scroll.ensure_control_visible(t)   # the player's scroll down to the Defence group
		await settle()
	await shot("picker_defence")
	layout(st, inv.panel, inv.panel)
	if t == null:
		return
	var over := await click(srect(t).get_center())
	await settle()
	check(not inv.is_open() and main.army_overlay.placing() == "tower", st, "tile click closes the picker, starts the tower tool",
		"open=%s placing=%s (pointer over '%s')" % [inv.is_open(), main.army_overlay.placing(), over])
	var sp := await spot("tower", c.home + Vector2i(-4, 3), "wall")
	if not check(not sp.is_empty(), st, "a free tile on screen", str(sp)):
		return
	await shot("picker_tower_tool")
	over = await click(sp[1])
	await ff(4)
	var k: int = c.walls.kind_at(sp[0].x, sp[0].y)
	check(Walls.kind_name(k) == "tower", st, "map click puts a watchtower in the sim",
		"at %s: kind '%s' (pointer over '%s')" % [sp[0], Walls.kind_name(k), over])
	await shot("picker_tower_placed")
	if main.army_overlay.placing() != "":
		await click(sp[1] + Vector2(0, -40), MOUSE_BUTTON_RIGHT)

## E picker: the modern arms workshop (Arsenal) is listed in Defence once researched and places like any building.
func t_picker_workshop() -> void:
	var st := "picker arsenal"
	var inv = main.inventory
	if not inv.is_open():
		await key(KEY_E)
		await settle()
	var t: Control = fnd(inv.root, "Tile_arsenal")
	var grp := _tile_group(t)
	check(t != null and t.is_visible_in_tree() and grp == "Defence", st, "Arsenal tile listed in Defence (researched)",
		"visible=%s group=%s" % [t != null and t.is_visible_in_tree(), grp])
	var sm: Control = fnd(inv.root, "Tile_steel_mill")
	check(sm != null and sm.is_visible_in_tree() and _tile_group(sm) == "Industry", st, "Steel mill listed in Industry",
		"group=%s" % _tile_group(sm))
	if t != null and t.is_visible_in_tree():
		inv.scroll.ensure_control_visible(t)
		await settle()
	await shot("picker_modern")
	layout(st, inv.panel, inv.panel)
	if t == null or not t.is_visible_in_tree():
		await key(KEY_E)
		return
	var over := await click(srect(t).get_center())
	await settle()
	check(not inv.is_open() and main.build_kind == "arsenal", st, "tile click holds the Arsenal",
		"hand=%s (pointer over '%s')" % [main.build_kind, over])
	var sp := await spot("arsenal", c.home + Vector2i(0, 6), "bld")
	if not check(not sp.is_empty(), st, "a free footprint on screen", str(sp)):
		return
	over = await click(sp[1])
	await ff(4)
	var got := building_kind_at(sp[0])
	check(got == "arsenal", st, "map click places the Arsenal (sim)", "at %s: '%s' (pointer over '%s')" % [sp[0], got, over])
	await shot("picker_arsenal_placed")
	await key(KEY_Q)

func _tile_group(t: Control) -> String:
	if t == null:
		return "<missing>"
	var block = t.get_parent().get_parent() if t.get_parent() != null else null
	if block == null:
		return "?"
	for ch in block.get_children():
		if String(ch.name).begins_with("Heading_"):
			return String(ch.name).substr(8)
	return "?"

## Every Army tab the player can reach, shot and layout-checked through the real tab buttons.
func t_army_tabs(tag: String) -> void:
	var st := "army tabs " + tag
	var scr = main.army_screen
	if not scr.is_open():
		await key(_slot_key("army"))
		await settle()
	check(scr.is_open(), st, "Army open", "open=%s" % scr.is_open())
	for i in ArmyScreen.TABS.size():
		var b: Button = scr.tab_buttons[i]
		var name := String(ArmyScreen.TABS[i])
		if not b.visible:
			print("SIMPBUILD note | %s | tab %s hidden" % [st, name])
			continue
		var r := press(b)
		await settle()
		await shot("army_%s_%s" % [tag, name.to_lower()])
		check(r == "" and scr.tab == i, st, "tab %s opens" % name, "press=%s tab=%d" % [r, scr.tab])
		layout("%s/%s" % [st, name], scr.panel, scr.panel)
		if i == ArmyScreen.T_SQUADS:         # the stance lines sit over the squad list (no squads: the recruit hint)
			var help = fnd(scr, "StanceHelp")
			var want: bool = not scr._my_squads().is_empty()
			check((help != null and help.is_visible_in_tree()) == want, st,
				"Squads: stance help card %s" % ("shown (squads)" if want else "absent (no squads yet)"),
				"found=%s squads=%d" % [help != null, scr._my_squads().size()])
	await key(_slot_key("army"))
	await settle()

## Squads + a second player: Supply and Relations come back; every tab shot again.
func t_army_full() -> void:
	var st := "army full"
	var p := Vector2i(-1, -1)
	for off: Vector2i in Colony._rings(20):
		var o := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.placement_error(B.KIND, o.x, o.y) == "":
			p = o
			break
	var bid := 0
	if p.x >= 0:
		bid = c.place(B.KIND, p.x, p.y)
		if bid > 0:
			c.complete(c.building(bid))
	if bid > 0:
		s.enqueue(Commands.recruit(s.tick, bid, "militia", 4))
		s.apply_due()
		await ff(160)
	s.add_player("Sam", "Free Folk", 1)
	await settle()
	await key(_slot_key("army"))
	await settle()
	var scr = main.army_screen
	var tb: Array = scr.tab_buttons
	check(tb[ArmyScreen.T_SUPPLY].visible, st, "Supply tab shown once squads exist",
		"squads=%d visible=%s" % [scr._my_squads().size(), tb[ArmyScreen.T_SUPPLY].visible])
	check(tb[ArmyScreen.T_RELATIONS].visible, st, "Relations tab shown with a second player",
		"players=%d visible=%s" % [s.players.size(), tb[ArmyScreen.T_RELATIONS].visible])
	await key(_slot_key("army"))
	await settle()
	await t_army_tabs("full")
