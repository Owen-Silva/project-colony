extends SceneTree
## v0.2.1 lane arms2: the family pennant on private buildings in a citizens-off world (game/colony_view.gd
## _add_pennant), in the real game (main.tscn) at 1920x1080. World setup (QA only, like the tests): stock, all
## research, 3 finished family smithies (Families 2, 3, 5), a family arsenal (Family 8), a public smithy and a public
## arsenal next to the landing crate. Shot at the default zoom (2x), zoomed in (4x) and zoomed out (0.5x, 0.25x).
## Judge by the "PEN SHOT" lines, "PEN DONE", the pennant count and no SCRIPT ERROR. Run: tools/qa/cloud_pennant_shots.sh.

const T = preload("res://tests/test_arms_market_ui.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")

var main
var out := "shots"
var _q: Array = []
var _t := 0.0
var _shots := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([0.2, func(): root.get_window().size = Vector2i(1920, 1080)])
	_q.append([3.0, func(): _boot()])
	_q.append([0.1, func(): _world()])
	for z in [2.0, 4.0, 0.5, 0.25]:
		_q.append([0.1, func(): main._set_zoom(z)])
		_q.append([0.8, func(): _shot("zoom_%s" % str(z).replace(".", "_"))])
	_q.append([0.3, func(): print("PEN SHOTS total %d" % _shots); print("PEN DONE")])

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
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	print("PEN boot window %s me %d citizens %s" % [root.get_window().size, int(main.me),
		preload("res://sim/citizens/view_api.gd").cit(main.sim) != null])

func _world() -> void:
	var s = main.sim
	var c = s.players[int(main.me)].colony
	for i in c.stock.size():
		c.stock[i] = maxi(int(c.stock[i]), 500)
	if c.get("arms_market") == null:
		ColonyArmy.arms_init(c)
	if c.tech != null:
		c.tech.unlock_all(true)
	var fam := T.family_shops(c)
	var made := [fam.size()]
	for row in [["arsenal", 8], ["smithy", 0], ["arsenal", 0]]:
		var p := T._spot(c, String(row[0]))
		if p.x < 0:
			print("PEN no spot for %s" % row[0])
			continue
		var id: int = c.place_for(String(row[0]), p.x, p.y, int(row[1])) if int(row[1]) > 0 else c.place(String(row[0]), p.x, p.y)
		if id > 0:
			c.complete(c.building(id))
			made.append("%s own %d at %d,%d" % [row[0], int(row[1]), p.x, p.y])
	s.paused = true   # QA only: the town stays as built while shooting
	print("PEN placed %s (family smithies %s)" % [made, fam])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var path := "%s/pennant_%s.png" % [out, name]
	img.save_png(path)
	_shots += 1
	var n := 0
	for id in main.colony_view._bld:
		if main.colony_view._bld[id].get("pen") != null:
			n += 1
	print("PEN SHOT %s %dx%d zoom %s pennants %d (made %d)" % [name, img.get_width(), img.get_height(), main.zoom, n,
		int(main.colony_view.pennants)])
