extends SceneTree
## Lane ui-left: the places it changed, in the running game (main.tscn), opened with real keys and clicks. The rectangle
## checks FAIL on the code before the lane (that is the "before" run); pictures ui_left_<step>_<tag>.png.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/ui_left_qa.gd --no-title -- --out=shots --tag=after_1280x720
## Output: "UILEFT ROW PASS|FAIL|INFO | step | got", "UILEFT SUMMARY tag= pass= fail= errors= shots=".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CmdArmy = preload("res://sim/army/commands_army.gd")
const AS = preload("res://tests/test_army_screen.gd")
const PC = preload("res://tests/test_polish_1210c.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const SEED := 4242
const NEWS := "The town charter is signed. The town's money is the crown. Your families can now earn, spend and save it, and the Economy screen shows where it goes."

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("UILEFT error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var qa
var s
var c
var out := "shots"
var tag := "x"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0}
var nshot := 0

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

func ok(step: String, cond: bool, got) -> bool:
	counts["PASS" if cond else "FAIL"] += 1
	print("UILEFT ROW %s | %s | %s" % ["PASS" if cond else "FAIL", step, str(got).replace("\n", " / ")])
	return cond

func settle() -> void:
	await qa.frames(3)
	await qa.wait(0.6)
	await qa.frames(3)

func shot(name: String) -> void:
	await qa.frames(3)
	nshot += 1
	root.get_texture().get_image().save_png(out.path_join("ui_left_%s_%s.png" % [name, tag]))

func apart(step: String, a: Rect2, b: Rect2) -> void:
	ok(step, a.has_area() and b.has_area() and not a.intersects(b), "%s and %s" % [a, b])

func on_screen(step: String, r: Rect2) -> void:
	ok(step, r.has_area() and root.get_visible_rect().grow(0.5).encloses(r), "%s in %s" % [r, root.get_visible_rect()])

func storm(on: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + (Defs.STORM_WARN / 2 if on else Defs.STORM_WARN * 4)

## Fills the storage; returns the logs there were.
func fill() -> int:
	var had: int = s.colony.stock[Defs.Res.LOGS]
	s.colony.stock[Defs.Res.LOGS] += s.colony.capacity() + 50
	return had

func _run() -> void:
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.frames(30)
	Sim.citizens_new_worlds = true
	s = AS._with_barracks(SEED)[0]
	Sim.citizens_new_worlds = false
	c = s.colony
	c.tech.unlock_all(true)
	for i in 3:
		AS._apply_now(s, [CmdArmy.army_spawn(s.tick, "militia", AD.player_faction(0), posmod(c.home.x + 8 + i, Defs.WORLD_W), c.home.y, 5)])
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.playing = true
	main.set_hand("")
	s.paused = true
	storm(false)
	main.mouse_override = Vector2(4, 4)
	await settle()
	await step_dock()
	await step_desk()
	await step_map()
	await step_army()
	await step_players()
	await step_borders()
	print("UILEFT SUMMARY tag=%s pass=%d fail=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL, errs.count, nshot])
	quit(0)

## 3 and 1: the Build dock beside the resource box, and its Defence rows.
func step_dock() -> void:
	await qa.tap(KEY_1)
	await settle()
	if not ok("1 opens the Build dock", main.build_mode.active, main.build_mode.active):
		return
	for st in [false, true]:
		storm(st)
		await settle()
		var d: Rect2 = main.build_mode.dock.get_global_rect()
		apart("dock and resource box, storm %s" % st, d, main.hud_colony.top_rect())
		apart("dock and clock card, storm %s" % st, d, main.hud_survival.card_rect())
		await shot("dock%s" % ("_storm" if st else ""))
	storm(false)
	var r: Node = main.build_mode.dock.find_child("Row_bunker", true, false)
	if ok("the dock lists the bunker", r != null and (r as Control).visible, r):
		await qa.scroll_into_view(r, 200)
		await settle()
		await shot("dock_defences")
	await qa.tap(KEY_ESCAPE)
	await settle()

## 4 and 5: the Diplomacy desk under the clock card, with and without a storm warning and news.
func step_desk() -> void:
	var ids: Array = s.civs.civ_ids()
	for i in mini(3, ids.size()):
		s.players[0].trade.meet(s, ids[i], "test")
	await qa.tap(KEY_L)
	await settle()
	var desk = main.civ_desk
	if not ok("L opens the desk", desk != null and desk.is_open(), desk):
		return
	for st in [false, true]:
		storm(st)
		for msg in ["3 buildings finished", NEWS]:
			main.hud.toast(msg)
			await qa.wait(0.4)
			await qa.frames(4)
			var nm := "%s%s" % ["storm" if st else "calm", "_long" if msg == NEWS else "_short"]
			var dr: Rect2 = desk.panel.get_global_rect()
			var tr: Rect2 = main.hud.toast_box.get_global_rect()
			apart("desk and clock card, %s" % nm, dr, main.hud_survival.card_rect())
			ok("news whole on the desk or whole off it, %s" % nm, main.hud.toast_box.is_visible_in_tree() and (dr.encloses(tr) or not dr.intersects(tr)), "%s, desk %s" % [tr, dr])
			on_screen("desk, %s" % nm, dr)
			await shot("desk_%s" % nm)
	storm(false)
	var had: int = fill()
	for msg in ["3 buildings finished", NEWS]:
		main.hud.toast(msg)
		await qa.wait(0.4)
		await qa.frames(4)
		var dr: Rect2 = desk.panel.get_global_rect()
		var bn: Rect2 = main.hud_survival.banner_rect()
		ok("no half storage banner over the desk", bn.has_area() and (main.hud_survival.banner.modulate.a == 0.0 or not dr.intersects(bn)), "%s, desk %s" % [bn, dr])
		await shot("desk_full%s" % ("_long" if msg == NEWS else "_short"))
	s.colony.stock[Defs.Res.LOGS] = had
	await qa.tap(KEY_ESCAPE)
	await settle()

## 9 and 2: the map's key card, then the ARMY panel beside an open building panel.
func step_map() -> void:
	await qa.tap(KEY_M)
	await settle()
	main.map_view.center_on(c.home.x, c.home.y)
	await settle()
	await shot("map")
	var b: Dictionary = {}
	for x in c.buildings:
		if x.kind == "barracks":
			b = x
	var at: Vector2 = main.map_view.tile_pos_to_screen(b.x + b.w * 0.5, b.y + b.h * 0.5)
	main.mouse_override = null
	await qa.click(at)
	await settle()
	var bp: Rect2 = main.hud_colony.panel.get_global_rect()
	var amp = main.army_overlay.panel
	var ar := Rect2(amp.global_position, amp.size)
	if ok("a click on the barracks opens its panel", main.hud_colony.panel.is_visible_in_tree(), main.selected_id):
		ok("ARMY panel is up", amp.is_visible_in_tree(), ar)
		apart("ARMY panel and building panel", ar, bp)
		apart("ARMY panel and resource box", ar, main.hud_colony.top_rect())
	await shot("map_army_and_building")
	var had: int = fill()
	await settle()
	ar = Rect2(amp.global_position, amp.size)
	apart("ARMY panel and the storage banner", ar, main.hud_survival.banner_rect())
	apart("ARMY panel and building panel, storage full", ar, main.hud_colony.panel.get_global_rect())
	await shot("map_army_and_building_full")
	c.stock[Defs.Res.LOGS] = had
	main.deselect()
	main.mouse_override = Vector2(4, 4)
	await qa.tap(KEY_M)
	await settle()

## 17 and 1: the recruit list's pictures and the Defences tab.
func step_army() -> void:
	await qa.tap(KEY_8)
	await settle()
	var a = main.army_screen
	if not ok("8 opens the Army screen", a != null and a.is_open(), a):
		return
	main.mouse_override = null
	for t in ["Recruit", "Defences"]:
		await qa.click(a.tab_buttons[a.TABS.find(t)])
		await settle()
		await shot("army_%s" % t.to_lower())
	main.mouse_override = Vector2(4, 4)
	await qa.tap(KEY_ESCAPE)
	await settle()

## 6: the host's Players window with a long guest name.
func step_players() -> void:
	var f := PC.FakeHost.new()
	f.list = [PC._p(0, "Hosty", -1, true, true), PC._p(1, "Maximiliano Wuhl", 523)]
	var p = PlayersPanel.new()
	root.add_child(p)
	p.open(f)
	await settle()
	on_screen("Players window", p.panel.get_global_rect())
	await shot("players")
	p.queue_free()
	await settle()

## The land of two civs of different colours, seen from the world view.
func step_borders() -> void:
	var done := {}
	for sid in s.civs.sets.keys():
		var st: Dictionary = s.civs.sets[sid]
		var cid := int(st.civ)
		var rgb := int(s.civs.civs[cid].color)
		if done.has(rgb) or done.size() >= 2:
			continue
		s.explore.reveal_disc(s.world, int(st.x), int(st.y), int(st.r) + 24)
		var hx := posmod(int(st.x) + int(st.r), Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
		var hy := int(st.y) * Defs.SUB + Defs.SUB / 2
		s.hero_x = hx
		s.prev_x = hx
		s.hero_y = hy
		s.prev_y = hy
		main._set_zoom(0.3)
		await settle()
		await qa.wait(1.5)
		var n := 0
		for col: Color in main.border_layer._cols:
			n += int(col.to_rgba32() >> 8 == rgb)
		ok("civ %d's border is drawn in %06x" % [cid, rgb], n > 0, "%d of %d pieces" % [n, main.border_layer._cols.size()])
		done[rgb] = cid
		await shot("border_%d" % done.size())
