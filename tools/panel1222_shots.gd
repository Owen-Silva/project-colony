extends SceneTree
## Lane panel-1222: pictures of the building panel at a level, power warning on, some goods missing
## (cloud: tools/cloud_panel1222_shots.sh).
##   godot --path . --resolution 1280x720 -s tools/panel1222_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Prints "P1222 SHOT <png> <size>" per shot and what the panel says.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")

const CASES := [["sawmill", 3], ["farm", 3], ["house", -1], ["warehouse", 4], ["machine_shop", 5], ["coal_generator", 3],
	["coal_generator", 4, 1], ["farm", 6, 1], ["research_hut", 3, 1], ["mine", 6, 1]]   # 1 = the red "can't reach" lines, all research

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _i := -1
var _b = null
var _low := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("p1222_%s_%s.png" % [name, tag])
	img.save_png(p)
	var hc = main.hud_colony
	print("P1222 SHOT %s %s panel %s upgrade %s middle scrolls %s" % [p, img.get_size(), hc.panel.get_global_rect(),
		hc.levels.up_btn.get_global_rect(), hc._mid_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED])

func _next() -> void:
	_i += 1
	_low = false
	if _i >= CASES.size():
		return
	var s = main.sim
	var c = s.colony
	var kind := String(CASES[_i][0])
	var h: Vector2i = s.hero_tile()
	var raw: bool = CASES[_i].size() > 2
	if raw:
		for g: String in Levels.gate_techs(kind, int(CASES[_i][1]) + 1):
			c.tech.done[g] = true
		_b = c._new_building(kind, posmod(h.x + 20, Defs.WORLD_W), h.y + 40)
		_b.done = true
		c._add_building(_b)
	for d in (range(4, 30) if not raw else []):
		var p := Vector2i(posmod(h.x + d, Defs.WORLD_W), h.y - 2)
		if c.placement_error(kind, p.x, p.y) == "":
			_b = c.building(c.place(kind, p.x, p.y))
			c.debug_complete(int(_b.id))
			break
	if int(CASES[_i][1]) > 0:
		c.set_lv(_b, int(CASES[_i][1]))
	main.hud_colony.levels.unfold[Levels.family(kind)] = true
	main.select_building(int(_b.id))

func _process(d: float) -> bool:
	_t += d
	if _i >= 0 and _i < CASES.size() and CASES[_i].size() > 2:
		_b["unreach"] = main.sim.colony.tick + 100000
		main.sim.colony.tech.chartered = true
	if _i < 0:
		if _t < 3.0:
			return false
		main.sim.colony.tech.unlock_all()
		for r in Defs.RES_COUNT:
			main.sim.colony.stock[r] = 30
		_t = 0.0
		_next()
	elif _t > 1.5 and not _low:
		_shot("%s_%d" % CASES[_i].slice(0, 2))
		_low = true
		main.hud_colony._mid_box.scroll_vertical = 100000
	elif _t > 2.2:
		if main.hud_colony._mid_box.scroll_vertical > 0:
			_shot("%s_%d_scrolled" % CASES[_i].slice(0, 2))
		main.deselect()
		_t = 0.0
		_next()
	return _i >= CASES.size()
