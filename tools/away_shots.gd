extends SceneTree
## v0.3.1 away 5: pictures of the "While you were away" card in the running game (cloud: tools/cloud_away.sh).
##   godot --path . --resolution 1280x720 -s tools/away_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Prints "AWAY SHOT <png> <size>, card <rect>, inside true" per shot and "AWAY SHOTS errors: N" at the end.

const Defs = preload("res://sim/defs.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("AWAY SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

const FULL := {"born": 12, "came": 14, "built": 23, "tech": 5,
	"died": {"battle": 4, "cold": 2, "hunger": 31, "night stalker": 3, "old age": 11, "storm": 1}}
const QUIET := {"born": 0, "came": 0, "built": 0, "tech": 0, "died": {}}

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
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

func _book(what: Dictionary, days: int) -> void:
	var b: Dictionary = what.duplicate(true)
	b["t1"] = main.sim.tick
	b["t0"] = main.sim.tick - days * Defs.DAY_TICKS - Defs.DAY_TICKS / 2 - 1
	main.sim.players[0].away = b

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("away_%s_%s.png" % [name, tag])
	img.save_png(p)
	var card = main.hud_survival.away_card
	var r: Rect2 = card.get_global_rect()
	print("AWAY SHOT %s %s, card %s, shown %s, inside %s" % [p, img.get_size(), r, card.is_visible_in_tree(),
		card.get_viewport_rect().encloses(r)])

func _process(d: float) -> bool:
	_t += d
	if _step == 0 and _t > 4.0:
		if main.landing_laws != null and main.landing_laws.is_open():
			main.landing_laws.close()
		_book(FULL, 283)
		_step = 1
		_t = 0.0
	elif _step == 1 and _t > 1.5:
		_shot("1_full")
		main.hud_survival.away_card.close()
		main.sim.step()
		_book(QUIET, 0)
		_step = 2
		_t = 0.0
	elif _step == 2 and _t > 1.5:
		_shot("2_quiet")
		print("AWAY SHOTS errors: %d" % _errs.count)
		return true
	return false
