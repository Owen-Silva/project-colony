extends "res://tools/trailer/shot_base.gd"
## Shot 2: the hero alone on the first day. --part=tree: the axe goes in and the tree comes down. --part=fire: the first
## campfire, the first night, the settlers come in to its light. A normal new world, not a sandbox.

var _at: Vector2
var _tree: Vector2i
var _dir := Vector2.RIGHT
var _tpf := 1

func setup() -> void:
	main.prefs.citizens = false
	land(int(arg("seed", 4242)))
	if arg("part", "tree") == "tree":
		_setup_tree()
	else:
		_setup_fire()

func _setup_tree() -> void:
	frames = int(arg("frames", 110))
	var best := -99.0
	var h: Vector2i = col.home
	for y in range(h.y - 45, h.y + 46):
		for x in range(h.x - 45, h.x + 46):
			if calm_air(Vector2i(x, y), 14) < 0.99:
				continue
			if terrain(x, y) != T.FOREST or terrain(x - 1, y) != T.GRASS or terrain(x - 2, y) != T.GRASS:
				continue
			var m := mix(Vector2i(x, y), 20, 11, 1)
			var v: float = 1.0 - absf(m[T.FOREST] - 0.22) * 3.0 + minf(m[T.WATER], 0.2) * 3.0 + minf(m[T.BUSH], 0.06) * 6.0 \
					- m[T.ROCK] * 3.0 - m[T.MOUNTAIN] * 4.0 - m[T.SAND] * 2.0
			if Vector2(x - h.x, y - h.y).length() < 16.0:
				v -= 1.0                       # the hero is alone: no crate, no settlers in the picture
			if v > best:
				best = v
				_tree = Vector2i(x, y)
	note("tree at %s score %.2f" % [_tree, best])
	if best < -90.0:
		push_error("no tree to fell here")
	for dy in range(-1, 2):                  # room for the trunk to fall, seen from the front
		for dx in range(-1, 5):
			if (dx != 0 or dy != 0) and terrain(_tree.x + dx, _tree.y + dy) in GROWN:
				sim.world.set_tile(posmod(_tree.x + dx, Defs.WORLD_W), _tree.y + dy, T.GRASS)
	plain_ground(Vector2(_tree) + Vector2(0.5, -0.5), float(arg("zoom", 3)))
	reveal(_tree, 60)
	hero_to(Vector2(_tree) + Vector2(-0.35, 0.5))
	run(5)
	sim.day_time = int(Defs.DAY_TICKS * float(arg("day", 0.05)))
	main._enq(Commands.gather(sim.tick, posmod(_tree.x, Defs.WORLD_W), _tree.y))
	var need: int = sim.hero_work_need("cut", _tree)
	var lead := int(arg("lead", 52))
	for i in 600:
		sim.step()
		if sim.hero_work >= need - lead:
			break
	note("work %d of %d, hero %s" % [sim.hero_work, need, Vector2(sim.hero_x, sim.hero_y) / Defs.SUB])
	main.break_fx.felled.connect(func(_t, _h):
		main._enq(Commands.gather(sim.tick, -1, 0)))         # the player lets go: the trunk stays where it fell
	_at = Vector2(_tree) + Vector2(0.5, -0.5)
	look(_at, float(arg("zoom", 3)))

func _setup_fire() -> void:
	frames = int(arg("frames", 110))
	var h: Vector2i = col.home
	reveal(h, 60)
	_tpf = int(arg("tpf", 7))                 # evening falls while they build
	var f := h + Vector2i(int(arg("fx", 3)), int(arg("fy", 2)))
	for r in 6:
		if col.placement_error("campfire", f.x, f.y) == "":
			break
		f += Vector2i(1, 0)
	var id: int = col.place_checked("campfire", f.x, f.y)
	note("fire %d at %s" % [id, f])
	hero_to(Vector2(f) + Vector2(-1.6, 1.3))
	var b = col.building(id)
	var full: int = Defs.build_of(b) * 100
	var k := 0                    # by day the settlers bring the wood and build it nearly up; they finish it on camera
	while not b.done and int(b.progress) < full - int(arg("left", 230)) * 100 and k < 4000:
		sim.step()
		k += 1
	note("built up in %d ticks" % k)
	calm_sky()
	sim.day_time = Defs.NIGHT_START + int(arg("dt", -880))
	note("fire done=%s progress %d of %d" % [b.done, int(b.progress), full])
	if not b.done and arg("force") != "":
		col.debug_complete(id)
	_at = Vector2(f) + Vector2(0.5, 0.0)
	look(_at, float(arg("zoom", 3)))

func frame(i: int) -> void:
	for k in _tpf - 1:
		sim.step()
	if _tpf > 1:
		sim.events.clear()
	look(_at + _dir * float(i - frames / 2) * float(arg("pan", 0.5)) / (Defs.TILE_PX * main.zoom), main.zoom)
