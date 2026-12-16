extends SceneTree
## v0.2.1 lane crewwage (Owen 12-11: "shouldnt they get paid in money now that the charter isgined", "an easy way to
## fire the people that manage buildings through the menus"): the Works crew tab in the real game (main.tscn) at
## 1280x720, a sandbox citizens town with wage jobs on:
##   cw_1_crew_before    the crew tab before the charter (the meal Pay row)
##   cw_2_crew_after     the crew tab two sunrises after the charter (the money line, no Pay row)
##   cw_3_pub_list       "Running public buildings" with the first row fired ("Stopped: no staff") and a farm running
##   cw_4_econ_budget    the Economy window's Taxes & levers page: the budget with Public wages
##   cw_5_fire_all       just after Fire all (the places Owen set): the "leaving at sunrise, paid one last day" hint
##   cw_5b_fire_all_sun  the next sunrise: the crew is what the running buildings hold
##   cw_6_fire_staff     after Fire all building staff and the next sunrise (0 on the crew, Hire shows again)
## Every shot logs "CW SHOT <name>"; the tab's texts and the sim's numbers log as "CW ..." lines. Ends with "CW DONE".
## Run: tools/qa/cloud_crewwage_shots.sh

const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const FireConfirm = preload("res://ui/fire_confirm.gd")   # simp-b item 8: Fire buttons ask once, fire on the 2nd press
const GovScreen = preload("res://ui/gov_screen.gd")

const SEED := 4343

var main
var out := "shots"
var _q: Array = []
var _t := 0.0
var _shots := 0
var _fired := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([0.2, func(): root.get_window().size = Vector2i(1280, 720)])
	_q.append([3.0, func(): _land(); _place_farm()])
	_q.append([3.0, func(): _days(0.3)])                # the families fill the starting places
	_q.append([0.1, func(): _open_crew()])
	_q.append([0.8, func(): _crew_log("before"); _shot("cw_1_crew_before")])
	_q.append([0.1, func(): _close_gov(); _charter()])
	_q.append([0.5, func(): _sunrise(); _sunrise()])
	_q.append([0.1, func(): _open_crew()])
	_q.append([0.8, func(): _crew_log("after"); _shot("cw_2_crew_after")])
	_q.append([0.1, func(): _fire_one()])
	_q.append([0.8, func(): _crew_log("pub"); _shot("cw_3_pub_list")])
	_q.append([0.1, func(): _close_gov(); _open_econ()])
	_q.append([1.0, func(): _econ_log(); _shot("cw_4_econ_budget")])
	_q.append([0.1, func(): main.econ_screen.close(); _open_crew(); _press("CrewFireAll"); _step(1); _open_crew()])
	_q.append([0.8, func(): _crew_log("fire_all"); _shot("cw_5_fire_all")])
	_q.append([0.1, func(): _sunrise(); _open_crew()])
	_q.append([0.8, func(): _crew_log("fire_all_sun"); _shot("cw_5b_fire_all_sun")])
	_q.append([0.1, func(): _press("PubFireAll"); _step(1); _sunrise(); _open_crew()])
	_q.append([0.8, func(): _crew_log("fire_staff"); _shot("cw_6_fire_staff")])
	_q.append([0.3, func(): print("CW SHOTS total %d" % _shots); print("CW DONE")])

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
	var meta: Dictionary = main.world_store.create_world("Crew wage", SEED, Defs.Difficulty.CHILL, "")
	meta["world_type"] = "sandbox"
	meta["sandbox_start"] = "town"
	meta["instant_build"] = true
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	_boot()
	var s = main.sim
	if UiApi.on(s) and not s.colony.cit.jobs_on:
		HostColony.jobs_after_load(s, true)
	s.paused = true   # QA: the clock moves only through _step / _sunrise
	print("CW land err='%s' citizens %s jobs %s families %d buildings %d" % [err, UiApi.on(s),
		UiApi.on(s) and bool(s.colony.cit.jobs_on), UiApi.family_ids(s).size(), s.colony.buildings.size()])

func _step(n: int) -> void:
	for i in n:
		main.sim.step()

func _days(f: float) -> void:
	_step(int(Defs.DAY_TICKS * f))

func _sunrise() -> void:
	var h = main.sim.colony.cit_host
	var d0: int = int(h.cit_day())
	var guard := 0
	while int(h.cit_day()) == d0 and guard < Defs.DAY_TICKS + 10:
		main.sim.step()
		guard += 1
	print("CW sunrise day %d after %d ticks" % [int(h.cit_day()), guard])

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
	_step(3)
	main.deselect()
	print("CW charter hall %d econ chartered %s crew money %s" % [hid, c.econ != null and c.econ.chartered(),
		bool(c.cit.crew_money())])

func _open_crew() -> void:
	var g = main.cit_ui.gov
	if not g.is_open():
		g.open()
	g.show_tab("crew")
	g.refresh()

func _close_gov() -> void:
	var g = main.cit_ui.gov
	if g.is_open():
		g.close()

func _press(name: String) -> void:
	var g = main.cit_ui.gov
	var b: Button = g.root.find_child(name, true, false)
	print("CW press %s %s" % [name, "ok" if b != null and not b.disabled else "MISSING/DISABLED"])
	if b != null and not b.disabled:
		b.pressed.emit()
		if FireConfirm.armed(b):           # a Fire button asked "Fire all N? Click again": click again
			b.pressed.emit()

## Fire the first running public building's staff (the Fire staff button on its row).
func _fire_one() -> void:
	var rows := UiApi.pub_staff(main.sim)
	for r in rows:
		if int(r.want) > 0:
			_fired = int(r.id)
			break
	if _fired != 0:
		_press("PubFire_%d" % _fired)
		_step(1)
	main.cit_ui.gov.refresh()
	print("CW fired building %d, rows %d" % [_fired, rows.size()])

## A second public building (a farm, 2 jobs) next to the town hall, so the list has a row left running after the first
## row is fired and "Fire all building staff" still has work to do in cw_6.
func _place_farm() -> void:
	var c = main.sim.colony
	var hall = null
	for b in c.buildings:
		if b != null and String(b.kind) == "town_hall":
			hall = b
			break
	var id := 0
	if hall != null:
		for r in range(4, 24):
			for dx in range(-r, r + 1):
				for dy in [-r, r]:
					if id == 0 and c.placement_error("farm", int(hall.x) + dx, int(hall.y) + dy) == "":
						id = int(c.place("farm", int(hall.x) + dx, int(hall.y) + dy))
						if id > 0:
							c.debug_complete(id)
	print("CW farm placed %d (hall %s)" % [id, "yes" if hall != null else "none"])
	# Lane v021-crewsim: a research project chosen, so the research hut can work (with none it stood at 0 of 2: its
	# row's why says "No research chosen"); its School credential then decides who staffs it (the sunrise hires a
	# schooled idle grown-up first after the charter).
	var rid := ""
	for nd in c.tech.nodes():
		var nid := String(nd.get("id", "")) if nd is Dictionary else String(nd)
		if rid == "" and nid != "" and not c.tech.has(nid) and c.tech.set_current(nid) == "":
			rid = nid
	print("CW research chosen '%s'" % rid)

func _crew_log(tag: String) -> void:
	var s = main.sim
	var g = main.cit_ui.gov
	var cr := UiApi.crew(s)
	print("CW %s crew %s" % [tag, str(cr)])
	print("CW %s status '%s'" % [tag, g.crew_status.text])
	print("CW %s cost '%s'" % [tag, g.crew_cost.text])
	print("CW %s hint '%s'" % [tag, g.crew_hint.text if g.crew_hint.visible else ""])
	print("CW %s footer '%s'" % [tag, g.status_label.text])
	print("CW %s pay row visible %s hire visible %s" % [tag, g.crew_pay_ctl[0].is_visible_in_tree() if g.crew_pay_ctl.size() > 0 else "?",
		g.hire_button.is_visible_in_tree()])
	var e = s.colony.econ
	if e != null and e.chartered():
		var wd: Dictionary = e.gov.crew_wage_day()
		var same: bool = g.crew_cost.text == GovScreen.crew_money_text(int(cr.hired), wd.cls, Callable(e.currency, "format"))
		print("CW %s wage %s line==sim %s posts==crew*%d %s" % [tag, str(wd), same, HostColony.ECON_SCALE,
			int(wd.posts) == int(cr.hired) * HostColony.ECON_SCALE])
	for r in UiApi.pub_staff(s):
		var sl: Label = g.root.find_child("PubStaff_%d" % int(r.id), true, false)
		print("CW %s pub %s #%d '%s' (staff %d want %d cap %d) why '%s'" % [tag, String(r.name), int(r.id), sl.text if sl != null else "?",
			int(r.staff), int(r.want), int(r.cap), String(r.get("why", ""))])
	# Lane v021-crewsim: why a public post stays empty (research chosen, who on the crew is free / schooled, the
	# schooled idle grown-ups, the qualified gaps the sunrise hires for).
	var col = s.colony
	var free: Array = []
	for aid in col.cit.crew_ids():
		var a: Dictionary = col.cit_host.cit_agent(int(aid))
		free.append("%d:b%d:s%d" % [int(aid), int(a.get("b", 0)), int(col.cit.jobs.sk.has_cred(int(aid), DC.CRED_SCHOOL))])
	var sch := 0
	for aid in col.cit_host.cit_idle_adults():
		if col.cit.jobs.sk.has_cred(int(aid), DC.CRED_SCHOOL):
			sch += 1
	print("CW %s research '%s' crew %s places %d keep %d idle %d schooled_idle %d gaps %s" % [tag, col.tech.current, str(free),
		col.cit.crew_places(), col.cit_host.staff_keep(), col.cit_host.cit_idle_adults().size(), sch,
		str(col.cit_host.crew_qual_gaps())])

func _open_econ() -> void:
	main.econ_screen.open(main.sim)
	main.econ_screen.show_page("levers")

func _econ_log() -> void:
	var e = main.sim.colony.econ
	var DE = preload("res://sim/econ/defs_econ.gd")
	print("CW econ wage_public flow day0 %d prev %d, bill %d" % [int(e.ledger.flow(DE.Tag.WAGE_PUBLIC, 0)),
		int(e.ledger.flow(DE.Tag.WAGE_PUBLIC, 1)), int(e.gov.crew_wage_day().bill)])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png(out.path_join("%s.png" % name))
	_shots += 1
	print("CW SHOT %s %s" % [name, img.get_size()])
