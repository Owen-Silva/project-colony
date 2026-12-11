extends SceneTree
## Lane charter-handover: the citizens town in the running game just before it signs the charter and one game day
## after (cloud: tools/cloud_cit_charter_shots.sh).
##   godot --path . --resolution 1280x720 -s tools/cit_charter_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Lands the charter test's town (tests/test_citizens_charter.gd _town: the Developed citizens town + 12 migrant
## families = 20, public food trimmed so families work), runs it PRE ticks (8 days, as its day8 scenario), shoots
## "1_before", signs through the econ_charter command (as the Town Hall panel does), runs one game day, shoots
## "2_day_after", then opens Government on its Economy tab ("3_gov_economy", lane econ-tab-fix) and presses its
## "Open the Economy window" ("4_econ_overview"). The mouse is parked off the town (no hover card). Each step prints
## "CITSHOT sites=<family workplaces> staffed=<with a worker> workers=<sum> firms=<handover firms> chartered=<bool>".
## Prints "CITSHOT <png> <size>" per shot and "CITSHOTS errors: N" at the end.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const T = preload("res://tests/test_citizens_charter.gd")

const PRE := 8 * Defs.DAY_TICKS
const CHUNK := 900   # ticks stepped per frame while fast-forwarding

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("CITSHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _until := 0
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("citcharter_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("CITSHOT %s %s" % [p, img.get_size()])

func _stats(when: String) -> void:
	var c = s.colony
	var n := 0
	var staffed := 0
	var w := 0
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) > 0 and DC.is_private(String(b.kind)) and not DC.is_home(String(b.kind)):
			n += 1
			staffed += 1 if int(b.workers) > 0 else 0
			w += int(b.workers)
	var e = c.econ
	var firms: int = e.handover_firms().size() if e != null and e.has_method("handover_firms") else 0
	print("CITSHOT %s tick=%d sites=%d staffed=%d workers=%d firms=%d chartered=%s pop=%d hero=%s home=%s" % [when,
		s.tick, n, staffed, w, firms, str(Charter.chartered(c)), c.agents.size(), s.hero_tile(), c.home])

## Steps the sim CHUNK ticks a frame until _until (and off the econ slot ticks, as the test signs); true when there.
func _ff() -> bool:
	var k := 0
	while k < CHUNK and (s.tick < _until or s.tick % 750 != 5):
		s.step()
		k += 1
	return s.tick >= _until and s.tick % 750 == 5

func _process(d: float) -> bool:
	_t += d
	if _step == 0 and _t > 4.0:
		s = T._town(T.SEED)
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
		main._set_zoom(0.75)
		main.mouse_override = Vector2(1270, 640)
		_until = PRE
		_step = 1
	elif _step == 1:
		if _ff():
			_step = 2
			_t = 0.0
	elif _step == 2 and _t > 2.0:
		_stats("before")
		_shot("1_before")
		s.events.clear()
		s.event_to.clear()
		var cmd: Dictionary = CE.charter(s.tick)
		cmd["tick"] = s.tick
		s.enqueue(cmd)
		s.step()
		print("CITSHOT signed: chartered=%s event='%s'" % [str(Charter.chartered(s.colony)),
			String(s.events[0]) if not s.events.is_empty() else ""])
		_until = s.tick + Defs.DAY_TICKS
		_step = 3
	elif _step == 3:
		if _ff():
			_step = 4
			_t = 0.0
	elif _step == 4 and _t > 2.0:
		_stats("day_after")
		_shot("2_day_after")
		# lane econ-tab-fix: Government (slot 6) on its Economy tab after the charter
		main.press_menu(main.menus.slot_of("economy"))
		main.cit_ui.gov.show_tab("economy")
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 1.5:
		var g = main.cit_ui.gov
		print("CITSHOT gov_economy open=%s note='%s' button=%s econ_chartered=%s" % [str(g.is_open()), g.econ_note.text,
			str(g.econ_open_button.is_visible_in_tree()), str(main.econ_chartered())])
		_shot("3_gov_economy")
		g.econ_open_button.pressed.emit()
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 1.5:
		print("CITSHOT econ window open=%s" % str(main.econ_screen.is_open()))
		_shot("4_econ_overview")
		print("CITSHOTS errors: %d" % _errs.count)
		return true
	return false
