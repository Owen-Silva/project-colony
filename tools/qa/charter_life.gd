extends SceneTree
## Lane play-1224: does a town live on after its charter, as the v0.3.2 post says? The charter test's town
## (tests/test_citizens_charter.gd _town) in the running game, 8 days, signed through the econ_charter command, then
## --days=N more. Every day one "CL DAY" line (people, weddings, homes grown, births, public places filled) and the town
## log's lines on weddings and homes; on day 3 a new public farm is finished with nobody in it, and "CL NEW" says each
## day who works there. Pictures: overview, People and town. Ends with "CL SUMMARY ... errors=N".
## --fair=1: wage jobs off as in every new game (ui_prefs.gd; --jobs=1 = on), a works crew of 12 places, 12 single people, four empty public homes, three warehouses
## instead of a store 60 times too full, and the public food filled up to FED meals every day by this script.
##   godot --path . --resolution 1280x720 -s tools/qa/charter_life.gd --no-title --seed=424242 -- --out=shots --days=16

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const T = preload("res://tests/test_citizens_charter.gd")
const Levels = preload("res://sim/levels.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const PRE := 8 * Defs.DAY_TICKS
const CHUNK := 600
const FED := 1500
const KEEP := 60                   # of every other good at the start of the fair town
const KEEP_HOME := 400             # of the goods a home grows with

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("CL error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var days := 16
var wall := 1500.0
var fair := false
var jobs := false
var shots := 0
var fresh := 0                      # the new public farm
var seen := {}                      # town log lines already printed
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--days="):
			days = int(a.substr(7))
		elif a == "--fair=1":
			fair = true
		elif a == "--jobs=1":
			jobs = true
		elif a.begins_with("--wall="):
			wall = float(a.substr(7))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_go()

func _wait(sec: float) -> void:
	await create_timer(sec).timeout

func _shot(name: String) -> void:
	await process_frame
	await process_frame
	var img: Image = root.get_texture().get_image()
	img.save_png(out.path_join(name + ".png"))
	shots += 1
	print("CL SHOT %s day %.2f" % [name, float(s.tick) / Defs.DAY_TICKS])

func _step_to(until: int, clear_slot := false) -> void:
	while s.tick < until or (clear_slot and s.tick % 750 != 5):
		for k in CHUNK:
			if s.tick >= until and not (clear_slot and s.tick % 750 != 5):
				break
			s.step()
		_log_new()
		if clear_slot and s.tick >= until and s.tick % 750 == 5:
			return                      # no frame here: the game steps on by itself in it and the slot is gone again
		await process_frame

func _log_new() -> void:
	for l in s.colony.cit._log:
		var line := String(l)
		if seen.has(line):
			continue
		seen[line] = true
		for w in ["wedding", "married", "marry", "home", "house", "child", "born", "heir", "left "]:
			if line.to_lower().contains(w):
				print("CL LOG %s" % line.left(220))
				break

func _day(what: String) -> void:
	var c = s.colony
	var st: Dictionary = c.cit._stats
	var staff := 0
	var want := 0
	var empty := []
	for r in c.cit.host.pub_staff_rows():
		staff += int(r.staff)
		want += int(r.want)
		if int(r.staff) < int(r.want):
			empty.append("%s#%d %d/%d (%s)" % [r.kind, r.id, r.staff, r.want, String(r.why).left(90)])
	print("CL DAY %s day=%.2f chartered=%s people=%d idle=%d weddings=%d moved=%d homes_grown=%d births=%d expecting=%d public=%d/%d stopped=%s crew=%d/%d pubfood=%d hunger=%d" % [
		what, float(s.tick) / Defs.DAY_TICKS, Charter.chartered(c), c.population(), c.idle_count(), int(st.get("weddings", 0)),
		int(st.get("moved_out", 0)), int(st.get("homes_grown", 0)), int(c.families.births_total), c.families.pending_births(),
		staff, want, c.families.couples_stopped(c), c.cit.crew_ids().size(), c.cit.crew_places(), int(c.cit.pub[Defs.Res.FOOD]), int(c.hunger)])
	for e in empty.slice(0, 8):
		print("CL EMPTY %s" % e)
	if fresh != 0:
		var b = c.building(fresh)
		print("CL NEW farm #%d workers=%s" % [fresh, "gone" if b == null else str(int(b.workers))])

func _screens(tag: String) -> void:
	await _shot("%s_town" % tag)
	main.press_menu(4)
	await _wait(1.0)
	await _shot("%s_overview" % tag)
	main.press_menu(4)
	await _wait(1.0)
	await _shot("%s_people" % tag)
	main.close_menus() if main.has_method("close_menus") else main.press_menu(4)
	await _wait(0.5)

func _fair_town() -> void:
	var c = s.colony
	for i in 12:
		var a: Dictionary = c._new_agent(c.home)
		c.agents.append(a)
		c.cit_host.added(a, 0, true)
	for kind in ["warehouse", "warehouse", "warehouse", "shelter", "shelter", "shelter", "shelter"]:
		var at: Vector2i = Sandbox._spot(s, kind, c.home)
		var id: int = c.place_checked(kind, at.x, at.y)
		if id != 0:
			c.debug_complete(id)
		else:
			print("CL NOTE no place for a %s" % kind)
	var homes := {}
	for at in Levels.max_level("shelter"):
		var step: Array = Levels.step_cost(Levels.place_as("shelter", at)[0], at + 1)
		for g in step.size():
			if int(step[g]) > 0:
				homes[g] = true
	for r in Defs.RES_COUNT:
		if not Defs.FOOD_EAT_ORDER.has(r):
			c.stock_take(r, mini(int(c.cit.pub[r]), int(c.stock[r]) - (KEEP_HOME if homes.has(r) else KEEP)))
	_feed()
	T._send(s, {"type": "cit_crew", "slots": 12, "pay": int(c.cit.gov.crew_pay)})   # as the goal card asks
	print("CL FAIR jobs=%s people=%d places=%d crew=%d" % [c.cit.jobs_on, c.population(), c.cit.crew_places(), c.cit.crew_ids().size()])

## The fair town never runs out of public food: this scene asks about weddings and hiring, not about farming.
func _feed() -> void:
	if not fair:
		return
	var c = s.colony
	var r: int = Defs.Res.FOOD
	var more: int = FED - int(c.cit.pub[r])
	if more > 0:
		if c.deposit(r, more) < more:
			print("CL NOTE the storage is too full for the food")

func _go() -> void:
	await _wait(4.0)
	HostColony.jobs_new_worlds = jobs
	s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	if fair:
		_fair_town()
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	main._set_zoom(1.0)
	main.mouse_override = Vector2(1270, 640)
	if fair:
		for k in range(1, 8):
			await _step_to(k * Defs.DAY_TICKS)
			_feed()
	await _step_to(PRE, true)
	_day("before")
	var cmd: Dictionary = CE.charter(s.tick)
	cmd["tick"] = s.tick
	s.enqueue(cmd)
	s.step()
	print("CL SIGNED chartered=%s" % Charter.chartered(c))
	var base: Dictionary = c.cit._stats.duplicate()
	var born0: int = c.families.births_total
	var pop0: int = c.population()
	var d := 0
	while d < days and Time.get_ticks_msec() < wall * 1000.0:
		d += 1
		_feed()
		await _step_to(PRE + d * Defs.DAY_TICKS)
		_day("after%d" % d)
		if d == 3:
			var at: Vector2i = Sandbox._spot(s, "farm", c.home)
			fresh = c.place_checked("farm", at.x, at.y)
			if fresh != 0:
				c.debug_complete(fresh)
			_day("new farm")
		if d in [1, 4, 8, days]:
			await _screens("d%02d" % d)
	var st: Dictionary = c.cit._stats
	var b = c.building(fresh) if fresh != 0 else null
	print("CL SUMMARY days=%d weddings=+%d homes_grown=+%d births=+%d people=%d->%d new_farm=%s shots=%d errors=%d" % [d,
		int(st.get("weddings", 0)) - int(base.get("weddings", 0)), int(st.get("homes_grown", 0)) - int(base.get("homes_grown", 0)),
		c.families.births_total - born0, pop0, c.population(), "none" if b == null else str(int(b.workers)), shots, _errs.count])
	quit()
