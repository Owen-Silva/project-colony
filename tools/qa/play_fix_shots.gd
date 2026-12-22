extends SceneTree
## Lane play-fix: the small things a new friend trips over, in the real game with real keys and clicks at one window
## size (--size=WxH; the .sh runs 1280x720 and 1920x1080). A sandbox citizens town with wage jobs.
##   load_*      the loading screen while the land bakes        goals     the goal cards with the F slot showing
##   pause       Esc: the key list                              options   Options, the Display drop-down open
##   more        key 9: the More popup clear of the health bar  picker    key E: the header's words
##   low / full  storage nearly full, then full + a toast       why       People: the Why box
##   crew        Government, Works crew: the reasons            tech      the tech tree
##   toast       "Autosaved" with the Home marker at the top edge
## Each row logs "PF ok ..." or "PF FAIL ..."; ends with "PF SUMMARY ok=N fail=N".
## Run: tools/qa/cloud_play_fix_shots.sh

const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const SEED := 4343

var main
var qa
var out := "shots"
var size := Vector2i(1280, 720)
var tag := ""
var _ok := 0
var _fail := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	tag = "_%d" % size.y
	_run.call_deferred()

func _row(cond: bool, what: String) -> void:
	if cond:
		_ok += 1
	else:
		_fail += 1
	print("PF %s %d %s" % ["ok" if cond else "FAIL", size.y, what])

func _shot(name: String) -> void:
	await qa.shot(name + tag)

func _rect(c: Control) -> Rect2:
	return QaLib.rect_of(c)

func _on_screen(c: Control) -> bool:
	return Rect2(Vector2.ZERO, Vector2(size)).grow(1.0).encloses(_rect(c))

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.0)
	await _land()
	await _goals()
	await _pause()
	await _more()
	await _picker()
	await _storage()
	await _why()
	await _crew()
	await _tech()
	await _toast()
	await _knocked_out()
	print("PF SUMMARY %d ok=%d fail=%d" % [size.y, _ok, _fail])
	quit()

func _cover():
	for n in root.find_children("*", "CanvasLayer", true, false):
		if n.get_script() != null and n.get_script().resource_path.ends_with("landing_cover.gd"):
			return n
	return null

func _land() -> void:
	main.prefs.jobs = true
	var meta: Dictionary = main.world_store.create_world("Play fix", SEED, Defs.Difficulty.CHILL, "")
	meta["world_type"] = "sandbox"
	meta["sandbox_start"] = "town"
	meta["instant_build"] = true
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	if main.title != null:
		main.title.visible = false
	_row(err == "", "landed '%s'" % err)
	var seen := 0
	for i in 400:
		await qa.frames(1)
		var c = _cover()
		if c != null and seen < 4 and i % 3 == 0:
			seen += 1
			await _shot("load_%d" % seen)
			print("PF cover label %s bar %s" % [_rect(c.label), _rect(c.bar)])
			_row(_rect(c.label).get_center().distance_to(root.get_visible_rect().get_center()) < 2.0, "the loading words are in the middle")
		if c == null and i > 60:
			break
	_row(seen > 0, "the loading screen was seen (%d shots)" % seen)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var s = main.sim
	if UiApi.on(s) and not s.colony.cit.jobs_on:
		HostColony.jobs_after_load(s, true)
	s.paused = true
	for i in int(Defs.DAY_TICKS * 0.3):
		s.step()
	main.get_node("Alerts").poll()
	await qa.wait(1.5)

func _goals() -> void:
	var sh = main.hud_survival
	if sh.help.visible:
		await _shot("controls")
		await qa.click(sh.help_close)
	_row(not sh.help.visible, "the Controls card closes with its x")
	main.recent = ["crate"]
	main._sync_hand()
	await qa.wait(1.5)
	var u = main.get_node("Alerts").goal_ui
	_row(u != null and u.shown == "strip" and u.offered.size() == 3, "three goal cards beside the F slot (%s)" % (u.shown if u != null else "none"))
	var f: Rect2 = _rect(main.menu_bar.recent_box)
	_row(main.menu_bar.recent_box.is_visible_in_tree(), "the F slot shows %s" % f)
	if u != null:
		_row(not _rect(u.col).intersects(f) and not _rect(u.col).intersects(main.menu_bar.bar_rect()), "cards %s clear of it and the menu bar" % _rect(u.col))
	await _shot("goals")

func _pause() -> void:
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.5)
	_row(main.hud.menu_open(), "Esc opens the pause menu")
	for l in main.hud._menu_keys:
		_row(_on_screen(l), "key column on screen %s" % _rect(l))
	await _shot("pause")
	var o = qa.button("Options")
	if o != null:
		await qa.click(o)
		await qa.wait(0.4)
		var d = qa.node("Display")
		_row(d != null, "Options opens")
		if d != null:
			await qa.click(d)
			await qa.wait(0.4)
			_row(d.get_popup().visible, "the Display list opens")
			await _shot("options")
			await qa.tap(KEY_ESCAPE)
	await qa.wait(0.3)
	_row(await qa.esc_clear(), "Esc closes it all")

func _more() -> void:
	await qa.tap(KEY_9)
	await qa.wait(0.5)
	_row(main.menu_bar.more_open(), "9 opens More")
	var r: Rect2 = _rect(main.menu_bar.more)
	var lay: int = main.menu_bar.more.get_canvas_layer_node().layer
	_row(lay > main.hud_survival.layer, "More %s is drawn over the health bar (layer %d over %d)" % [r, lay, main.hud_survival.layer])
	await _shot("more")
	await qa.esc_clear()

func _picker() -> void:
	await qa.tap(KEY_E)
	await qa.wait(0.6)
	_row(main._modal(), "E opens the Build picker")
	await _shot("picker")
	await qa.esc_clear()

func _storage() -> void:
	var c = main.sim.colony
	var keep: Array = c.stock.duplicate()
	c.stock[0] += maxi(0, int(c.storage_free()) - 3)
	await qa.wait(1.5)
	await _shot("low")
	var gc = main.get_node_or_null("GoalCards")
	var tb: Rect2 = _rect(main.hud.toast_box)
	_row(main.hud.toast_box.visible and gc != null and not tb.intersects(gc.placed), "the storage toast %s is off the goal cards %s" % [tb, gc.placed if gc != null else Rect2()])
	c.stock[0] += maxi(0, int(c.storage_free()))
	main.hud.toast("Saved")
	await qa.wait(1.0)
	await _shot("full")
	for i in keep.size():
		c.stock[i] = keep[i]
	await qa.wait(3.0)

func _why() -> void:
	await qa.tap(KEY_4)
	await qa.wait(0.8)
	var fam: Button = null
	for b in root.find_children("Family_*", "Button", true, false):
		if b.is_visible_in_tree():
			fam = b
			break
	_row(fam != null, "4 opens People with families")
	if fam != null:
		await qa.click(fam)
		await qa.wait(0.6)
		var w = qa.node("Why")
		_row(w != null, "a family's Why box shows")
		if w != null:
			for l in w.find_children("*", "Label", true, false):
				print("PF why | %s" % l.text.replace("\n", " / "))
	await _shot("why")
	var pr: Rect2 = _rect(main.people_screen.panel) if "people_screen" in main else _rect(qa.node("PeoplePanel"))
	_row(root.get_visible_rect().encloses(pr), "the People window %s fits the screen" % pr)
	_row(not pr.intersects(main.hud_colony.menu_bar_rect()), "... and is clear of the menu bar %s" % main.hud_colony.menu_bar_rect())
	await qa.esc_clear()

func _crew() -> void:
	var g = main.cit_ui.gov
	await qa.click_menu_slot(6)
	await qa.wait(0.5)
	if not g.is_open():
		g.open()
		await qa.wait(0.4)
	g.show_tab("crew")
	g.refresh()
	await qa.wait(0.5)
	await _shot("crew")
	var n := 0
	for l in root.find_children("PubWhy_*", "Label", true, false):
		if l.is_visible_in_tree():
			n += 1
			_row(l.get_line_count() <= l.get_visible_line_count() and (l.autowrap_mode != TextServer.AUTOWRAP_OFF or l.get_minimum_size().x <= l.size.x + 1.0 or l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING), "reason fits: %s" % l.text)
	print("PF crew reasons %d" % n)
	var sc = qa.node("PubScroll")
	if sc != null:
		await qa.wheel(_rect(sc).get_center(), false, 12)
		await qa.wait(0.3)
		await _shot("crew_end")
	await qa.esc_clear()

func _tech() -> void:
	await qa.tap(KEY_5)
	await qa.wait(0.8)
	_row(main._modal(), "5 opens the tech tree")
	await _shot("tech")
	for id in ["naval_yards", "shipbuilding_heavy", "radar_aa"]:
		_row(qa.node("Card_" + id) != null, "tech: %s has a card" % id)
	var card = qa.node("Card_shipbuilding_heavy")
	if card != null:
		main.tech_screen.tree_scroll.ensure_control_visible(card)
		await qa.wait(0.3)
		await _shot("tech_navy")
	await qa.esc_clear()

## The hero walks off south until the Home marker sits on the top edge over the toast's place.
func _toast() -> void:
	var s = main.sim
	var y0: int = s.hero_y
	for d in [30, 45, 60]:
		s.hero_y = y0 + d * Defs.SUB
		s.prev_y = s.hero_y
		await qa.wait(1.2)
		main.hud.toast("Autosaved")
		await qa.wait(0.4)
		if not main.wp_markers.mark_rects().is_empty():
			break
	var r: Rect2 = _rect(main.hud.toast_box)
	var marks: Array = main.wp_markers.mark_rects()
	_row(not marks.is_empty(), "the Home marker is on screen (%s)" % [marks])
	for q in marks:
		_row(not r.intersects(q), "the toast %s is clear of the marker %s" % [r, q])
	await _shot("toast")

## A squad and a knocked-out hero: the squad's chip stands above the countdown, not on it.
func _knocked_out() -> void:
	var s = main.sim
	var c = s.colony
	var AS = load("res://tests/test_army_screen.gd")
	var kind: String = load("res://sim/army/barracks.gd").KIND
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000
	c.add_colonists(10)
	var p: Vector2i = AS._spot(c, kind)
	var id: int = c.place(kind, p.x, p.y) if p.x >= 0 else 0
	if id <= 0:
		_row(false, "knock-out: no barracks was placed")
		return
	c.complete(c.building(id))
	main._enqueue_ui_command(load("res://sim/commands.gd").recruit(0, id, "militia", 3))
	await qa.wait(1.5)
	s.hero_down = Defs.HERO_RESPAWN_TICKS
	await qa.wait(1.0)
	var ko: Rect2 = _rect(main.hud_survival.ko_label)
	var strip: Rect2 = _rect(main.squad_chips._row)
	_row(main.hud_survival.ko_label.is_visible_in_tree() and main.squad_chips.root.visible, "knock-out: the countdown and the squad's chip show")
	_row(not strip.intersects(ko), "knock-out: the chip %s is off the countdown %s" % [strip, ko])
	await _shot("knocked_out")
