extends SceneTree
## Lane space2: the real game with real keys and clicks as a player who has no colony in this world, and the normal
## game's screens for a before/after check (tools/qa/cloud_no_colony.sh runs it at both sizes on this commit and base).
##   --part=visitor   0 and 1 have colonies, I am 2, a visitor        --part=visitor0  I am 0 and never landed
##   --part=town      one player, a developed town                    --part=two       two colonies, I am 0
##   --out=DIR --tag=NAME. The town parts hide the moving world behind a plain colour, so two runs can be compared.
## Lines: "NC SHOT", "NC TEXT <screen>: every text on it", "NC ERR <step> file:line why" and one "NC SUMMARY".

const QaLib = preload("res://tools/qa/qa_lib.gd")
const AS = preload("res://tests/test_army_screen.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const SEED := 424242
const SKIP := ["quit", "title", "exit", "delete", "load", "fullscreen", "window", "display", "restart", "update"]

class Errs extends Logger:
	var step := "boot"
	var ui := 0
	var in_main := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			if file.ends_with("game/main.gd"):
				in_main += 1
			else:
				ui += 1
			print("NC ERR %s | %s:%d: %s" % [step, file, line, why if why != "" else code])

var main
var qa
var s
var out := "shots"
var tag := "x"
var part := "visitor"
var errs := Errs.new()
var nshot := 0
var pressed := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--part="):
			part = a.substr(7)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func at(step: String) -> void:
	errs.step = step

func settle(n := 25) -> void:
	await qa.frames(n)

func shot(name: String) -> void:
	main.hud._toast_until = 0
	await qa.frames(4)
	await RenderingServer.frame_post_draw
	nshot += 1
	root.get_texture().get_image().save_png(out.path_join("%s_%s_%s.png" % [part, name, tag]))

func _run() -> void:
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.frames(30)
	if part.begins_with("visitor"):
		await visitor()
	else:
		await town()
	print("NC SUMMARY part=%s tag=%s shots=%d buttons=%d script errors %d (main.gd %d)" % [part, tag, nshot, pressed,
		errs.ui, errs.in_main])
	quit(0)

func enter(sim, me: int) -> void:
	s = sim
	main.me_flag = str(me)
	main._attach(s)
	main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.playing = true
	main.set_hand("")
	main.hud_survival.close_help()
	s.storm_t = 0
	s.storm_next = s.tick + Defs.STORM_WARN * 4
	main.mouse_override = Vector2(4, 4)

# --- What is on the screen ------------------------------------------------------------------------------------------

func all_buttons() -> Array:
	var l: Array = []
	for b in root.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and not b.disabled and not main.menu_bar.is_ancestor_of(b):
			l.append(b)
	return l

## Texts of the visible labels and buttons that were not there before.
func texts(had: Dictionary) -> String:
	var l: Array = []
	for n in root.find_children("*", "Control", true, false):
		if (n is Label or n is Button) and n.is_visible_in_tree() and not had.has(n.get_instance_id()) and n.text != "":
			l.append(String(n.text).replace("\n", " / ") + ("" if not (n is Button) else (" [off]" if n.disabled else " [btn]")))
	return " | ".join(l).left(1500)

func seen() -> Dictionary:
	var d := {}
	for n in root.find_children("*", "Control", true, false):
		if n.is_visible_in_tree():
			d[n.get_instance_id()] = true
	return d

func name_of(b) -> String:
	return String(b.text) if b is Button and b.text != "" else (String(b.tooltip_text) if b.tooltip_text != "" else String(b.name))

## Every screen shut with real Esc presses (esc_clear knows only the windows main._modal counts).
func clear() -> void:
	for i in 4:
		if not (main.cit_ui.people.is_open() or main.cit_ui.gov.is_open() or main.overview.is_open()):
			break
		await qa.tap(KEY_ESCAPE)
		await qa.frames(2)
	await qa.esc_clear()

## Opens a screen with `open`, takes its picture, prints its texts, then clicks every button it brought.
func screen(name: String, open: Callable, press := true) -> void:
	at(name)
	await clear()
	await settle(6)
	var had := seen()
	await open.call()
	await settle()
	await shot(name)
	print("NC TEXT %s: %s" % [name, texts(had)])
	if not press:
		await clear()
		return
	var todo: Array = all_buttons().filter(func(b): return not had.has(b.get_instance_id()))
	for b in todo.slice(0, 60):
		if not is_instance_valid(b):
			continue
		var nm := name_of(b)
		if SKIP.any(func(w): return nm.to_lower().contains(w)):
			continue
		if not b.is_visible_in_tree():
			await clear()
			await open.call()
			await settle(8)
			if not is_instance_valid(b) or not b.is_visible_in_tree():
				continue
		if not root.get_visible_rect().has_point(b.get_global_rect().get_center()):
			continue
		at("%s > %s" % [name, nm.left(30)])
		pressed += 1
		await qa.click(b)
		await qa.frames(4)
	at(name)
	await clear()
	await settle(6)

func slot(i: int) -> void:
	await qa.click_menu_slot(i)

# --- The visitor ------------------------------------------------------------------------------------------------------

func visitor() -> void:
	var kit = load("res://tests/test_no_colony_screens.gd")
	var me := 2 if part == "visitor" else 0
	at("world")
	enter(kit.world_a() if me == 2 else kit.world_b(), me)
	at("hud")
	await settle(120)
	var none := {}
	await shot("hud")
	print("NC TEXT hud: %s" % texts(none))
	await walk_about()
	for i in range(1, 9):
		await screen("slot%d" % i, slot.bind(i))
	await more()
	await screen("pack", func(): await qa.tap(KEY_E))
	await screen("wp", func(): await qa.tap(KEY_B))
	await screen("desk", func(): await qa.tap(KEY_L))
	await screen("console", func(): await qa.tap(KEY_T))
	await screen("helper", func(): await qa.tap(KEY_F4))
	await keys()
	await map()
	await mp(kit, me)
	main.set_hand("")
	at("sandbox")            # everything unlocked: the locked slots open too
	for p in s.players:
		if p.colony != null:
			p.colony.sandbox = true
	await screen("econ_direct", func(): main.open_econ())
	await screen("trade_direct", func(): main.trade_screen.open(s))
	await screen("army_direct", func(): main.army_screen.open(s))
	await screen("people_direct", func(): main.cit_ui.people.open())
	await screen("gov_direct", func(): main.cit_ui.gov.open())
	at("night")
	await time(0.85)
	print("NC NIGHT %s" % s.is_night_at(load("res://ui/contract.gd").clock_x(s)))
	await shot("night")
	at("play on")
	s.paused = false
	await settle(300)
	await shot("end")

## Sets the clock where the hero stands to part `f` (0..1) of the day, without running the hours between.
func time(f: float) -> void:
	var x: int = load("res://ui/contract.gd").clock_x(s)     # loaded here: the base this driver also runs on has no clock_x
	s.day_time = posmod(s.day_time + int(f * Defs.DAY_TICKS) - s.local_time_at(x), Defs.DAY_TICKS)
	s.storm_next = s.tick + Defs.STORM_WARN * 4
	await settle(20)

func walk_about() -> void:
	at("walk")
	for k in [KEY_D, KEY_S, KEY_A, KEY_W]:
		qa.key(k, true)
		await settle(40)
		qa.key(k, false)
		await settle(4)
	at("clicks in the world")
	var c: Vector2 = root.get_visible_rect().get_center()
	for d in [Vector2(60, 0), Vector2(-90, 40), Vector2(0, -80), Vector2(200, 60), Vector2(-220, -70)]:
		await qa.hold(c + d, 0.2)
		await qa.click(c + d, MOUSE_BUTTON_RIGHT)
		await settle(6)
	at("clicks on a town")
	for p in s.players:
		if p.colony == null:
			continue
		main._set_zoom(1.0)
		var n := 0
		for b in p.colony.buildings:
			var sp: Vector2 = main.tile_to_screen(Vector2i(int(b.x), int(b.y)))
			if root.get_visible_rect().grow(-60).has_point(sp) and n < 6:
				n += 1
				await qa.click(sp)
				await settle(10)
				if n == 1:
					await shot("town_click_%d" % int(p.pid))
				await qa.click(sp, MOUSE_BUTTON_RIGHT)
				await settle(4)
	await clear()
	at("drag select")
	await qa.drag(c - Vector2(200, 120), c + Vector2(200, 120))
	await settle(10)
	await clear()

func more() -> void:
	at("more")
	var had := seen()
	await slot(9)
	await settle(10)
	await shot("more")
	print("NC TEXT more: %s" % texts(had))
	await clear()
	for a in ["options", "help", "overview", "save"]:
		await screen("more_" + a, func(): main._more_action(a), a != "save")

func keys() -> void:
	for k in [KEY_F, KEY_G, KEY_R, KEY_TAB, KEY_O, KEY_O, KEY_N, KEY_N, KEY_V, KEY_V, KEY_F1, KEY_F1, KEY_F3, KEY_F3, KEY_F5,
			KEY_F5, KEY_P, KEY_P, KEY_Y, KEY_Q, KEY_X, KEY_Z, KEY_SPACE, KEY_C, KEY_H, KEY_J, KEY_K, KEY_U, KEY_I, KEY_EQUAL,
			KEY_MINUS, KEY_BRACKETLEFT, KEY_BRACKETRIGHT, KEY_DELETE, KEY_ENTER, KEY_F6, KEY_F7, KEY_F8, KEY_F9]:
		at("key " + OS.get_keycode_string(k))
		await qa.tap(k)
		await settle(8)
	await clear()
	main.hud_hidden = false
	s.paused = false
	at("command mode")
	await qa.tap(KEY_V)
	await settle(10)
	await shot("command")
	var c: Vector2 = root.get_visible_rect().get_center()
	for kind in ["gather", "farm", "mine", "clear", "chop"]:
		var k: Key = QaLib.tool_key(kind)
		if k != KEY_NONE:
			await qa.tap(k)
			await qa.drag(c - Vector2(90, 60), c + Vector2(90, 60))
			await settle(10)
	await clear()
	at("build something")
	main.set_hand("house")
	await settle(10)
	await shot("hand_house")
	await qa.click(c + Vector2(80, 0))
	await settle(10)
	main.set_hand("road")
	await qa.drag(c, c + Vector2(120, 0))
	await settle(10)
	main.set_hand("")
	await clear()

func map() -> void:
	at("map")
	await qa.tap(KEY_M)
	await settle(60)
	var c: Vector2 = root.get_visible_rect().get_center()
	for k in [KEY_P, KEY_P, KEY_H, KEY_B]:
		at("map " + OS.get_keycode_string(k))
		await qa.tap(k)
		await settle(15)
		if k == KEY_P:
			await shot("map_power")
	if main._wp_open():
		await qa.tap(KEY_ESCAPE)
	at("map clicks")
	for d in [Vector2(0, 0), Vector2(50, 20), Vector2(-120, 60)]:
		await qa.click(c + d)
		await settle(6)
		await qa.click(c + d, MOUSE_BUTTON_RIGHT)
		await settle(6)
	await qa.wheel(c, true, 3)
	await qa.wheel(c, false, 5)
	await settle(20)
	at("map C (main.gd)")
	await qa.tap(KEY_C)
	await clear()

## The letters, the desk and the players list, on a stand-in session.
func mp(kit, me: int) -> void:
	at("letters")
	var f = kit.fake_session(s, me)
	var l = kit.LettersUi.new()
	main.add_child(l)
	l.attach(main, f)
	await settle(10)
	l.toggle_mailbox()
	await settle()
	await shot("letters")
	l.escape()
	l.open_deals(-1)
	await settle()
	await shot("deals")
	for b in all_buttons():
		if is_instance_valid(b) and b.is_visible_in_tree() and l.desk.panel.is_ancestor_of(b) \
				and not name_of(b).to_lower().contains("close"):
			at("desk > " + name_of(b).left(30))
			pressed += 1
			await qa.click(b)
			await qa.frames(4)
	at("letters")
	l.escape()
	l.open_write(1)
	await settle()
	await shot("write")
	l.escape()
	l.detach()
	l.queue_free()
	at("players list")
	var pp = load("res://ui/players_panel.gd").new()
	root.add_child(pp)
	pp.open(f)
	await settle()
	await shot("players")
	pp.close()
	pp.queue_free()
	await settle(4)

# --- The normal game --------------------------------------------------------------------------------------------------

func town() -> void:
	at("world")
	Sim.citizens_new_worlds = true
	var sim
	if part == "town":
		sim = AS._with_barracks(4242)[0]
		sim.colony.tech.unlock_all(true)
	else:
		sim = Sim.new()
		sim.new_game(SEED)
		sim.step()
		sim.add_player("Sam", "Free Folk", 1)
		for i in 5:
			sim.step()
	Sim.citizens_new_worlds = false
	enter(sim, 0)
	s.paused = true
	var cl := CanvasLayer.new()       # the world itself moves with real time: hide it, keep every panel
	cl.layer = 2
	var bg := ColorRect.new()
	bg.color = Color(0.3, 0.36, 0.3)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cl.add_child(bg)
	root.add_child(cl)
	at("hud")
	await settle(90)
	await shot("hud")
	for i in range(1, 9):
		await screen("slot%d" % i, slot.bind(i), false)
	await screen("pack", func(): await qa.tap(KEY_E), false)
	await screen("desk", func(): await qa.tap(KEY_L), false)
	for a in ["options", "help", "overview"]:
		await screen("more_" + a, func(): main._more_action(a), false)
	await screen("econ", func(): main.econ_screen.open(s), false)
	await screen("storage", func(): main.open_storage(_store()), false)
	for e in [["army", main.army_screen, func(): main.army_screen.open(s)], ["gov", main.cit_ui.gov, main.cit_ui.gov.open],
			["econ", main.econ_screen, func(): main.econ_screen.open(s)]]:
		await clear()
		at("%s tabs" % e[0])
		(e[2] as Callable).call()
		await settle(10)
		var tabs = e[1].tab_buttons
		var i := 0
		for b in (tabs.values() if tabs is Dictionary else tabs):
			i += 1
			if b.is_visible_in_tree() and not b.disabled:
				b.pressed.emit()
				await settle(12)
				await shot("%s_tab%d" % [e[0], i])
		await clear()
	var kinds := {}
	for b in s.colony.buildings:
		if not kinds.has(b.kind):
			kinds[b.kind] = true
			at("building " + String(b.kind))
			main.select_building(int(b.id))
			await settle(20)
			await shot("bldg_" + String(b.kind))
			main.deselect()
			await settle(4)

func _store() -> int:
	for b in s.colony.buildings:
		if int(Defs.bdef(b.kind).get("store", 0)) > 0:
			return int(b.id)
	return 0
