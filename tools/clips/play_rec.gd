extends SceneTree
## Landing-page gameplay footage of the REAL game (WINDOWED: needs a renderer; cloud: xvfb). Run with
## --fixed-fps 30 so the sim and the renderer advance exactly 1/30 s per frame (deterministic, seed-stable).
##   <godot> --path . --resolution 1280x720 --fixed-fps 30 -s tools/clips/play_rec.gd -- --no-title --seed=1 \
##       --out=DIR --clip=day|night|map|build --start=<s> --frames=<N> [--every=<k>]
## Builds the bench colony (game/bench.gd build_colony: every stage 2 building, staffed and stocked) plus
## bench's powered stage 3 block (_s3_setup), as `--bench-s3` does; then per clip:
##   day    noon, HUD hidden (F1), 2x zoom, camera between the stage 2 colony and the stage 3 block
##   night  the same spot after dark: shelters, campfires and lamps lit
##   map    the map view (M) with land explored along a few walked routes and the fog beyond; HUD shown;
##          the map centre circles slowly (one circle = one clip, so the pan itself loops)
##   build  new construction sites next to the colony at 2x speed: colonists haul and build them
## Waits <start> seconds of game, then saves DIR/<clip>/f00000.png.. (every k-th frame: stills to pick timing).

const Bench = preload("res://game/bench.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")

var out := "user://clips"
var clip := "day"
var start := 6.0
var frames := 30
var every := 1
var delivered := 60              # build: % of the house's materials already on site
var _site := 0                  # build: the house site's id (CLIP done_frame is printed when it finishes)
var period := 0                  # map: frames per circle of the pan (= the clip length, so the pan loops)
var main
var bench
var _map_c := Vector2.ZERO
var _map_r := 0.0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		var v: String = kv[1] if kv.size() > 1 else ""
		match kv[0]:
			"out": out = v
			"clip": clip = v
			"start": start = float(v)
			"frames": frames = int(v)
			"every": every = maxi(1, int(v))
			"period": period = int(v)
			"delivered": delivered = int(v)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _frames(k: int) -> void:
	for i in k:
		await process_frame

func _run() -> void:
	await _frames(60)
	var sim = main.sim
	var c = sim.colony
	var home: Vector2i = c.home
	Bench.build_colony(sim, 12)
	bench = Bench.new()
	bench.main = main
	bench._s3_setup(sim)          # sim.step()s build_colony's commands, places + staffs the stage 3 block, noon
	var s3: Vector2i = bench._s3_base
	main.mouse_override = Vector2(-4000, -4000)
	root.gui_disable_input = true
	var spot: Vector2i = (home + s3 + Vector2i(9, 3)) / 2 + Vector2i(-7, 0)   # the town fills the frame
	sim.enqueue(Commands.cheat(sim.tick, "tp", [spot.x, spot.y]))
	print("CLIP setup seed home %s s3 %s spot %s pop %d" % [home, s3, spot, c.population()])
	main._set_zoom(2.0)
	main.hud_hidden = clip != "map"
	match clip:
		"night":
			sim.day_time = Defs.NIGHT_START + 30 * 50       # 50 s after dusk: dark, fires and lamps lit
		"map":
			sim.day_time = Defs.NIGHT_START / 2
			_explore(sim, home)
		"build":
			sim.day_time = Defs.NIGHT_START / 2 - 30 * 60
			_sites(sim, spot)
			sim.enqueue(Commands.set_speed(sim.tick, 2))
		_:
			sim.day_time = Defs.NIGHT_START / 2 - 30 * 60   # late morning: the whole clip is bright day
	await _frames(int(start * 30))
	if clip == "map":
		var mi: int = main.menus.slot_of("map")
		main.press_menu(mi)
		await _frames(20)
		main.map_view.zoom_at(Vector2(root.size) * 0.5, 1)
		main.map_view.center_on(float(home.x), float(home.y))
		await _frames(30)
		_map_c = Vector2(home)
		_map_r = 18.0
	var dir := out.path_join(clip)
	DirAccess.make_dir_recursive_absolute(dir)
	var t0 := Time.get_ticks_msec()
	for i in frames:
		if clip == "map":
			var a := TAU * float(i) / float(period if period > 0 else frames)
			main.map_view.center_on(_map_c.x + _map_r * cos(a), _map_c.y + _map_r * sin(a))
		await RenderingServer.frame_post_draw
		if _site != 0 and c.building(_site) != null and c.building(_site).done:
			print("CLIP done_frame %d" % i)
			_site = 0
		if i % every == 0:
			root.get_texture().get_image().save_png(dir.path_join("f%05d.png" % (i / every)))
		if i % 150 == 0:
			print("CLIP rec %s frame %d/%d day_time %d pop %d (%d ms)" % [clip, i, frames, sim.day_time, c.population(), Time.get_ticks_msec() - t0])
	print("CLIP rec %s done %d frames" % [clip, frames])
	quit()

## Land explored along a few routes out from home, as after some walks (map view: explored vs fog).
func _explore(sim, home: Vector2i) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for route in 5:
		var p := Vector2(home)
		var ang := TAU * route / 5.0 + rng.randf_range(-0.3, 0.3)
		for step in 26:
			ang += rng.randf_range(-0.35, 0.35)
			p += Vector2(cos(ang), sin(ang)) * 9.0
			sim.explore.reveal_disc(sim.world, int(p.x), int(p.y), 14)
	sim.explore.reveal_disc(sim.world, home.x, home.y, 40)

## A house site in the open grass beside the town, materials partly delivered, and idle colonists (the bench
## staffs everyone) who carry the rest and build it: the scaffold, the supply bar and the build bar fill.
func _sites(sim, spot: Vector2i) -> void:
	var c = sim.colony
	for r in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS, Defs.Res.CUT_STONE]:
		c.stock[r] = maxi(int(c.stock[r]), 200)
	c.add_colonists(6)
	var at := spot + Vector2i(5, -3)
	for ring in range(0, 14):
		for k in 16:
			var a := TAU * k / 16.0
			var p := at + Vector2i(roundi(cos(a) * ring), roundi(sin(a) * ring * 0.6))
			if c.placement_error("house", p.x, p.y) == "":
				var id: int = c.place("house", p.x, p.y)
				if id != 0:
					var b = c.building(id)
					var cost: Array = Defs.bdef("house").cost
					for r in cost.size():
						b.delivered[r] = int(cost[r]) * delivered / 100
					_site = id
					print("CLIP site house at %s id %d (%d%% delivered)" % [p, id, delivered])
					return
	print("CLIP site: no room")
