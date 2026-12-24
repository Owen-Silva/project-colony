extends SceneTree
## v0.3.1 away 5: pictures of the "While you were away" card in the running game (cloud: tools/cloud_away.sh).
##   godot --path . --resolution 1280x720 -s tools/away_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Then the two pages where peace is offered to a friend who is away (away-fix 7): the players list and the Diplomacy desk.
## Prints "AWAY SHOT <png> <size>, card <rect>, inside true" per shot and "AWAY SHOTS errors: N" at the end.

const Defs = preload("res://sim/defs.gd")
const Rel = preload("res://sim/army/relations.gd")
const TL = preload("res://tests/test_letters.gd")
const Mp = preload("res://tools/mp_ui_shots.gd")
const Fresh = preload("res://tests/test_fresh_start.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("AWAY SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

class Friends extends "res://tools/mp_ui_shots.gd".FakeSession:
	var sys_lines: Array = []
	var ls := Ls.new()      # the players list reads the world from here

class Ls extends RefCounted:
	var sim

const FULL := {"born": 12, "came": 14, "built": 23, "tech": 5,
	"died": {"battle": 4, "cold": 2, "hunger": 31, "night stalker": 3, "old age": 11, "storm": 1}, "lost": 7, "walls": 12, "posts": 1, "goods": 640}
const LOST := {"born": 0, "came": 0, "built": 0, "tech": 0, "died": {}, "lost": 1}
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
		main.hud_survival.away_card.close()
		main.sim.step()
		_book(LOST, 2)
		_step = 3
		_t = 0.0
	elif _step == 3 and _t > 1.5:
		_shot("3_lost")
		main.hud_survival.away_card.close()
		_friend_away()
		_step = 4
		_t = 0.0
	elif _step == 4 and _t > 3.0:
		if main.landing_laws != null and main.landing_laws.is_open():
			main.landing_laws.close()
		main.hud.open_players()
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 1.5:
		var pp = PlayersPanel.shared(main.hud)
		var b: Button = pp.buttons.get("pact_offer_%d_1" % Rel.PACT_PEACE, pp.buttons.get("pact_offer_%d_1" % Rel.PACT_ALLY))
		if b == null:
			print("AWAY SHOTS no offer button among %s" % [pp.buttons.keys()])
		_page("4_players", pp.panel, b, b.tooltip_text if b != null else "")
		pp.close()
		main.letters_ui.open_deals(1)
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 1.5:
		var desk = main.letters_ui.desk
		var offer = desk.panel.find_child("Pact_offer_%d" % Rel.PACT_PEACE, true, false)
		if offer == null:
			offer = desk.panel.find_child("Pact_offer_%d" % Rel.PACT_ALLY, true, false)
		_page("5_desk", desk.panel, offer, desk.pact_why.text)
		print("AWAY SHOTS errors: %d" % _errs.count)
		return true
	return false

## (stands in for the test runner where a test helper wants one)
func check(ok: bool, what: String) -> void:
	if not ok:
		print("AWAY SHOTS error: %s" % what)

## A world of two at war; the other one is away.
func _friend_away() -> void:
	var s = Fresh._hard(self)
	TL._war(s, Defs.Difficulty.HARD)
	s.players[1].name = "Mia"
	s.set_present(1, false)
	s.relations.set_presence(1, false, s.tick)
	main.me_flag = "0"
	main._attach(s)
	var f := Friends.new()
	f.ls.sim = s
	f.list = [Mp._p(0, s.players[0].name, "Riverfolk", true, true, true), Mp._p(1, "Mia", "Stonehold", false)]
	main.hud.bind_session(f)
	if main.letters_ui == null:
		main.letters_ui = LettersUI.new()
		main.add_child(main.letters_ui)
	main.letters_ui.attach(main, f)

func _page(name: String, page: Control, b: Button, says: String) -> void:
	var p := out.path_join("away_%s_%s.png" % [name, tag])
	root.get_texture().get_image().save_png(p)
	print("AWAY SHOT %s, page %s, offer button greyed %s, says '%s'" % [p, page.get_global_rect(), b == null or b.disabled, says])
