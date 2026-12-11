extends SceneTree
## Lane v021-edminister shots (cloud: tools/qa/cloud_edminister.sh, under xvfb).
##   godot --path . --resolution 1280x720 -s tools/qa/edminister_shots.gd --no-title -- --out=qa_out --tag=720
## The test's chartered town (tests/test_edminister.gd _town + _fund), attached to the running game. The Education
## and Finance ministers are hired; the sim runs until the Education minister orders a school.
##   1_school_site   the hero beside the minister's school site (being built by the builders)
##   2_officials     Economy window, Officials page, the Education minister selected (list scrolled to the bottom)
##   3_toast         the player changes the income tax for class 0 through the window (econ_screen.submit, as a
##                   page does): the toast "You overruled <name> (finance minister). He stays on."
##   4_held          a second overrule (class 1); the Finance minister selected: "Set by you" rows with Hand back
##                   and "Annoyed: overruled 2 times ..."
##   5_school_built  the school once the builders finish it (up to 3 game days on), with its teachers
## Prints "EDSHOT <png> <size>", "EDSHOT <facts>" lines and "EDSHOTS errors: N".

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const OF = preload("res://sim/econ/officials.gd")
const TE = preload("res://tests/test_edminister.gd")

const CHUNK := 900

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			if (why + code).contains("res://game/audio/") or (why + code).contains(".ogg"):
				return
			count += 1
			print("EDSHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "qa_out"
var tag := "x"
var _t := 0.0
var _step := 0
var _until := 0
var _bid := 0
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
	var p := out.path_join("edminister_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("EDSHOT %s %s" % [p, img.get_size()])

func _hero_to(t: Vector2i) -> void:
	s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

func _order() -> int:
	for x in s.colony.econ.officials.record[OF.R_EDU]:
		if int(x[1]) == OF.EDU_BUILD or int(x[1]) == OF.EDU_BUILD_UNI:
			return int(x[6])
	return 0

func _hire(role_id: String) -> void:
	var e = s.colony.econ
	var cands: Array = e.officials.candidates(DE.ROLE_IDS.find(role_id))
	if not cands.is_empty():
		TE._send(s, CE.hire_official(s.tick, role_id, int(cands[0].cand)))

func _page():
	return main.econ_screen.pages.get("officials")

func _scroll_list(bottom: bool) -> void:
	var pg = _page()
	if pg != null and pg.list != null and pg.list.get_parent() is ScrollContainer:
		(pg.list.get_parent() as ScrollContainer).scroll_vertical = 100000 if bottom else 0

func _process(d: float) -> bool:
	_t += d
	if _step == 0 and _t > 4.0:
		s = TE._town(TE.SEED)
		var e = s.colony.econ
		if e == null:
			print("EDSHOT no econ: charter failed")
			print("EDSHOTS errors: %d" % (_errs.count + 1))
			return true
		TE._fund(e)
		_hire("education")
		_hire("finance")
		main._attach(s)
		if main.title != null and main.title.visible:
			main.title.visible = false
		main._set_zoom(0.75)
		main.mouse_override = Vector2(1270, 640)
		_until = s.tick + Defs.DAY_TICKS * 3 / 2
		print("EDSHOT hired education=%s (%s) finance=%s" % [str(e.officials.filled(OF.R_EDU)),
			e.officials.official_name(OF.R_EDU), str(e.officials.filled(1))])
		_step = 1
	elif _step == 1:
		var k := 0
		while k < CHUNK and s.tick < _until and _order() == 0:
			s.step()
			k += 1
		if _order() != 0 or s.tick >= _until:
			_bid = _order()
			var b = s.colony.building(_bid) if _bid != 0 else null
			print("EDSHOT ordered bid=%d tick=%d site=%s" % [_bid, s.tick, str(Vector2i(int(b.x), int(b.y))) if b != null else "none"])
			if b != null:
				_hero_to(Vector2i(int(b.x), int(b.y) + 3))
			_step = 2
			_t = 0.0
	elif _step == 2 and _t > 2.5:
		_shot("1_school_site")
		main.econ_screen.open(s)
		main.econ_screen.show_page("officials")
		_step = 3
		_t = 0.0
	elif _step == 3 and _t > 1.5:
		var pg = _page()
		if pg != null:
			pg._select(OF.R_EDU)
		_scroll_list(true)
		_step = 4
		_t = 0.0
	elif _step == 4 and _t > 1.5:
		_shot("2_officials")
		main.econ_screen.submit(CE.set_tax(s.tick, "income", 0, 1500))
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 0.6:
		print("EDSHOT toast visible=%s text='%s'" % [str(main.econ_screen.toast.visible), main.econ_screen.toast_label.text])
		_shot("3_toast")
		main.econ_screen.submit(CE.set_tax(s.tick, "income", 1, 1500))
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 2.0:
		var pg = _page()
		if pg != null:
			pg._select(1)
		_scroll_list(false)
		_step = 7
		_t = 0.0
	elif _step == 7 and _t > 1.5:
		var e = s.colony.econ
		var pg = _page()
		print("EDSHOT finance filled=%s held=%s annoyed='%s' row_annoy='%s'" % [str(e.officials.filled(1)), str(e.officials.holds[1]),
			e.officials.annoyance_text(1), pg.o_annoy.text if pg != null else ""])
		_shot("4_held")
		main.econ_screen.close()
		_until = s.tick + Defs.DAY_TICKS * 3
		_step = 8
	elif _step == 8:
		var b = s.colony.building(_bid) if _bid != 0 else null
		var k := 0
		while k < CHUNK and s.tick < _until and b != null and not bool(b.done):
			s.step()
			k += 1
		if b == null or bool(b.done) or s.tick >= _until:
			for _i in 1500:
				s.step()
			_step = 9
			_t = 0.0
	elif _step == 9 and _t > 2.5:
		var c = s.colony
		var b = c.building(_bid) if _bid != 0 else null
		var rep: PackedInt64Array = c.cit.schools.seat_report(c.cit)
		print("EDSHOT built done=%s staff=%d seats=%s tick=%d" % [str(b != null and bool(b.done)),
			int(c.cit.schools.staff_of(_bid)), rep, s.tick])
		_shot("5_school_built")
		print("EDSHOTS errors: %d" % _errs.count)
		return true
	return false
