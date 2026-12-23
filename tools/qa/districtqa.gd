extends SceneTree
## Lane tower2: the tower district tool in the running game (main.tscn), used the way a player uses it: V, the "Tower
## district J" button, real mouse drags, the eraser, the wheel, a click on a building and the button in its panel, M.
## After every drag the sim's painted tiles are compared with the tiles worked out here from the two screen points.
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/districtqa.gd --no-title -- --out=shots --tag=1280x720
## Cloud: tools/qa/cloud_districtqa.sh (both sizes).
## Output: "DISTRICTQA ROW <PASS|FAIL> | <what> | <should> | <got>", then "DISTRICTQA SUMMARY res=.. pass=.. fail=..
## errors=.. shots=..". Exit 0 when fail == 0 and errors == 0.
## Hooks (state set directly): a sandbox town, level 6 taken away and given back, one works raised to L6 and handed to
## a company, the hero moved next to it, the time of day.

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("DISTRICTQA error: %s:%d: %s" % [file, line, why if why != "" else code])

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Commands = preload("res://sim/commands.gd")
const Orders = preload("res://sim/orders.gd")
const Levels = preload("res://sim/levels.gd")
const Growth = preload("res://sim/levels_growth.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const AreaStyle = preload("res://game/area_style.gd")
const DistrictLayer = preload("res://game/district_layer.gd")
const Contract = preload("res://ui/contract.gd")
const LV = preload("res://tests/test_levels_sim.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")

const SEED := 7171

var main
var s
var c
var qa
var out := "shots"
var tag := "x"
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	qa = QaLib.new(self, out)
	qa.main = main
	_run.call_deferred()

# --- Plumbing -----------------------------------------------------------------------------------------------------

func check(ok: bool, what: String, should: String, got: String) -> void:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("DISTRICTQA ROW %s | %s | %s | %s" % ["PASS" if ok else "FAIL", what, should, got.replace("\n", " / ")])

func shot(name: String) -> void:
	await qa.wait(0.3)
	nshot += 1
	await qa.shot("districtqa_%02d_%s_%s" % [nshot, name, tag])

func day() -> void:
	s.day_time = Defs.NIGHT_START / 2

func night() -> void:
	s.day_time = Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2

func painted() -> Dictionary:
	return DistrictLayer.tiles_of(c)

func vp() -> Vector2:
	return root.get_visible_rect().size

func tool_button() -> Button:
	return main.command.buttons[AreaStyle.DISTRICT]

## The open ground nearest to `p` (no panel over it).
func ground(p: Vector2) -> Vector2:
	for r in range(0, 300, 12):
		for d: Vector2 in [Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0), Vector2(-1, -1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1)]:
			var q := p + d * r
			if Rect2(Vector2.ZERO, vp()).grow(-30.0).has_point(q) and qa.ui_at(q) == null:
				return q
	print("DISTRICTQA note: no open ground near %s" % p)
	return p

## Tile keys of the box between the tiles under two screen points, at most AREA_MAX a side, from `a`.
func box(a: Vector2, b: Vector2) -> Dictionary:
	var ta: Vector2i = main.screen_to_tile(a)
	var tb: Vector2i = main.screen_to_tile(b)
	var dx: int = clampi(Defs.wrap_dx(tb.x, ta.x), 1 - Orders.AREA_MAX, Orders.AREA_MAX - 1)
	var dy: int = clampi(tb.y - ta.y, 1 - Orders.AREA_MAX, Orders.AREA_MAX - 1)
	var o := {}
	for y in range(mini(0, dy), maxi(0, dy) + 1):
		for x in range(mini(0, dx), maxi(0, dx) + 1):
			o[Defs.tkey(ta.x + x, ta.y + y)] = 1
	return o

func same(want: Dictionary) -> bool:
	var d := painted()
	return d.size() == want.size() and want.keys().all(func(k): return d.has(k))

## A real drag with a picture while the button is down. Returns the box dragged.
func drag(a: Vector2, b: Vector2, name := "") -> Dictionary:
	await qa.press(a)
	for i in range(1, 9):
		await qa.point(a.lerp(b, i / 8.0))
	await qa.wait(0.2)
	var o := box(a, b)
	if name != "":
		await shot(name)
	await qa.release()
	await qa.wait(0.4)
	return o

func toast_seen(words: String) -> bool:
	return await qa.until(func(): return String(main.hud.toast_text()).contains(words), 2.0)

# --- Run ----------------------------------------------------------------------------------------------------------

func _run() -> void:
	await qa.frames(30)
	s = Sim.new()
	s.new_game(SEED)
	Sandbox.setup_new(s, Sandbox.START_TOWN, true)
	c = s.colony
	c.tech.done.erase("skyscrapers")
	main.prefs.path = "user://districtqa_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	await qa.wait(1.5)
	var chartered: bool = DistrictLayer.Charter.chartered(c)
	check(chartered and c.buildings.size() > 10, "setup", "a chartered town", "%d buildings, charter %s" % [c.buildings.size(), chartered])
	await locked()
	await paint()
	await over_the_cap()
	await panel()
	await big_map()
	print("DISTRICTQA SUMMARY res=%s pass=%d fail=%d errors=%d shots=%d" % [tag, npass, nfail, errs.count, nshot])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

func locked() -> void:
	day()
	await qa.cmd_set(true)
	await qa.tap(KEY_J)
	await qa.wait(0.2)
	check(qa.cmd_on() and not tool_button().is_visible_in_tree() and qa.cmd_tool() == "", "level 6 not researched", "no button, J does nothing",
		"button %s, tool '%s'" % [tool_button().is_visible_in_tree(), qa.cmd_tool()])
	await shot("locked")
	c.tech.done["skyscrapers"] = true
	c.tech.done["arcologies"] = true
	var seen: bool = await qa.until(func(): return tool_button().is_visible_in_tree(), 2.0)
	check(seen, "level 6 researched while the mode is on", "the button appears", str(seen))

func paint() -> void:
	var size := vp()
	var r: Rect2 = QaLib.rect_of(tool_button())
	check(Rect2(Vector2.ZERO, size).encloses(r), "the button", "whole on the screen", str(r))
	await qa.click(tool_button())
	check(qa.cmd_tool() == AreaStyle.DISTRICT and tool_button().button_pressed, "click Tower district", "the tool is held", qa.cmd_tool())
	var a := ground(size * Vector2(0.36, 0.3))
	var b := ground(size * Vector2(0.6, 0.58))
	day()
	await qa.until(func(): return String(main.hud.toast_text()) == "", 12.0)     # the research toast lies over the tag
	var want: Dictionary = await drag(a, b, "drag_day")
	check(want.size() > 20 and same(want), "drag", "the sim's painted tiles are the dragged box", "%d painted, %d dragged" % [painted().size(), want.size()])
	await shot("painted_day")
	# a second box that overlaps the first, dragged backwards
	var a2 := ground(size * Vector2(0.68, 0.66))
	var b2 := ground(size * Vector2(0.52, 0.46))
	want.merge(await drag(a2, b2))
	check(same(want), "a second drag over part of it", "both boxes, each tile once", "%d painted, %d wanted" % [painted().size(), want.size()])
	night()
	await qa.point(ground(size * Vector2(0.3, 0.6)))
	await qa.wait(1.0)
	await shot("painted_night")
	var a3 := ground(size * Vector2(0.3, 0.52))
	await drag(a3, ground(size * Vector2(0.42, 0.68)), "drag_night")
	want.merge(box(a3, ground(size * Vector2(0.42, 0.68))))
	check(same(want), "a drag at night", "three boxes", "%d painted, %d wanted" % [painted().size(), want.size()])
	day()
	await qa.tap(KEY_C)
	check(qa.cmd_tool() == AreaStyle.ERASE and main.command.district.visible, "C, the eraser", "held, the tint still up", "%s, tint %s" % [qa.cmd_tool(), main.command.district.visible])
	var e1 := ground(size * Vector2(0.45, 0.25))
	var gone: Dictionary = await drag(e1, ground(size * Vector2(0.52, 0.5)), "erase_drag_day")
	for k in gone:
		want.erase(k)
	check(same(want), "drag with the eraser", "the dragged box is taken away", "%d painted, %d wanted" % [painted().size(), want.size()])
	var p := ground(size * Vector2(0.58, 0.52))
	var k := Defs.tkey(main.screen_to_tile(p).x, main.screen_to_tile(p).y)
	var had: bool = want.has(k)
	want.erase(k)
	await qa.click(p)
	await qa.wait(0.4)
	check(had and same(want), "click with the eraser", "one tile is taken away", "%d painted, %d wanted, painted before %s" % [painted().size(), want.size(), had])
	await shot("erased_day")
	await qa.tap(KEY_C)
	await qa.wait(0.2)
	check(qa.cmd_tool() == "" and not main.command.district.visible and not main.command.district.is_processing(), "C again", "no tool, no tint", "'%s' tint %s" % [qa.cmd_tool(), main.command.district.visible])

func over_the_cap() -> void:
	var size := vp()
	await qa.wheel(size * 0.5, false, 6)
	await qa.wait(0.6)
	await qa.click(tool_button())
	var px: float = main.zoom * Defs.TILE_PX
	var top := ground(Vector2(size.x * 0.5 - 60.0 * px, maxf(size.y * 0.12, size.y * 0.45 - 32.0 * px)))
	var want := painted().duplicate()
	var b := ground(top + Vector2(58.0 * px, minf(62.0 * px, size.y * 0.62)))
	want.merge(await drag(top, b))
	check(same(want) and want.size() > 2000, "zoomed out, a big box", "painted", "%d painted, %d wanted, zoom %.2f" % [painted().size(), want.size(), main.zoom])
	var n := painted().size()
	var a2 := ground(Vector2(b.x + 4.0 * px, top.y))
	await qa.press(a2)
	var b2 := ground(Vector2(a2.x + 56.0 * px, b.y))
	for i in range(1, 9):
		await qa.point(a2.lerp(b2, i / 8.0))
	await qa.wait(0.2)
	var o := box(a2, b2)
	await shot("too_many_day")
	await qa.release()
	var said: bool = await toast_seen("can cover at most 4096 tiles")
	var why := String(main.hud.toast_text())
	await shot("refused_day")
	var both := want.duplicate()
	both.merge(o)
	check(both.size() > DE.DISTRICT_MAX and said and painted().size() == n and same(want), "a box over the cap", "refused in the sim's words, nothing painted",
		"%d would be painted, '%s', %d -> %d" % [both.size(), why, n, painted().size()])
	night()
	await qa.wait(1.0)
	await shot("zoomed_out_night")
	day()
	await qa.tap(KEY_C)                       # wipe it all with the eraser, in as many drags as it takes
	for i in 12:
		if painted().is_empty():
			break
		var row: float = [0.3, 0.55, 0.75][i % 3]
		var col: float = [0.12, 0.38, 0.62, 0.85][i / 3]
		var from := ground(Vector2(size.x * col, size.y * (row - 0.22)))
		await drag(from, ground(from + Vector2(size.x * 0.34, size.y * 0.42)))
	check(painted().is_empty(), "erase all of it", "nothing painted", "%d left" % painted().size())
	await qa.tap(KEY_C)
	await qa.cmd_set(false)

## A drag with the eraser over every painted tile that is on the screen (its corners on open ground).
func wipe() -> void:
	var lo := Vector2.INF
	var hi := -Vector2.INF
	for k in painted():
		var p: Vector2 = main.tile_to_screen(Defs.key_tile(int(k)))
		lo = lo.min(p)
		hi = hi.max(p)
	var from := ground(lo - Vector2(24, 24))
	var to := ground(hi + Vector2(24, 24))
	var n := painted().size()
	await drag(from, to)
	print("DISTRICTQA note: wipe %s..%s, dragged %s to %s, tool '%s', zoom %.2f: %d -> %d" % [lo, hi, from, to, qa.cmd_tool(), main.zoom, n, painted().size()])

## A works raised to L6 whose next level is held back by the district rule.
func _works() -> Dictionary:
	c.tech.sandbox = true
	var all: Array = c.buildings.duplicate()      # a works before a store: a click on a store opens its goods, not its panel
	all.sort_custom(func(x, y) -> bool:
		var sx := int(Contract.is_storage(s, int(x.id)))
		var sy := int(Contract.is_storage(s, int(y.id)))
		return sx < sy or (sx == sy and int(x.id) < int(y.id)))
	for b in all:
		if Growth._homes_like(String(b.kind)) or not Levels.valid_level(String(b.kind), 7) or not b.done:
			continue
		var own := int(b.get("own", 0))
		b["own"] = 0
		while Levels.lv(b) < 6:
			LV._fill(c, b, Levels.lv(b) + 1)
			var e := Levels.apply_upgrade(c, Commands.upgrade(s.tick, int(b.id), Levels.lv(b) + 1))
			if e != "":
				print("DISTRICTQA note: %s stays L%d: %s" % [b.kind, Levels.lv(b), e])
				break
			if b.has("up"):
				Levels.finish_upgrade(c, b)
		b["own"] = own
		if Levels.lv(b) == 6 and String(Growth.desirability(c, b).block) == "no_district":
			return b
	return {}

func panel() -> void:
	s.paused = true
	var b: Dictionary = _works()
	check(not b.is_empty(), "a works at L6", "held back by no_district", str(b.get("kind", "none")))
	if b.is_empty():
		return
	var mid := Vector2i(int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) / 2)
	var firm: bool = int(b.get("own", 0)) == 0
	if firm:
		b["eo"] = 1
	s.enqueue(Commands.cheat(s.tick, "tp", [posmod(int(b.x) + int(b.w) / 2, Defs.WORLD_W), int(b.y) + int(b.h) + 2]))
	s.step()
	s.step()
	await qa.wait(1.5)
	await qa.click(main.tile_to_screen(mid), MOUSE_BUTTON_RIGHT)      # right click opens a building
	await qa.wait(0.4)
	if int(main.selected_id) != int(b.id):
		print("DISTRICTQA note: the click picked %d, not %d (%s): selected directly" % [main.selected_id, b.id, b.kind])
		main.select_building(int(b.id))
		await qa.wait(0.4)
	var lp = main.hud_colony.levels
	var badge = qa.node("LevelBadge")
	if badge != null and not lp.paint_btn.is_visible_in_tree():
		await qa.scroll_into_view(badge)
		await qa.click(badge)
		await qa.wait(0.4)
	var pb: Button = lp.paint_btn
	check(pb.is_visible_in_tree(), "the panel of a held back %s" % b.kind, "the paint button beside the line", str(pb.is_visible_in_tree()))
	if not pb.is_visible_in_tree():
		await shot("panel_bad")
		return
	await qa.scroll_into_view(pb)
	await qa.wait(0.2)
	check(pb.text == "Paint a tower district" and Rect2(Vector2.ZERO, vp()).encloses(QaLib.rect_of(pb)), "its button", "whole on the screen", "%s %s" % [pb.text, QaLib.rect_of(pb)])
	await shot("panel_day")
	await qa.click(pb)
	await qa.wait(0.8)
	check(int(main.selected_id) == 0 and not pb.is_visible_in_tree() and qa.cmd_on() and qa.cmd_tool() == AreaStyle.DISTRICT, "press it",
		"the panel shuts, Command mode with the tool", "selected %d, command %s, tool '%s'" % [main.selected_id, qa.cmd_on(), qa.cmd_tool()])
	if firm:
		b["eo"] = 0
	s.paused = false
	await qa.wait(0.3)
	var at: Vector2 = main.tile_to_screen(mid)
	var want: Dictionary = await drag(ground(at + Vector2(-90, -80)), ground(at + Vector2(90, 80)), "panel_paint_day")
	check(same(want) and painted().has(Defs.tkey(mid.x, mid.y)), "drag over the building", "it stands inside the district", "%d painted, %d dragged" % [painted().size(), want.size()])
	check(String(Growth.desirability(c, b).block) != "no_district", "the sim", "no longer held back by it", "block '%s'" % Growth.desirability(c, b).block)
	await qa.cmd_set(false)
	s.paused = true
	if firm:
		b["eo"] = 1
	main.select_building(int(b.id))
	await qa.wait(0.4)
	check(not pb.is_visible_in_tree(), "its panel now", "no paint button", str(pb.is_visible_in_tree()))
	await shot("panel_inside_day")
	main.deselect()
	if firm:
		b["eo"] = 0
	s.paused = false

func big_map() -> void:
	await qa.cmd_set(true)                    # a district big enough to judge on the map: a real drag, zoomed out
	await qa.wheel(vp() * 0.5, false, 6)
	await qa.wait(0.6)
	await qa.click(tool_button())
	var px: float = main.zoom * Defs.TILE_PX
	var from := ground(vp() * 0.5 - Vector2(22, 24) * px)
	var want := painted().duplicate()
	want.merge(await drag(from, ground(from + Vector2(44, 38) * px)))
	check(same(want) and want.size() > 1000, "a big box for the map", "painted", "%d painted, %d wanted" % [painted().size(), want.size()])
	await qa.cmd_set(false)
	await qa.tap(KEY_M)
	await qa.wait(1.0)
	var d = main.army_overlay.district
	check(main.map_view.visible and d != null and d.is_visible_in_tree(), "M with a district painted", "the tint is on the map", str(d != null and d.is_visible_in_tree()))
	day()
	await shot("map_day")
	for i in 2:                               # one step past the closest leaves the map for the world
		if not main.map_view.at_closest_zoom():
			await qa.wheel(vp() * 0.5, true, 1)
	await qa.wait(0.4)
	check(main.map_view.visible and d.is_visible_in_tree(), "zoom the map in", "still the map, with the tint", "map %s, %.1f px a tile" % [main.map_view.visible, main.map_view.ppt])
	await shot("map_close_day")
	night()
	await qa.wait(1.0)
	await shot("map_close_night")
	day()
	await qa.tap(KEY_M)
	await qa.wait(0.5)
	await qa.cmd_set(true)
	if main.zoom > main.ZOOM_MIN + 0.001:      # leaving the map can land closer in, with part of the box off the screen
		await qa.wheel(vp() * 0.5, false, 1)
		await qa.wait(0.6)
	await qa.tap(KEY_C)
	for i in 4:
		if painted().is_empty():
			break
		await wipe()
	check(painted().is_empty(), "erase it", "nothing painted", "%d left" % painted().size())
	await qa.tap(KEY_C)
	await qa.cmd_set(false)
	await qa.tap(KEY_M)
	await qa.wait(1.0)
	d = main.army_overlay.district
	check(main.map_view.visible and not d.visible and not d.is_processing(), "M with nothing painted", "no tint, nothing running", "visible %s" % d.visible)
	await shot("map_empty_day")
	await qa.tap(KEY_M)
