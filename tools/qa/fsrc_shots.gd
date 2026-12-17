extends SceneTree
## Lane fs-rc (friends build RC): the two UI wording fixes in the real game (main.tscn), a sandbox citizens town
## signed through the real charter controls, at the window size given by --res=WxH (default 1280x720):
##   fsrc_3b_firm_panel     a firm building's panel: the "Status: firm ..." line (fix 3b, ColonyHud.S3_STATUS)
##   fsrc_3a_tip_full       the Build dock tooltip of a row short of stone while the store is full:
##                          "Short: stone 0/N (storage full)" (fix 3a, BuildDock.short_text)
##   fsrc_3a_tip_room       the same with a little room left: "(storage has room for N)"
## Each tooltip shot also has a 2x crop (_zoom). Logs "FSRC SHOT <name>", the panel / tooltip texts as "FSRC ..."
## lines, ends with "FSRC DONE". Run: tools/qa/cloud_fsrc_shots.sh

const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const BuildDock = preload("res://ui/build_dock.gd")

const SEED := 4343

var main
var out := "shots"
var res := Vector2i(1280, 720)
var tag := "1280x720"
var _q: Array = []
var _t := 0.0
var _shots := 0
var _kind := ""

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--res="):
			tag = a.substr(6)
			var p := tag.split("x")
			res = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([0.2, func(): root.get_window().size = res])
	_q.append([3.0, func(): _land()])
	_q.append([3.0, func(): _days(0.3)])
	_q.append([0.1, func(): _charter()])
	_q.append([0.5, func(): _days(2.0)])                # firms form on the handed-over buildings
	_q.append([0.1, func(): _select_firm()])
	_q.append([1.0, func(): _shot("fsrc_3b_firm_panel"); main.deselect()])
	_q.append([1.5, func(): _shot("fsrc_ui_goals")])   # merged fs-fix-ui goal cards (first steps after the charter)
	_q.append([0.3, func(): main.press_menu(main.menus.slot_of("build"))])
	_q.append([1.0, func(): _short_setup(true)])
	_q.append([0.8, func(): _hover()])
	_q.append([1.5, func(): _tip_log("full"); _tip_shot("fsrc_3a_tip_full")])
	_q.append([0.2, func(): _short_setup(false)])
	_q.append([0.8, func(): _hover()])
	_q.append([1.5, func(): _tip_log("room"); _tip_shot("fsrc_3a_tip_room")])
	_q.append([0.2, func(): main.mouse_override = Vector2(-4000, -4000); main.press_menu(main.menus.slot_of("build"))])
	_q.append([0.5, func(): _ko()])
	_q.append([1.5, func(): _shot("fsrc_ui_ko_chill")])   # merged fs-fix-ui KO countdown above the Health + Pack bars
	_q.append([0.3, func(): print("FSRC SHOTS total %d" % _shots); print("FSRC DONE")])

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
	if main.title != null:
		main.title.visible = false
	main.mouse_override = Vector2(-4000, -4000)
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()

func _land() -> void:
	main.prefs.jobs = true
	var meta: Dictionary = main.world_store.create_world("FS RC", SEED, Defs.Difficulty.CHILL, "")
	meta["world_type"] = "sandbox"
	meta["sandbox_start"] = "town"
	meta["instant_build"] = true
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	_boot()
	var s = main.sim
	if UiApi.on(s) and not s.colony.cit.jobs_on:
		HostColony.jobs_after_load(s, true)
	s.paused = true   # QA: the clock moves only through _days
	print("FSRC %s land err='%s' citizens %s buildings %d" % [tag, err, UiApi.on(s), s.colony.buildings.size()])

## A knock-out by day on Chill through the sim's own hurt_hero (the drowning cause the play runs hit by the river).
func _ko() -> void:
	var s = main.sim
	s.hurt_hero(int(s.hero_hp) + 1, "drowning")
	for i in 3:
		s.step()
	print("FSRC %s ko hero_down %d hp %d" % [tag, int(s.hero_down), int(s.hero_hp)])

func _days(f: float) -> void:
	for i in int(Defs.DAY_TICKS * f):
		main.sim.step()

## The charter through the real Town Hall panel controls (Sign, Confirm), as tools/qa/crewwage_shots.gd does.
func _charter() -> void:
	var c = main.sim.colony
	var hid := 0
	for b in c.buildings:
		if String(b.kind) == "town_hall" and b.done:
			hid = int(b.id)
	if c.tech != null:
		c.tech.unlock("civics")
	main.select_building(hid)
	main.hud_colony.charter.press_sign()
	main.hud_colony.charter.press_confirm()
	for i in 3:
		main.sim.step()
	main.deselect()
	print("FSRC charter hall %d chartered %s" % [hid, c.econ != null and c.econ.chartered()])

func _select_firm() -> void:
	var c = main.sim.colony
	var e = c.econ
	var fb = null
	if e != null:
		for row in e.handover_firms():
			var b = c.building(int(row[0]))
			if b != null and b.done and String(c.building_status(b)).begins_with("firm "):
				fb = b
				if c.cit_host.firm_rests(b):
					break
	if fb == null:
		print("FSRC firm none (handover rows %d)" % (e.handover_firms().size() if e != null else -1))
		return
	main.select_building(int(fb.id))
	var st: String = c.building_status(fb)
	var lines: Array = ColonyHud.s3_lines(main.sim, fb, Defs.bdef(fb.kind))
	print("FSRC 3b %s #%d status '%s' panel line %s" % [fb.kind, int(fb.id), st, lines.has("Status: " + st)])

func _dock():
	return root.find_child("BuildDock", true, false)

## Public stone to 0; full = fill the store with logs (econ_room 0), else leave 5 units of room.
func _short_setup(full: bool) -> void:
	var s = main.sim
	var c = s.colony
	var stone := Defs.res_index("stone")
	var logs := Defs.res_index("logs")
	if full:
		if c.cit != null:
			c.stock_take(stone, int(c.cit.public_stock(stone)))
		c.deposit(logs, maxi(0, int(c.storage_free())))
	else:
		c.stock_take(logs, 5)
	var dk = _dock()
	if dk == null:
		print("FSRC dock missing")
		return
	if _kind == "":
		for id in dk.rows:
			if not Defs.BUILDINGS.has(id):   # the Road row has no building def
				continue
			var cost: Array = Defs.bdef(id).get("cost", [])
			if stone < cost.size() and int(cost[stone]) > 0 and not dk.is_locked(id) and (dk.rows[id] as Control).visible:
				_kind = String(id)
				if _kind == "barracks":
					break
	dk.refresh(s)
	if _kind == "":
		print("FSRC no unlocked stone row")
		return
	var row: Control = dk.rows[_kind]
	if dk.scroll != null and dk.scroll.get_child_count() > 0:
		dk.scroll.scroll_vertical = int(row.global_position.y - (dk.scroll.get_child(0) as Control).global_position.y) - 40
	print("FSRC 3a %s row %s room %d free %d short '%s'" % [tag, _kind, int(c.econ_room(stone)), int(c.storage_free()),
		BuildDock.short_text(s, Defs.bdef(_kind).cost)])

func _row_center() -> Vector2:
	var dk = _dock()
	if dk == null or _kind == "":
		return Vector2(-1, -1)
	var r: Control = dk.rows[_kind]
	return r.get_global_rect().get_center()

## A real mouse move onto the row, so Godot opens the row's tooltip after its delay.
func _hover() -> void:
	var p := _row_center()
	if p.x < 0:
		return
	for dx in [-6.0, 0.0]:
		var ev := InputEventMouseMotion.new()
		ev.position = p + Vector2(dx, 0)
		ev.global_position = ev.position
		ev.relative = Vector2(6, 0)
		Input.warp_mouse(ev.position)
		Input.parse_input_event(ev)

func _tip_log(which: String) -> void:
	var dk = _dock()
	if dk == null or _kind == "":
		return
	print("FSRC 3a %s tip %s '%s'" % [tag, which, String((dk.rows[_kind] as Control).tooltip_text).replace("\n", " | ")])

func _tip_shot(name: String) -> void:
	_shot(name)
	var p := _row_center()
	if p.x < 0:
		return
	var img: Image = root.get_texture().get_image()
	var r := Rect2i(Vector2i(int(p.x) - 40, int(p.y) - 60), Vector2i(620, 300)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if r.size.x <= 0 or r.size.y <= 0:
		return
	var sub := img.get_region(r)
	sub.resize(sub.get_width() * 2, sub.get_height() * 2, Image.INTERPOLATE_NEAREST)
	sub.save_png(out.path_join("%s_%s_zoom.png" % [name, tag]))
	print("FSRC SHOT %s_%s_zoom %s" % [name, tag, sub.get_size()])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png(out.path_join("%s_%s.png" % [name, tag]))
	_shots += 1
	print("FSRC SHOT %s_%s %s" % [name, tag, img.get_size()])
