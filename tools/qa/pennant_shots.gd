extends SceneTree
## v0.2.1 lane arms2: the family pennant on private buildings in a citizens-off world (game/colony_view.gd
## _add_pennant), in the real game (main.tscn) at 1920x1080. World setup (QA only, like the tests): stock, all
## research, 3 finished family smithies (Families 2, 3, 5), a family arsenal (Family 8), a public smithy and a public
## arsenal next to the landing crate. Shot at the default zoom (2x), zoomed in (4x) and zoomed out (0.5x, 0.25x).
## Judge by the "PEN SHOT" lines, "PEN DONE", the pennant count and no SCRIPT ERROR. Run: tools/qa/cloud_pennant_shots.sh.

const ColonyArmy = preload("res://sim/colony_army.gd")
const Colony = preload("res://sim/colony.gd")
const Defs = preload("res://sim/defs.gd")

var main
var out := "shots"
var _q: Array = []
var _t := 0.0
var _shots := 0
var _at := Vector2i(-1, -1)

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
	_q.append([5.0, func(): pass])   # the research toast fades
	for z in [2.0, 4.0, 0.5, 0.25]:
		_q.append([0.1, func(): main._set_zoom(z); _look(7, 3 if z > 3.0 else (5 if z > 1.0 else 6))])   # the town clear of the stock panel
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
		c.stock[i] = 8   # under the storage cap: no "storage full" banner over the town
	if c.get("arms_market") == null:
		ColonyArmy.arms_init(c)
	if c.tech != null:
		c.tech.unlock_all(true)
	var rows := [["smithy", 2, 0, 3], ["smithy", 3, 5, 3], ["smithy", 5, 10, 3],
		["arsenal", 8, 0, 8], ["smithy", 0, 5, 8], ["arsenal", 0, 10, 8]]
	# An open patch near the landing (no trees or water in a 16 x 13 box) where colonists can reach every shop, so the
	# pennants read against grass; else any patch where all six can be placed.
	var at := Vector2i(-1, -1)
	for pass_n in 2:
		for off: Vector2i in Colony._rings(60):
			var x: int = c.home.x + off.x
			var y: int = c.home.y + off.y
			if (pass_n == 1 or _clear(c, x - 1, y - 1, 16, 13)) and _legal(c, x, y, rows):
				at = Vector2i(x, y)
				break
		if at.x >= 0:
			print("PEN patch at %s (%s)" % [at, "open grass" if pass_n == 0 else "not all open"])
			break
	if at.x < 0:
		print("PEN no open patch")
		return
	var made: Array = []
	var fam: Array = []
	for row in rows:
		var x: int = at.x + int(row[2])
		var y: int = at.y + int(row[3])
		var err: String = c.placement_error(String(row[0]), x, y)
		if err != "":
			print("PEN can't place %s at %d,%d: %s" % [row[0], x, y, err])
			continue
		var id: int = c.place_for(String(row[0]), x, y, int(row[1])) if int(row[1]) > 0 else c.place(String(row[0]), x, y)
		if id > 0:
			c.complete(c.building(id))
			made.append("%s own %d at %d,%d" % [row[0], int(row[1]), x, y])
			if int(row[1]) > 0:
				fam.append(id)
	_at = at
	_look(7, 6)
	s.paused = true   # QA only: the town stays as built while shooting
	print("PEN placed %s (family %s)" % [made, fam])

## The camera follows the hero: stand it in the gap between the shops (QA only; the sim is paused for the shots).
func _look(dx: int, dy: int) -> void:
	if _at.x < 0:
		return
	var s = main.sim
	var hx: int = (_at.x + dx) * Defs.SUB + Defs.SUB / 2
	var hy: int = (_at.y + dy) * Defs.SUB + Defs.SUB / 2
	s.hero_x = hx; s.prev_x = hx; s.hero_y = hy; s.prev_y = hy

static func _legal(c, x: int, y: int, rows: Array) -> bool:
	for row in rows:
		if c.placement_error(String(row[0]), x + int(row[2]), y + int(row[3])) != "":
			return false
	return true

static func _clear(c, x0: int, y0: int, w: int, h: int) -> bool:
	for y in range(y0, y0 + h):
		for x in range(x0, x0 + w):
			if not c.world.passable(x, y):
				return false
	return true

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
