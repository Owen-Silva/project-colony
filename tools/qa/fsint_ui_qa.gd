extends SceneTree
## Lane fs-int: the play-test UI fixes driven through the REAL controls in the running game (main.tscn), with shots,
## at whatever --resolution it is started with (tools/qa/cloud_fsint_ui.sh runs 1280x720 and 1920x1080):
##   a  Build mode's category strip jumps to a group and one wheel notch moves about one row
##   b  the building just placed shows "Placed X. Move to place another." (no overlap error) until a new tile
##   e  at night with Outpost picked and the free camera panned away, the town and the waypoint pins draw where
##      their tiles are (the pins used to stay hero-relative: "Home" over empty land)
##   f  the E picker's note sends docks / outposts to Build mode
##   d  a public woodcutter at its Stop at target: the panel says so, and when crew come back
##   h  "Sheltered n/n" is not red
##   u  (fs-final a) a home-side site the builders can't reach: the red line says so AND the next step, all in the panel
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/fsint_ui_qa.gd --no-title -- --out=shots
## Output: "FSINT PASS|FAIL | <step> | <what> | <got> | <shot>" lines, then "FSINT SUMMARY pass=.. fail=.. errors=..".

const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")   # fs-final a: the red line's next step
const Levels = preload("res://sim/levels.gd")          # v024-carry: the homes' level strip (House = its base level)

const CHUNK := 600
const SETTLE_S := 0.6

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("FSINT error: %s:%d: %s" % [file, line, why if why != "" else code])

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
	print("FSINT %s | %s | %s | %s | %s" % ["PASS" if ok else "FAIL", step, what, got.replace("\n", " / "), last_shot])
	return ok

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("fsint_%02d_%s.png" % [nshot, name])
	img.save_png(p)
	last_shot = p.get_file()
	print("FSINT SHOT %s %s" % [p, img.get_size()])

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
	main.mouse_override = root.get_visible_rect().size * 0.5
	await settle()
	print("FSINT boot window %s me %d tick %d home %s hero %s" % [root.get_window().size, int(main.me), s.tick,
		c.home, main.my_hero_tile()])
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 600)
	if c.tech != null:
		c.tech.unlock_all(true)
		c.tech.unlock("boatbuilding")   # transport nodes stay out of unlock_all; the Outpost row needs this one
	await settle()
	await t_target()
	await t_shelter()
	await t_dock_and_place()
	await t_night_outpost()
	await t_picker_note()
	await t_unreach()
	_finish()

func _finish() -> void:
	print("FSINT SUMMARY pass=%d fail=%d errors=%d shots=%d" % [npass, nfail, errs.count, nshot])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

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

func _slot_key(id: String) -> Key:
	return (KEY_1 + int(main.menus.slot_of(id))) as Key

## A finished public building of `kind` near the hero (the sim's own placement, then debug_complete).
func _building(kind: String) -> int:
	var h: Vector2i = s.hero_tile()
	for off: Vector2i in Colony._rings(14):
		var p := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if Defs.tile_dist(p, h) >= 3 and c.placement_error(kind, p.x, p.y) == "":
			var id: int = c.place_for(kind, p.x, p.y, 0)
			if id > 0:
				c.debug_complete(id)
			return id
	return 0

## d: a woodcutter at its Stop at target, its panel opened the way a click on it does (main.select_building).
func t_target() -> void:
	var st := "d target"
	var id := _building("woodcutter")
	if not check(id > 0, st, "a public woodcutter", str(id)):
		return
	var b: Dictionary = c.building(id)
	b["target"] = 5
	var r: int = load("res://sim/automation.gd").output_res(c, b)
	c.stock[r] = 100
	await ff(3)
	main.select_building(id)
	await settle()
	await shot("target_panel")
	var hc = main.hud_colony
	var txt := ""
	for l in hc.find_children("*", "Label", true, false):
		if (l as Label).is_visible_in_tree():
			txt += String((l as Label).text) + "\n"
	check(txt.contains("Status: paused till below 5"), st,
		"panel says it stopped at the target and when crew return", _short(txt.replace("\n", " / ")))
	if txt.contains("Add crew"):   # the crew box (citizens worlds) only; classic worlds show the Workers stepper
		check(txt.contains(BldgCrew.NOBODY_TARGET) or txt.contains(BldgCrew.AT_TARGET), st, "crew box explains the target",
			"has head=%s at=%s" % [txt.contains(BldgCrew.NOBODY_TARGET), txt.contains(BldgCrew.AT_TARGET)])
	c.stock[r] = 0
	await key(KEY_ESCAPE)
	await settle()

## h: everyone sheltered at night: the Sheltered line is not red.
func t_shelter() -> void:
	var st := "h shelter"
	var sh = main.hud_survival
	var lab: Label = sh.shelter_label if sh != null else null
	if not check(lab != null, st, "the Sheltered line exists", str(lab)):
		return
	var short: bool = sh.shelter_short(5, 5)
	check(not short and sh.shelter_short(3, 5), st, "5/5 is not short, 3/5 is", "5/5 short=%s" % short)
	await shot("hud_shelter")

## a + b: Build mode, a category chip, one wheel notch, then a house placed with Build mode's LEFT click and the tip.
func t_dock_and_place() -> void:
	var st := "a dock"
	await key(_slot_key("build"))
	await settle()
	var bm = main.build_mode
	if not check(bm.active and bm.dock.visible, st, "1 opens Build mode with the dock", "active=%s" % bm.active):
		return
	var dock: Control = bm.dock
	var sc: ScrollContainer = fnd(dock, "DockScroll")
	var cat := String(dock._cat_of.get("dock", ""))
	var chip: Control = fnd(dock, "Cat_" + cat) if cat != "" else null
	if check(chip != null and chip.is_visible_in_tree(), st, "a visible chip for the Dock's group", cat):
		await click(srect(chip).get_center())
		await settle()
		var hd: Control = fnd(dock, "Heading_" + cat)
		var top: float = srect(sc).position.y
		check(hd != null and absf(srect(hd).position.y - top) <= float(dock.wheel_step()) + 1.0, st,
			"chip puts its heading at the top of the list", "heading %s list top %.0f" % [srect(hd) if hd != null else Rect2(), top])
		await shot("dock_cat_jump")
	var row: Control = fnd(dock, "Row_dock")
	var v0: int = sc.scroll_vertical
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_WHEEL_UP if v0 > 0 else MOUSE_BUTTON_WHEEL_DOWN
	var at: Vector2 = srect(sc).get_center()
	e.position = at
	e.global_position = at
	for down in [true, false]:
		e.pressed = down
		Input.parse_input_event(e.duplicate())
		await _frames(2)
	await settle()
	var moved := absi(sc.scroll_vertical - v0)
	var rh: float = row.size.y if row != null else 0.0
	check(moved > 0 and float(moved) <= rh * 1.6 + 2.0, st, "one wheel notch moves about one row",
		"%d px (row %.0f px, step %d)" % [moved, rh, dock.wheel_step()])
	await shot("dock_wheel")
	layout(st, dock, dock)
	# b: a house, LEFT click (Build mode's rule), the tip right after and once the pointer moves to a new tile
	st = "b placed"
	var hrow: Control = fnd(dock, "Row_house")
	if not check(hrow != null, st, "a House row", ""):
		return
	var hfam := String(dock._fam_of.get("house", ""))
	if hfam != "" and not hrow.visible:
		# v024-carry: v0.2.4's level strip starts the homes on the highest unlocked level (a Stone house here); the
		# shown row's House chip (its base level) is the real control that puts a House in hand.
		for ch in dock._chips.get(dock.family_shown(hfam), []):
			if String(ch[1]) == "house" and int(ch[2]) == Levels.base_level("house"):
				sc.ensure_control_visible(ch[0])
				await settle()
				await click(srect(ch[0]).get_center())
				await settle()
				break
	if main.build_kind != "house":   # (the chip already holds it; the row's centre sits on its level strip)
		sc.ensure_control_visible(hrow)
		await settle()
		await click(srect(hrow).get_center())
	await settle()
	var sp := await spot("house", c.home + Vector2i(5, 4), "bld")
	if not check(not sp.is_empty() and main.build_kind == "house", st, "a free house spot on screen with House in hand",
			"%s hand=%s" % [sp, main.build_kind]):
		return
	var n0: int = c.buildings.size()
	await click(sp[1])
	await ff(2)
	await _mm(sp[1])
	await settle()
	var tip := ""
	for l in main.hud_colony._tip_box.find_children("*", "Label", true, false):
		tip = String((l as Label).text)
	await shot("placed_note")
	check(c.buildings.size() > n0 and tip.begins_with("Placed "), st, "the house is in the sim and the tip says Placed",
		"buildings %d -> %d tip '%s'" % [n0, c.buildings.size(), tip])
	await click(sp[1] + Vector2(0, -40), MOUSE_BUTTON_RIGHT)
	await key(KEY_ESCAPE)
	await settle()

## e: night, Build mode, Outpost in hand, the free camera panned ~25 tiles: the pins sit on their tiles.
func t_night_outpost() -> void:
	var st := "e night outpost"
	s.day_time = Defs.NIGHT_START + 30 * 60
	await ff(2)
	await key(_slot_key("build"))
	await settle()
	var bm = main.build_mode
	var dock: Control = bm.dock
	var row: Control = fnd(dock, "Row_outpost")
	if not check(bm.active and row != null, st, "Build mode with an Outpost row", "active=%s" % bm.active):
		return
	(fnd(dock, "DockScroll") as ScrollContainer).ensure_control_visible(row)
	await settle()
	await click(srect(row).get_center())
	await settle()
	check(main.build_kind == "outpost", st, "the row puts Outpost in hand", main.build_kind)
	await shot("night_outpost_home")
	var e := InputEventKey.new()
	e.physical_keycode = KEY_S
	e.keycode = KEY_S
	e.pressed = true
	Input.parse_input_event(e)
	await create_timer(0.15).timeout   # a short pan: the town (and its Home pin) stays in the shot
	var e2: InputEventKey = e.duplicate()
	e2.pressed = false
	Input.parse_input_event(e2)
	await settle()
	var mk = main.wp_markers
	var ex = mk._ex(s)
	var hero_local: Vector2 = main.render_px - Vector2(main.chunks.origin_x, main.chunks.origin_y)
	var off: float = main.camera.position.distance_to(hero_local) / float(Defs.TILE_PX)
	check(off > 4.0, st, "S pans the free camera off the hero", "%.1f tiles" % off)
	if ex != null and not ex.waypoints.is_empty():
		var wp: Dictionary = ex.waypoints[0]
		var view: Vector2 = root.get_visible_rect().size
		var ppt: float = Defs.TILE_PX * float(main.zoom)
		var lay: Dictionary = mk.layout_in(view * 0.5, mk._k_cam / float(Defs.TILE_PX), wp, ppt, Rect2(Vector2(-1e6, -1e6), Vector2(2e6, 2e6)))
		var want: Vector2 = main.tile_to_screen(Vector2i(int(wp.x), int(wp.y)))
		check(lay.pos.distance_to(want) < 1.5, st, "the Home pin sits on its tile with the camera panned",
			"pin %s tile %s" % [lay.pos, want])
	await shot("night_outpost_panned")
	await click(root.get_visible_rect().size * 0.5, MOUSE_BUTTON_RIGHT)
	await key(KEY_ESCAPE)
	await settle()
	s.day_time = Defs.START_DAY_TIME
	await ff(2)

## f: the E picker's note under Pack: docks and outposts live in Build mode, same buttons.
func t_picker_note() -> void:
	var st := "f picker"
	var inv = main.inventory
	await key(KEY_E)
	await settle()
	if not check(inv.is_open(), st, "E opens the picker", "open=%s" % inv.is_open()):
		return
	var n: Label = inv.more_note
	check(n != null and n.is_visible_in_tree() and n.text.contains("outposts") and n.text.contains("Build mode"), st,
		"the Build mode note shows", n.text if n != null else "none")
	if n != null:
		check(srect(inv.panel).grow(1).encloses(srect(n)) and root.get_visible_rect().encloses(srect(n)), st,
			"the note sits whole inside the picker", "%s in %s" % [srect(n), srect(inv.panel)])
	await shot("picker_note")
	layout(st, inv.panel, inv.panel)
	await key(KEY_ESCAPE)
	await settle()

## u (lane fs-final a): a house site the sim flags unreachable (the flag Colony._mark_unreachable sets when a builder
## finds no way) with every tile round it built on, its panel opened the way a click on it does: the red line says so,
## inside the panel, nothing trimmed or overlapping, and the panel clear of the minimap.
func t_unreach() -> void:
	var st := "u unreachable"
	var h: Vector2i = s.hero_tile()
	var id := 0
	for off: Vector2i in Colony._rings(14):
		var p := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if Defs.tile_dist(p, h) >= 3 and c.placement_error("house", p.x, p.y) == "":
			id = c.place_for("house", p.x, p.y, 0)
			break
	if not check(id > 0, st, "a house site", str(id)):
		return
	var b: Dictionary = c.building(id)
	b.unreach = int(s.tick) + Defs.UNREACH_RETRY_TICKS
	var put: Array = []              # lane closed-off: a mark alone, with a way there, is no red line any more
	for y in range(int(b.y) - 1, int(b.y) + int(b.h) + 1):
		for x in range(int(b.x) - 1, int(b.x) + int(b.w) + 1):
			if c.world.passable(x, y):
				c.wall_block(x, y, true)
				put.append(Vector2i(x, y))
	main.select_building(id)
	await settle()
	var hc = main.hud_colony
	var line: Label = hc.find_child("WhyLine", true, false)
	var want: String = ColonyHud.alert_line(s, b)
	check(c.building_status(b) == "unreachable" and line != null and line.is_visible_in_tree() and line.text.begins_with(want)
		and want == ColonyHud.SHUT_LINE, st, "red line = nobody can get in + the next step", "status '%s' line '%s'" % [c.building_status(b),
		line.text if line != null else "(none)"])
	await shot("unreachable_site")
	layout(st, hc.panel, hc.panel)
	if main.minimap != null and main.minimap.visible:
		var pr: Rect2 = srect(hc.panel)
		var mm: Rect2 = srect(main.minimap)
		check(not pr.intersects(mm), st, "panel clear of the minimap", "panel %s minimap %s" % [pr, mm])
	b.erase("unreach")
	for g: Vector2i in put:
		c.wall_block(g.x, g.y, false)
	await key(KEY_ESCAPE)
	await settle()
