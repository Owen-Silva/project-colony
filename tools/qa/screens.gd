extends SceneTree
## Q2-lite screenshots: every screen of the game at 1280x720, 1366x768 and 1920x1080, for one world per run.
## Driven by real input where it is cheap (title clicks, menu keys 1-9, E/M/R/Tab/T/V/B/P/Esc, More rows, the pause
## menu's buttons, the command-mode area drag + right click); a few things are opened directly and say so in the log
## ("direct"): the storage screen (main.open_storage), the building / automation panel (main.select_building), the
## stage 1 building site (colony.place + debug_complete) and the stage 3 fast-forward (S3Player steps main's sim).
##
## Worlds (--world=):
##   s1       stage 1 survival: a new Chill world, seed 7, created through the title, shot by day
##   s3       stage 3: a new Chill world, seed 1, created through the title, then tests/test_stage3_pacing.gd S3Player
##            plays it IN-PROCESS on main's own sim (many ticks a frame) until a powered machine shop makes parts,
##            + 2 game min hands-off, then the view settles and it is shot by day
##   sandbox  Create New World > World type Sandbox > Developed town (Instant build default)
##
## Run (windowed, a real renderer; cloud: tools/qa/cloud_screens.sh):
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/screens.gd -- \
##       --world=s1 --out=qa_out/screens_s1 [--res=1280x720,1366x768,1920x1080] [--cap=1500] [--s3real=900]
## Output: <out>/<world>_<res>_<nn>_<screen>.png, one `SHOTLOG` line per shot (open screens, the panel's rect vs
## get_viewport_rect(), inside / over the menu bar), `MISSING` lines (screen not available + why), screens.json and
## screens.log, and a final `SCREENS <world> TOTAL: N shots, M missing` line. Never saves outside user:// + out.

const QaLib = preload("res://tools/qa/qa_lib.gd")
const S3P = preload("res://tests/test_stage3_pacing.gd")
const TB = preload("res://tests/test_balance.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Orders = preload("res://sim/orders.gd")
const SimScript = preload("res://sim/sim.gd")
const ColonyScript = preload("res://sim/colony.gd")

## Fixed shot numbers so the same screen has the same nn at every size and in every world.
const NN := {
	"hud": 0, "m1_build": 1, "m2_command": 2, "m3_map": 3, "m4_people": 4, "m5_tech": 5, "m6_economy": 6,
	"m7_trade": 7, "m8_army": 8, "m9_more": 9, "more_options": 10, "more_save": 11, "more_controls": 12,
	"more_console": 13, "more_overview": 14, "build_picker_E": 15, "pause": 16, "pause_options": 17,
	"storage": 18, "building_panel": 19, "automation_panel": 20, "map_power": 21, "waypoint_dialog": 22,
	"map_fog_waypoint": 23, "map_zoomed_out": 24, "command_area": 25, "command_area_menu": 26,
}

var qa
var main
var out := "qa_out/screens"
var world := "s1"
var resolutions: Array = [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]
var cap_s := 1500.0
var s3_real := 900.0          # real-second cap on the stage 3 fast-forward
var s3_game_min := 150.0      # game-minute cap on it
var res := ""
var rows: Array = []
var missing: Array = []
var s3_info := {}
var _finished := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--world="):
			world = a.substr(8)
		elif a.begins_with("--cap="):
			cap_s = a.substr(6).to_float()
		elif a.begins_with("--s3real="):
			s3_real = a.substr(9).to_float()
		elif a.begins_with("--s3min="):
			s3_game_min = a.substr(8).to_float()
		elif a.begins_with("--res="):
			resolutions = []
			for r in a.substr(6).split(",", false):
				var p := r.split("x")
				if p.size() == 2:
					resolutions.append(Vector2i(p[0].to_int(), p[1].to_int()))
	if not out.begins_with("user://") and not out.begins_with("res://") and not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	create_timer(cap_s, true, false, true).timeout.connect(func(): _finish("CAP: still running after %d s" % int(cap_s)))
	_run.call_deferred()

func _finish(why: String) -> void:
	if _finished:
		return
	_finished = true
	qa.say("SCREENS", "%s TOTAL: %d shots, %d missing (%s)" % [world, rows.size(), missing.size(), why])
	qa.save_json("screens.json", {"world": world, "why": why, "shots": rows, "missing": missing, "s3": s3_info,
		"cursor_fallbacks": qa.cursor_fallbacks, "real_s": qa.real_s()})
	qa.save_text("screens.log", "\n".join(qa.log_lines) + "\n")
	quit(0 if why == "done" else 2)

# --- Run -----------------------------------------------------------------------------------------------

func _run() -> void:
	res = "title"
	await qa.wait(1.0)
	match world:
		"s1":
			await _create("QA Stage1", "7", false)
		"s3":
			await _create("QA Stage3", "1", false)
		"sandbox":
			await _create("QA Sandbox", "7", true)
		_:
			_finish("unknown --world=%s" % world)
			return
	if not main.playing:
		_finish("world did not start")
		return
	await qa.wait(2.0)
	if world == "s3":
		await _stage3()
	for r: Vector2i in resolutions:
		if _finished:
			return
		res = "%dx%d" % [r.x, r.y]
		await qa.set_window(r)
		await qa.wait(0.8)
		await _day()
		await _all_shots()
	_finish("done")

# --- World creation (title, real clicks) ----------------------------------------------------------------

func _create(wname: String, seed_text: String, sandbox: bool) -> void:
	await qa.until(func(): return main.title != null and main.title.visible, 15.0)
	await qa.shot("%s_title" % world)
	var sp: Button = qa.button("Singleplayer")
	if sp != null:
		await qa.click(sp)
		await qa.until(func(): return main.title.current_page() == "worlds", 5.0)
	var cnw := qa.node("CreateNewWorld") as Control
	if cnw != null:
		await qa.click(cnw)
		await qa.until(func(): return main.title.current_page() == "create", 5.0)
	var wn := qa.node("WorldName") as LineEdit
	var sd := qa.node("Seed") as LineEdit
	var create := qa.node("Create") as Control
	if wn == null or sd == null or create == null:
		qa.say("NOTE", "title by real input failed (page %s): create_from_form (direct)" % main.title.current_page())
		main.title.create_from_form(wname, seed_text, 1, "", "sandbox" if sandbox else "survival", "town", true)
		await qa.until(func(): return bool(main.playing), 60.0)
		return
	await qa.fill(wn, wname)
	await qa.fill(sd, seed_text)
	if sandbox:
		var ty := qa.node("Type_Sandbox") as Control
		if ty != null:
			await qa.click(ty)
			await qa.frames(3)
		var st := qa.node("Start_Developedtown") as Control
		if st != null:
			await qa.click(st)
			await qa.frames(3)
		qa.say("NOTE", "sandbox rows: type button %s start button %s" % [ty != null, st != null])
	var chill := qa.node("Diff_Chill") as Button
	if chill != null:
		await qa.click(chill)
	await qa.shot("%s_title_create" % world)
	await qa.click(create)
	var ok: bool = await qa.until(func(): return bool(main.playing), 90.0)
	qa.say("WORLD", "%s created by real clicks: playing %s seed %s sandbox %s" % [world, ok, str(main.sim.seed) if ok else "-",
		str(main.sim.colony.sandbox) if ok else "-"])

## Daylight for the pictures: `/time set day` typed into the console (real keys) when it is night.
func _day() -> void:
	if not main.sim.is_night():
		return
	await _clear()
	await qa.tap(KEY_T)
	if await qa.until(func(): return main.console.is_open(), 2.0):
		await qa.type_text("/time set day")
		await qa.tap(KEY_ENTER)
		await qa.wait(1.0)
	qa.say("NOTE", "night -> /time set day: night now %s" % main.sim.is_night())
	await _clear()

# --- Stage 3: S3Player on main's sim ------------------------------------------------------------------

func _stage3() -> void:
	var t0 := Time.get_ticks_msec()
	var p = S3P.S3Player.new(1, Defs.Difficulty.CHILL)
	ColonyScript.prof_on = false
	SimScript.prof_on = false
	p.s = main.sim
	p._pop = main.sim.colony.population()
	p.path = null
	p.dir = Vector2i.ZERO
	p.gathering = false
	p.target = Vector2i(-1, -1)
	p.reach_tick = -(1 << 40)
	var s = main.sim
	var chunk: int = TB.THINK_TICKS * 3
	var cap_tick: int = s.tick + int(s3_game_min * 1800)
	var next_log := 0
	qa.say("S3", "fast-forward start: tick %d, chunk %d ticks a frame, caps %.0f game min / %.0f real s" % [s.tick, chunk, s3_game_min, s3_real])
	while not p.first.has("parts") and s.tick < cap_tick and (Time.get_ticks_msec() - t0) < s3_real * 1000.0 and not s.game_over:
		p.run(chunk, "parts")
		await process_frame
		if s.tick >= next_log:
			next_log = s.tick + 1800 * 10
			qa.say("S3", "tick %d (%.1f game min) real %.0f s, pop %d, milestones %s" % [s.tick, s.tick / 1800.0,
				(Time.get_ticks_msec() - t0) / 1000.0, s.colony.population(), p.first.keys()])
	var got_parts: bool = p.first.has("parts")
	if got_parts:
		p.hands_off = true
		if s.colony.tech.rule_unlocked("logistics"):
			s.enqueue(Commands.auto_assign(s.tick, true))
		var end_tick: int = s.tick + 1800 * 2
		while s.tick < end_tick and (Time.get_ticks_msec() - t0) < (s3_real + 120.0) * 1000.0:
			p.run(chunk, "")
			await process_frame
	if not got_parts:
		await _s3_finish(p, t0)
	# Hand the hero back: stop the brain's move / attack, then let the view catch up at normal speed.
	s.enqueue(Commands.move(s.tick, 0, 0))
	s.enqueue(Commands.attack(s.tick, false))
	await qa.wait(4.0)
	var kinds := {}
	for b in s.colony.buildings:
		if b.done:
			kinds[b.kind] = int(kinds.get(b.kind, 0)) + 1
	var powered := 0
	for b in s.colony.buildings:
		if b.kind == "machine_shop" and int(b.get("pw", 0)) > 0:
			powered += 1
	s3_info = {"real_s": (Time.get_ticks_msec() - t0) / 1000.0, "game_min": s.tick / 1800.0, "parts": got_parts,
		"milestones": p.first.keys(), "produced_parts": int(s.colony.produced[Defs.Res.PARTS]), "powered_shops": powered,
		"buildings": kinds, "pop": s.colony.population(), "techs_done": str(s.colony.tech.get("done")) if s.colony.tech.get("done") != null else "?"}
	qa.say("S3", "fast-forward end: %s" % JSON.stringify(s3_info))

## The S3Player did not get a powered machine shop within the cap: finish stage 3 by the DEBUG path (said in the log
## and in screens.json "s3.debug"): a power pole next to the coal generator and a machine shop next to the pole,
## placed and finished directly (colony.place + debug_complete), staffed, then 3 more game minutes of the player.
func _s3_finish(p, t0: int) -> void:
	var s = main.sim
	var c = s.colony
	var debug: Array = []
	var gen := _find_done(["coal_generator", "wind_turbine"])
	if gen.is_empty():
		qa.say("S3", "DEBUG finish impossible: no generator built")
		s3_info["debug"] = "none: no generator"
		return
	var gc := Vector2i(int(gen.x) + int(gen.w) / 2, int(gen.y) + int(gen.h) / 2)
	var pole := _find_done(["power_pole"])
	if pole.is_empty():
		pole = _place_near(c, "power_pole", gc, 2, 6)
		if not pole.is_empty():
			debug.append("power_pole #%d at %d,%d" % [pole.id, pole.x, pole.y])
	var shop := _find_done(["machine_shop"])
	if shop.is_empty() and not pole.is_empty():
		shop = _place_near(c, "machine_shop", Vector2i(int(pole.x), int(pole.y)), 2, 6)
		if not shop.is_empty():
			debug.append("machine_shop #%d at %d,%d" % [shop.id, shop.x, shop.y])
	if not shop.is_empty():
		s.enqueue(Commands.set_workers(s.tick, int(shop.id), int(Defs.bdef("machine_shop").get("workers", 2))))
	if c.get("power") != null and c.power.has_method("refresh"):
		c.power.refresh(c)
	var end_tick: int = s.tick + 1800 * 3
	while s.tick < end_tick:
		p.run(TB.THINK_TICKS * 3, "")
		await process_frame
	s3_info["debug"] = debug
	qa.say("S3", "DEBUG finish: %s; shop pw %s, parts produced %d" % [debug, shop.get("pw", "-") if not shop.is_empty() else "-",
		int(c.produced[Defs.Res.PARTS])])

func _place_near(c, kind: String, at: Vector2i, r0: int, r1: int) -> Dictionary:
	for r in range(r0, r1 + 1):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				for t in [Vector2i(at.x + dx, at.y + dy), Vector2i(at.x + dy, at.y + dx)]:
					if main.sim.placement_error(kind, t.x, t.y) == "":
						var id: int = c.place(kind, t.x, t.y)
						if id != 0:
							c.debug_complete(id)
							var nb = c.building(id)
							return nb if nb != null else {}
	return {}

# --- Shots ----------------------------------------------------------------------------------------------

func _vp() -> Rect2:
	return root.get_visible_rect()

func _center() -> Vector2:
	return _vp().size * 0.5

## Names of everything open (for the log).
func _open_list() -> String:
	var o: Array = []
	if main.console.is_open(): o.append("console")
	if main.inventory.is_open(): o.append("build")
	if main.tech_screen.is_open(): o.append("tech")
	if main.overview.is_open(): o.append("people")
	if main.storage_screen.is_open(): o.append("storage")
	if main.trade_screen != null and main.trade_screen.is_open(): o.append("trade")
	var ec = main.get("econ_screen")
	if ec != null and ec.has_method("is_open") and ec.is_open(): o.append("economy")
	if main.hud.panel.visible: o.append("pause")
	if main.hud.options != null and main.hud.options.visible: o.append("options")
	if main.map_view.visible: o.append("map")
	if main.menu_bar.more_open(): o.append("more")
	if main.menu_bar.hint_box.visible: o.append("hint('%s')" % main.menu_bar.hint_label.text)
	if main.command != null and main.command.is_active(): o.append("command")
	if main.wp_dialog != null and main.wp_dialog.is_open(): o.append("waypoint_dialog")
	if main.selection != null and main.selection.menu_open(): o.append("area_menu")
	if main.selected_id != 0: o.append("panel#%d" % main.selected_id)
	if main.hud_survival.help.visible: o.append("controls_card")
	return ",".join(o) if not o.is_empty() else "none"

static func _r(r: Rect2) -> String:
	return "(%d,%d %dx%d)" % [r.position.x, r.position.y, r.size.x, r.size.y]

## Saves the shot and logs it with the panel's rect vs the viewport (and the menu bar).
func _shot(id: String, panel: Control, note := "") -> void:
	var name := "%s_%s_%02d_%s" % [world, res, int(NN.get(id, 99)), id]
	var fname: String = await qa.shot(name)
	var vp := _vp()
	var row := {"file": fname, "world": world, "res": res, "screen": id, "open": _open_list(), "note": note,
		"vp": "%dx%d" % [vp.size.x, vp.size.y]}
	var line := "SHOTLOG %s open=[%s] vp=%dx%d" % [fname, row.open, vp.size.x, vp.size.y]
	if panel != null and is_instance_valid(panel) and panel.is_visible_in_tree():
		var r: Rect2 = QaLib.rect_of(panel)
		var inside := vp.grow(1.0).encloses(r)
		var bar: Rect2 = QaLib.rect_of(main.menu_bar.bar)
		var over_bar: bool = r.intersects(bar) and panel != main.menu_bar.bar
		row.merge({"panel": String(panel.name), "rect": _r(r), "inside": inside, "over_bar": over_bar, "bar": _r(bar)})
		line += " panel=%s rect=%s inside=%s over_bar=%s bar=%s" % [panel.name, _r(r), inside, over_bar, _r(bar)]
	elif panel != null:
		row["panel"] = "not visible"
		line += " panel=%s NOT VISIBLE" % panel.name
	if note != "":
		line += " note=" + note
	rows.append(row)
	print(line)
	qa.log_lines.append(line)

func _missing(id: String, why: String) -> void:
	missing.append({"res": res, "screen": id, "why": why})
	var line := "MISSING %s %s %s: %s" % [world, res, id, why]
	print(line)
	qa.log_lines.append(line)

## Everything shut: Esc through the stack, command mode, the controls card.
func _clear() -> void:
	for i in 8:
		if main.command != null and main.command.is_active():
			await qa.tap(KEY_ESCAPE)
			await qa.frames(2)
			continue
		if main.wp_dialog != null and main.wp_dialog.is_open():
			await qa.tap(KEY_ESCAPE)
			await qa.frames(2)
			continue
		break
	if main.command != null and main.command.is_active():
		main.command.leave(true)
	await qa.esc_clear(8)
	# Lane ui-follow item 12: qa._anything_open() does not count the colony overview or the citizens screens
	# (People / Government), so one left by More > Overview survived _clear and the pause shot's Esc closed it
	# instead of pausing ('Esc did not open the pause menu' at 2560). Close them directly (main.escape order): a
	# tapped Esc here opened the pause menu after the People shot (05_m5_tech then shot with [pause] up).
	for i in 4:
		if not _screen_left():
			break
		var cu = main.get("cit_ui")
		if main.overview.is_open():
			main.overview.close()
		elif cu != null:
			cu.escape()
		await qa.frames(2)
	if main.hud_survival.help.visible:
		if main.hud_survival.help_close != null and main.hud_survival.help_close.is_visible_in_tree():
			await qa.click(main.hud_survival.help_close)
		else:
			main.hud_survival.close_help()
	await _park()                                # cursor off any panel, off any tooltip, off the world
	await qa.frames(3)

## polish-1210: the old park spot (centre, 30% up) now lands on the resource bar's Colonists line, so its tooltip
## stood in later shots (and elsewhere a building's world-hover tip). Park on a 10x10 invisible blocker in the
## bottom-right corner instead: a hovered control with no tooltip, so no GUI tip and no world-hover tip.
var _parker: Control = null
func _park() -> void:
	if _parker == null or not is_instance_valid(_parker):
		var cl := CanvasLayer.new()
		cl.name = "QaCursorPark"
		cl.layer = 128
		main.add_child(cl)
		_parker = Control.new()
		_parker.mouse_filter = Control.MOUSE_FILTER_STOP
		cl.add_child(_parker)
		_parker.size = Vector2(10, 10)
	_parker.position = _vp().size - Vector2(10, 10)   # re-placed every park: the resolution changes between passes
	await qa.point(_parker.position + Vector2(5, 5))

## Which main.escape layer the next Esc will close (for the pause shot's note).
func _esc_layer() -> String:
	if main.selected_id != 0:
		return "selected %d" % main.selected_id
	if main.map_view.visible:
		return "map"
	if main.command != null and main.command.is_active():
		return "command"
	if main.build_mode != null and main.build_mode.get("active") == true:
		return "build mode"
	if main.hud_survival.help.visible:
		return "help"
	if _screen_left():
		return "overview/citizens"
	return "selection or unknown"

func _screen_left() -> bool:
	var cu = main.get("cit_ui")
	return main.overview.is_open() or (cu != null and ((cu.people != null and cu.people.is_open()) \
		or (cu.gov != null and (cu.gov.is_open() or cu.gov.picker_open()))))

## A menu-bar slot by its key: open, wait, shot (the screen's panel or the hint bubble), close.
func _slot(i: int, id: String, panel_of: Callable, settle := 0.4) -> void:
	await _clear()
	await qa.tap((KEY_0 + i) as Key)
	await qa.until(func(): return main.menu_bar.open_index() == i - 1 or main.menu_bar.hint_box.visible or main.menu_bar.more_open(), 2.0)
	await qa.wait(settle)
	var p: Control = null
	if main.menu_bar.hint_box.visible and main.menu_bar.open_index() != i - 1:
		p = main.menu_bar.hint_box
	else:
		p = panel_of.call()
	await _shot(id, p, "key %d" % i)

func _all_shots() -> void:
	await _clear()
	await qa.wait(0.5)
	await _shot("hud", main.menu_bar.bar)
	var cm = main.command
	await _slot(1, "m1_build", func(): return main.inventory.panel)
	await _slot(2, "m2_command", func(): return cm.card if cm != null else null, 1.2)
	await _slot(3, "m3_map", func(): return main.map_view, 0.8)
	await _slot(4, "m4_people", func(): return main.overview.panel)
	_families_rect()
	await _slot(5, "m5_tech", func(): return main.tech_screen.panel)
	await _slot(6, "m6_economy", _member_panel.bind("econ_screen"))
	await _slot(7, "m7_trade", func(): return main.trade_screen.panel)
	await _slot(8, "m8_army", _member_panel.bind("army_screen"))
	await _slot(9, "m9_more", func(): return main.menu_bar.more)
	await _more_rows()
	# Build picker by E
	await _clear()
	await qa.tap(KEY_E)
	await qa.until(func(): return main.inventory.is_open(), 2.0)
	await qa.wait(0.3)
	await _shot("build_picker_E", main.inventory.panel, "key E")
	await _pause()
	await _storage()
	await _building_panels()
	await _map_screens()
	await _command_area()
	await _clear()

func _member_panel(member: String) -> Control:
	var m = main.get(member)
	return m.get("panel") as Control if m != null else null

func _families_rect() -> void:
	if not main.overview.is_open():
		await qa.tap(KEY_TAB)
		await qa.until(func(): return main.overview.is_open(), 2.0)
	var fam: Control = null
	for n in main.overview.panel.find_children("*", "Control", true, false):
		var sc = n.get_script()
		if sc != null and String(sc.resource_path).ends_with("families_panel.gd"):
			fam = n
			break
	if fam == null:
		qa.say("FAMILIES", "%s no families card in People" % res)
	else:
		var r: Rect2 = QaLib.rect_of(fam)
		qa.say("FAMILIES", "%s families card visible %s rect %s inside %s (shot m4_people)" % [res, fam.is_visible_in_tree(), _r(r),
			_vp().grow(1.0).encloses(r)])

func _more_click(action: String) -> bool:
	await _clear()
	await qa.tap(KEY_9)
	if not await qa.until(func(): return main.menu_bar.more_open(), 2.0):
		_missing("more_" + action, "More did not open")
		return false
	var b: Control = main.menu_bar.more_buttons.get(action)
	if b == null or not b.is_visible_in_tree():
		_missing("more_" + action, "no visible More row '%s'" % action)
		return false
	await qa.click(b)
	await qa.frames(3)
	return true

func _more_rows() -> void:
	if await _more_click("options"):
		await qa.until(func(): return main.hud.options != null and main.hud.options.visible, 2.0)
		await qa.wait(0.3)
		await _shot("more_options", main.hud.options, "More > Options")
	if await _more_click("save"):
		await qa.until(func(): return String(main.hud._toast) != "", 2.0)
		await qa.wait(0.2)
		await _shot("more_save", null, "toast '%s'" % main.hud._toast)
	if await _more_click("help"):
		await qa.until(func(): return main.hud_survival.help.visible, 2.0)
		await qa.wait(0.3)
		await _shot("more_controls", main.hud_survival.help, "More > Controls")
	if await _more_click("console"):
		await qa.until(func(): return main.console.is_open(), 2.0)
		await qa.wait(0.2)
		await _shot("more_console", main.console.box, "More > Console")
	if await _more_click("overview"):
		# lane ui-follow: with citizens on, More > Overview opens the citizens People screen (main.gd press_menu
		# "people"); the colony overview is one more click, its "Colony overview" button. Take that click so the
		# shot shows what it names.
		var note := "More > Overview"
		var cu = main.get("cit_ui")
		if not await qa.until(func(): return main.overview.is_open(), 1.0) and cu != null and cu.people != null \
				and cu.people.is_open():
			var ov: Control = cu.people.find_child("OpenOverview", true, false)
			if ov != null and ov.is_visible_in_tree():
				await qa.click(ov)
				note = "More > Overview (People) > Colony overview"
		if await qa.until(func(): return main.overview.is_open(), 2.0):
			await qa.wait(0.3)
			await _shot("more_overview", main.overview.panel, note)
		else:
			await _shot("more_overview", null, "%s: the overview did not open" % note)
			_missing("more_overview", "More > Overview did not open the colony overview")

func _pause() -> void:
	await _clear()
	# Lane ui-follow item 12: Esc peels one layer at a time (main.escape: ... selected, map, command, build hand,
	# selection, help, then the pause menu). At 2560 a layer _clear cannot see survived (run 4), so tap again and
	# name what each extra Esc closed in the note; MISSING only if 4 Escs never reach the menu.
	var peeled: Array = []
	var opened := false
	for i in 4:
		var layer := _esc_layer()
		await qa.tap(KEY_ESCAPE)
		if await qa.until(func(): return main.hud.panel.visible, 1.0 if i < 3 else 2.0):
			opened = true
			break
		peeled.append(layer)
	if not opened:
		_missing("pause", "Esc did not open the pause menu (4 Escs closed: %s)" % ", ".join(peeled))
		return
	await qa.wait(0.2)
	var note := "Esc" if peeled.is_empty() else "Esc x%d (first closed: %s)" % [peeled.size() + 1, ", ".join(peeled)]
	if not peeled.is_empty():
		print("SCREENS NOTE pause: %s" % note)
	await _shot("pause", main.hud.panel, note)
	var opt: Button = qa.button("Options", main.hud.panel)
	if opt == null:
		opt = qa.button("Options")
	if opt == null:
		_missing("pause_options", "no Options button in the pause menu")
		return
	await qa.click(opt)
	await qa.until(func(): return main.hud.options != null and main.hud.options.visible, 2.0)
	await qa.wait(0.3)
	await _shot("pause_options", main.hud.options, "pause > Options")

## own: -1 any, 0 public only (own 0), 1 private only (a family's: own != 0).
func _find_done(kinds: Array, own := -1) -> Dictionary:
	for k in kinds:
		for b in main.sim.colony.buildings:
			if b.kind == k and b.done:
				var priv: bool = int(b.get("own", 0)) != 0
				if own == -1 or (own == 1) == priv:
					return b
	return {}

func _storage() -> void:
	await _clear()
	var b := _find_done(["storage", "warehouse", "crate"])
	if b.is_empty():
		_missing("storage", "no storage / warehouse / crate")
		return
	main.open_storage(int(b.id))
	await qa.until(func(): return main.storage_screen.is_open(), 2.0)
	await qa.wait(0.3)
	await _shot("storage", main.storage_screen.panel, "direct open_storage(%s #%d)" % [b.kind, b.id])

## A building with workers (stage 1: a woodcutter placed + finished directly), then one with the automation panel.
func _building_panels() -> void:
	await _clear()
	# polish-1210: this shot shows a family's own building when there is one (the one private line), the next one a
	# public building (the Automation controls); either falls back to any building
	var kinds := ["woodcutter", "sawmill", "quarry", "forager", "farm", "campfire"]
	var b := _find_done(kinds, 1)
	if b.is_empty():
		b = _find_done(kinds)
	if b.is_empty() and world == "s1":
		b = _place_near_hero(["woodcutter", "forager", "campfire"])
	if b.is_empty():
		_missing("building_panel", "no own building")
	else:
		main.select_building(int(b.id))
		await qa.wait(0.5)
		await _shot("building_panel", main.hud_colony.panel, "direct select_building(%s #%d own %d)" % [b.kind, b.id, int(b.get("own", 0))])
	await _clear()
	var mk := ["machine_shop", "smelter", "mine", "generator", "coal_generator", "sawmill", "woodcutter"]
	var m := _find_done(mk, 0)
	if m.is_empty():
		m = _find_done(mk)
	if m.is_empty():
		_missing("automation_panel", "no building that could carry the automation panel")
		return
	main.select_building(int(m.id))
	await qa.wait(0.5)
	var auto = main.hud_colony.auto
	var shown: bool = auto != null and auto is Control and (auto as Control).is_visible_in_tree()
	await _shot("automation_panel", main.hud_colony.panel, "direct select_building(%s #%d own %d) automation shown %s%s" % [m.kind, m.id, int(m.get("own", 0)), shown,
		(" rect " + _r(QaLib.rect_of(auto))) if shown else ""])

func _place_near_hero(kinds: Array) -> Dictionary:
	var c = main.sim.colony
	var h: Vector2i = main.sim.hero_tile()
	for k in kinds:
		for r in range(3, 12):
			for dy in range(-r, r + 1):
				for dx in [-r, r]:
					for t in [Vector2i(h.x + dx, h.y + dy), Vector2i(h.x + dy, h.y + dx)]:
						if main.sim.placement_error(k, t.x, t.y) == "":
							var id: int = c.place(k, t.x, t.y)
							if id != 0:
								c.debug_complete(id)
								qa.say("NOTE", "%s placed + finished directly at %s (#%d)" % [k, t, id])
								var nb = c.building(id)
								return nb if nb != null else {}
	return {}

func _map_screens() -> void:
	# Power overlay on the map (P on the map).
	await _clear()
	await qa.tap(KEY_M)
	if await qa.until(func(): return main.map_view.visible, 2.0):
		await qa.tap(KEY_P)
		await qa.wait(0.6)
		await _shot("map_power", main.map_view, "M then P (power overlay)")
		await qa.tap(KEY_P)
	# Waypoint: B at the hero, name typed, Enter; then the map with fog + the waypoint, then zoomed out.
	await _clear()
	await qa.tap(KEY_B)
	if not await qa.until(func(): return main.wp_dialog != null and main.wp_dialog.is_open(), 2.0):
		_missing("waypoint_dialog", "B did not open the waypoint dialog")
	else:
		await qa.wait(0.3)
		await _shot("waypoint_dialog", main.wp_dialog.panel, "key B")
		await qa.fill(main.wp_dialog.edit, "QA camp")
		# One world is shot at every resolution, so saving each pass piled up identical "QA camp" pins (3-5 in the
		# sandbox shots). Save it once; later passes shoot the same dialog and cancel it (Esc), keeping one.
		if qa.wp_find("QA camp").is_empty():
			await qa.tap(KEY_ENTER)
		else:
			await qa.tap(KEY_ESCAPE)
		await qa.until(func(): return not main.wp_dialog.is_open(), 2.0)
	await _clear()
	await qa.tap(KEY_M)
	if await qa.until(func(): return main.map_view.visible, 2.0):
		await qa.tap(KEY_C)
		await qa.wait(0.6)
		var nwp := 0
		var ex = main.sim.get("explore")
		if ex != null and ex.get("waypoints") != null:
			nwp = ex.waypoints.size()
		await _shot("map_fog_waypoint", main.map_view, "M + C, waypoints %d" % nwp)
		await qa.wheel(_center(), false, 3)
		await qa.wait(0.6)
		await _shot("map_zoomed_out", main.map_view, "wheel down x3")
	else:
		_missing("map_fog_waypoint", "M did not open the map")

const AREA_HALF := Vector2(110, 70)

## lane ui-follow: the screen point nearest the centre whose drag rect (+-AREA_HALF) holds forest to chop, clear of
## the Command card and the screen edges (HUD bars). Falls back to the centre.
func _chop_spot(cm) -> Vector2:
	var col = cm.my_colony()
	if col == null:
		return _center()
	var ex = main.sim.get("explore")
	var vp := _vp()
	var safe := vp.grow(-100.0)
	var card: Rect2 = QaLib.rect_of(cm.card) if cm.card != null and cm.card.is_visible_in_tree() else Rect2()
	var pts: Array = []
	var step := 40.0
	var y := safe.position.y + AREA_HALF.y
	while y <= safe.end.y - AREA_HALF.y:
		var x := safe.position.x + AREA_HALF.x
		while x <= safe.end.x - AREA_HALF.x:
			pts.append(Vector2(x, y))
			x += step
		y += step
	var mid := _center()
	pts.sort_custom(func(a, b): return a.distance_squared_to(mid) < b.distance_squared_to(mid))
	for p in pts:
		var box := Rect2(p - AREA_HALF, AREA_HALF * 2.0)
		if card.size != Vector2.ZERO and card.grow(16.0).intersects(box):
			continue
		var r: Array = cm._rect(main.screen_to_tile(p - AREA_HALF), main.screen_to_tile(p + AREA_HALF))
		if Orders._scan(col, int(r[0]), int(r[1]), int(r[2]), int(r[3]), "chop", ex).size() >= 6:
			return p
	return mid

func _command_area() -> void:
	await _clear()
	var cm = main.command
	if cm == null:
		_missing("command_area", "no command mode on this build")
		return
	await qa.tap(KEY_V)
	if not await qa.until(func(): return cm.is_active(), 2.0):
		_missing("command_area", "V did not enter command mode")
		return
	await qa.wait(1.2)
	await qa.tap(KEY_Z)
	await qa.frames(3)
	# lane ui-follow: the drag used to sit on the screen centre (the camp), where there is nothing to chop, so the
	# sim refused the area ("Nothing to chop in that area") and the right click had no area to open a menu on.
	# Drag over the nearest on-screen patch of forest instead, and wait for the area to exist before the click.
	var c := _chop_spot(cm)
	var orders = cm.my_orders()
	var had: int = orders.areas.size() if orders != null else 0
	await qa.drag(c - AREA_HALF, c + AREA_HALF, MOUSE_BUTTON_LEFT, 10)
	var made: bool = await qa.until(func(): return orders != null and orders.areas.size() > had, 3.0)
	await qa.wait(0.4)
	await _shot("command_area", cm.card, "V, Z, left drag over forest at %s (tool '%s', area made %s)" % [c, cm.tool, made])
	if not made:
		_missing("command_area", "the dragged chop area was not created (areas %d)" % had)
	await qa.tap(KEY_Z)            # disarm the tool so the right click goes to the area
	await qa.frames(2)
	await qa.click(c, MOUSE_BUTTON_RIGHT)
	var ok: bool = await qa.until(func(): return main.selection.menu_open(), 2.0)
	await qa.wait(0.3)
	if ok:
		await _shot("command_area_menu", main.selection.menu.card, "right click on the area")
	else:
		await _shot("command_area_menu", null, "right click: NO area menu opened")
		_missing("command_area_menu", "right click at the area centre opened no menu")
