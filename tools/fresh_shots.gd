extends SceneTree
## v0.3.1 away 4a: pictures of a colony lost on Hard in a shared world and of its new landing, in the running game
## (cloud: tools/cloud_fresh.sh). The game runs by itself between the pictures, as for a player who watches.
##   godot --path . --resolution 1280x720 -s tools/fresh_shots.gd --no-title -- --out=shots --pid=1
## 1 = the town, 2 = lost, 3 = the new landing, 4 = the old place afterwards (the hero is put there).
## "FRESH SHOT ..." per picture: hero, home and camera tiles, and what is drawn of the towns. "FRESH SHOTS errors: N" last.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Away = preload("res://tools/away_shots.gd")
const Fresh = preload("res://tests/test_fresh_start.gd")

var main
var s
var out := "shots"
var pid := 0
var old_ids: Array = []
var old_home := Vector2i.ZERO
var why: PackedStringArray = []
var _t := 0.0
var _step := 0
var _errs := Away.Errs.new()

## (stands in for the test runner where a test helper wants one)
func check(ok: bool, what: String) -> void:
	if not ok:
		why.append(what)

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--pid="):
			pid = int(a.substr(6))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _world() -> void:
	var was := [Sim.citizens_new_worlds, Sim.gen_new_worlds]
	Sim.citizens_new_worlds = true
	Sim.gen_new_worlds = Sim.GEN_GAME
	s = Fresh._hard(self)
	Sim.citizens_new_worlds = was[0]
	Sim.gen_new_worlds = was[1]
	var c = s.players[pid].colony
	for off in [Vector2i(-6, 4), Vector2i(6, 4), Vector2i(-6, -5), Vector2i(6, -5)]:
		_place(c, "house", c.home + off)
	for b in c.buildings:
		old_ids.append(b.id)
	for a in c.agents:
		old_ids.append(a.id)
	old_home = c.home
	main.me_flag = str(pid)
	main._attach(s)

func _place(c, kind: String, near: Vector2i) -> void:
	for off: Vector2i in c._rings(8):
		var at: Vector2i = near + off
		if c.placement_error(kind, at.x, at.y) == "":
			c.debug_complete(c.place(kind, at.x, at.y))
			return

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("fresh_p%d_%s.png" % [pid, name])
	img.save_png(p)
	var v = main.colony_view
	var c = s.players[pid].colony
	var old := 0
	var fresh := 0
	for id in v._bld.keys() + v._ags.keys():
		if id in old_ids:
			old += 1
	for b in c.buildings:
		if v._bld.has(b.id):
			fresh += 1
	var hero: Vector2i = s.hero_tile_for(pid)
	var px: Vector2 = main.camera.position + Vector2(main.chunks.origin_x, main.chunks.origin_y)
	var cam := Vector2i(posmod(floori(px.x * main.SUB_PER_PX / Defs.SUB), Defs.WORLD_W), floori(px.y * main.SUB_PER_PX / Defs.SUB))
	print("FRESH SHOT %s tick %d, me %d, lost %s, hero %s, home %s, old home %s, camera %s, drawn of the old town %d, of his %d buildings now %d, people %d, lost card %s" % [
		p, s.tick, main.me, main.my_defeated(), hero, c.home, old_home, cam, old, c.buildings.size(), fresh, c.population(),
		main.hud_survival.game_over_panel.visible])

func _process(d: float) -> bool:
	_t += d
	if _step == 0 and _t > 4.0:
		if main.landing_laws != null and main.landing_laws.is_open():
			main.landing_laws.close()
		_world()
		_next()
	elif _step == 1 and _t > 4.0:
		_shot("1_town")
		Fresh._lose(s, pid)
		_next()
	elif _step == 2 and _t > 3.0:
		_shot("2_lost")
		Fresh._soon(s, pid, 30)
		_next()
	elif _step == 3 and _t > 6.0:
		_shot("3_landed")
		var was: int = s._acting
		s._enter_player(s.players[pid])
		s.hero_x = old_home.x * Defs.SUB + Defs.SUB / 2
		s.hero_y = old_home.y * Defs.SUB + Defs.SUB / 2
		s.prev_x = s.hero_x
		s.prev_y = s.hero_y
		s._enter_player(s.players[was])
		_next()
	elif _step == 4 and _t > 4.0:
		_shot("4_old_place")
		print("FRESH SHOTS errors: %d %s" % [_errs.count, " ".join(why)])
		return true
	return false

func _next() -> void:
	_step += 1
	_t = 0.0
