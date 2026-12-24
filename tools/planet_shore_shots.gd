extends SceneTree
## Lane planet-shore: the real game (main.tscn) beside a lake on planets of one landscape, in the palettes where the water
## was hardest to tell from the land: by day and night, close and as far out as the wheel goes, on the big map and in the
## window that picks a landing place. Other pairs: --only=highlands:1:3,savanna:0:1 (landscape:ground:water).
##   <godot> --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/planet_shore_shots.gd -- --no-title --out=shots --tag=720
## Files: <tag>_<landscape>_g<g>w<w>_<day|night|far|farnight|map|land>.png. Prints SHORESHOT lines.

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const LookSim = preload("res://tests/planet_look_sim.gd")
const Look = preload("res://tests/planet_shore_look.gd")
const LandingPicker = preload("res://ui/landing_picker.gd")
const T = Defs.Terrain

const WORST := "savanna:0:1,savanna:1:1,savanna:2:3,highlands:1:3,badlands:1:2,swamp:0:1,steppe:0:1,autumn:1:3"

## The landing window's search, already finished: the places are there.
class Found:
	var world = null
	var spots: Array = []
	var done := true
	func step() -> void:
		pass

var main
var out := "shots"
var tag := "720"
var only := WORST

func _initialize() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--only=") and a.length() > 7:
			only = a.substr(7)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	main.mouse_override = Vector2(-4000, -4000)
	await _wait(1.5)
	for pair in only.split(","):
		var a := pair.split(":")
		var b := Biomes.KEYS.find(a[0])
		var p := Params.neutral(PackedByteArray([b]))
		p.pal = PackedByteArray([Params.pal_pack(0, int(a[1]), int(a[2]))])
		var bad := Params.problem(p)
		if b < 0 or bad != "":
			print("SHORESHOT BAD %s: %s" % [pair, bad])
			continue
		var s = LookSim.land(102, p)
		s.sun_on = false
		var lake := _lake(s, b)
		main._attach(s)
		_hero_to(s, lake)
		await _wait(1.0)
		for i in 200:
			if not main.chunks.bake_pending():
				break
			await _wait(0.25)
		s.explore.reveal_disc(s.world, lake.x, lake.y, 300)
		await _wait(3.0)
		var who := "%s_g%sw%s" % [a[0], a[1], a[2]]
		for z: Array in [["day", "night", 1.0], ["far", "farnight", main.ZOOM_MIN]]:
			main._set_zoom(z[2])
			s.day_time = Look.NOON
			await _wait(2.0)
			await _shot(who, z[0])
			s.day_time = Look.MIDNIGHT
			await _wait(1.0)
			await _shot(who, z[1])
		main._set_zoom(1.0)
		s.day_time = Look.NOON
		main.open_map()
		await _wait(3.0)
		await _shot(who, "map")
		main.close_map()
		var pk := LandingPicker.new()
		root.add_child(pk)
		var f := Found.new()
		f.world = s.world
		f.spots = [lake]
		pk.open({"to": 1, "planet": "There"}, f, s.explore, func(_x: int, _y: int) -> String: return "", [])
		await _wait(2.5)
		await _shot(who, "land")
		pk.close()
		pk.queue_free()
		await _wait(0.2)
	print("SHORESHOT DONE %s" % tag)
	quit()

## A place to stand beside a lake that shows water, shore and open ground of landscape b in one screen.
func _lake(s, b: int) -> Vector2i:
	var h: Vector2i = s.hero_tile()
	var best := h
	var most := -1.0
	for oy in range(-160, 161, 8):
		for ox in range(-240, 241, 8):
			var c := h + Vector2i(ox, oy)
			if c.y < 40 or c.y > Defs.WORLD_H - 40 or not s.world.passable(posmod(c.x, Defs.WORLD_W), c.y):
				continue
			var n := {T.WATER: 0.0, T.SAND: 0.0, T.GRASS: 0.0}
			for y in range(-9, 10, 3):
				for x in range(-18, 19, 3):
					var tx := posmod(c.x + x, Defs.WORLD_W)
					var k: int = s.world.tile(tx, c.y + y)
					if n.has(k) and s.world.biome(tx, c.y + y) == b:
						n[k] += 1.0 / 91.0
			var v := minf(n[T.WATER], 0.3) + 2.0 * minf(n[T.SAND], 0.15) + minf(n[T.GRASS], 0.4) - 0.0002 * (absi(ox) + absi(oy))
			if v > most:
				most = v
				best = Vector2i(posmod(c.x, Defs.WORLD_W), c.y)
	print("SHORESHOT %s stands at %s (from %s), score %.2f" % [Biomes.key(b), best, h, most])
	return best

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = t.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

func _shot(who: String, view: String) -> void:
	await RenderingServer.frame_post_draw
	var im: Image = root.get_texture().get_image()
	im.convert(Image.FORMAT_RGB8)
	im.save_png(out.path_join("%s_%s_%s.png" % [tag, who, view]))
	print("SHORESHOT %s_%s_%s.png" % [tag, who, view])

func _wait(s: float) -> void:
	await create_timer(s).timeout
