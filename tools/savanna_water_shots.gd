extends SceneTree
## The real game (main.tscn) beside a lake of the home planet: by day and night, as far out as the wheel goes, the coast
## close up, and the big map; the minimap is on. For the savanna's water, with a temperate lake to compare it with.
##   <godot> --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/savanna_water_shots.gd -- --no-title --out=shots --tag=new
## --only=savanna:11,temperate:1 (landscape:seed). Files: <tag>_<landscape>_<day|night|far|farnight|coast|map>.png.
## Prints a WATERSHOT line per picture, with the mean colour of open water and open ground on it, then WATERSHOT DONE.

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const T = Defs.Terrain
const NOON := Defs.NIGHT_START / 2
const MIDNIGHT := (Defs.NIGHT_START + Defs.DAY_TICKS) / 2

var main
var out := "shots"
var tag := "new"
var only := "savanna:11,temperate:1"

func _initialize() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--only="):
			only = a.substr(7)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	main.mouse_override = Vector2(-4000, -4000)
	await _wait(1.5)
	var n := 0
	for pair in only.split(","):
		var a := pair.split(":")
		var b := Biomes.KEYS.find(a[0])
		main.start_new_game(int(a[1]), 0, -1, 2)
		var s = main.sim
		s.sun_on = false
		var lake := _find(s, b)
		if lake.x < 0:
			print("WATERSHOT BAD %s: no lake" % pair)
			continue
		_hero_to(s, lake)
		await _wait(1.0)
		for i in 400:
			if not main.chunks.bake_pending():
				break
			await _wait(0.25)
		s.explore.reveal_disc(s.world, lake.x, lake.y, 300)
		if main.minimap != null and not main.minimap.visible:
			main.toggle_minimap()
		await _wait(3.0)
		for z: Array in [["day", NOON, 1.0], ["night", MIDNIGHT, 1.0], ["farnight", MIDNIGHT, main.ZOOM_MIN], ["far", NOON, main.ZOOM_MIN], ["coast", NOON, 2.0]]:
			main._set_zoom(z[2])
			s.day_time = z[1]
			await _wait(4.0)
			await _shot(s, a[0], z[0], z[2])
			n += 1
		main._set_zoom(1.0)
		main.open_map()
		await _wait(3.0)
		await _shot(s, a[0], "map", 0.0)
		n += 1
		main.close_map()
		await _wait(0.5)
	print("WATERSHOT DONE %s pictures=%d" % [tag, n])
	quit()

## A place beside a lake of landscape b with water, shore and open ground in one screen: the best of the areas of that
## landscape nearest to home.
func _find(s, b: int) -> Vector2i:
	var h: Vector2i = s.colony.home
	var spots: Array = []
	for y in range(96, Defs.WORLD_H - 96, 64):
		for x in range(0, Defs.WORLD_W, 64):
			if s.world.gen.biome_at(x, y) == b:
				var dx: int = absi(x - h.x)
				spots.append([mini(dx, Defs.WORLD_W - dx) + absi(y - h.y), y, x])
	spots.sort()
	var best := Vector2i(-1, -1)
	var most := 0.0
	for i in mini(40, spots.size()):
		for oy in range(-32, 32, 8):
			for ox in range(-32, 32, 8):
				var c := Vector2i(posmod(spots[i][2] + ox, Defs.WORLD_W), spots[i][1] + oy)
				if not s.world.passable(c.x, c.y):
					continue
				var n := {T.WATER: 0.0, T.SAND: 0.0, T.GRASS: 0.0}
				for y in range(-9, 10, 3):
					for x in range(-18, 19, 3):
						var tx := posmod(c.x + x, Defs.WORLD_W)
						var k: int = s.world.tile(tx, c.y + y)
						if n.has(k) and s.world.biome(tx, c.y + y) == b:
							n[k] += 1.0 / 91.0
				if n[T.WATER] < 0.1:
					continue
				var v := minf(n[T.WATER], 0.35) + minf(n[T.SAND], 0.15) + minf(n[T.GRASS], 0.4)
				if v > most:
					most = v
					best = c
		if most > 0.8:
			break
	print("WATERSHOT %s seed %d stands at %s (home %s), score %.2f, %d areas" % [Biomes.KEYS[b], s.seed, best, h, most, spots.size()])
	return best

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = t.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

func _shot(s, who: String, view: String, zoom: float) -> void:
	await RenderingServer.frame_post_draw
	var im: Image = root.get_texture().get_image()
	im.convert(Image.FORMAT_RGB8)
	var name := "%s_%s_%s.png" % [tag, who, view]
	im.save_png(out.path_join(name))
	print("WATERSHOT %s water #%s ground #%s" % [name, _mean(s, im, zoom, T.WATER), _mean(s, im, zoom, T.GRASS)])

## The mean colour of the tiles of one ground that have only the same round them, near the middle of the screen.
func _mean(s, im: Image, zoom: float, k: int) -> String:
	if zoom <= 0.0:
		return "-"
	var h := Vector2i(floori(float(s.hero_x) / Defs.SUB), floori(float(s.hero_y) / Defs.SUB))
	var px := Defs.TILE_PX * zoom
	var sum := Vector3.ZERO
	var n := 0
	for y in range(-7, 8):
		for x in range(-12, 13):
			var all := true
			for oy in range(-1, 2):
				for ox in range(-1, 2):
					if s.world.tile(posmod(h.x + x + ox, Defs.WORLD_W), h.y + y + oy) != k:
						all = false
			var p := Vector2(im.get_width() / 2.0 + x * px, im.get_height() / 2.0 + y * px)
			if not all or p.x < 0 or p.y < 0 or p.x >= im.get_width() or p.y >= im.get_height():
				continue
			for j in 16:
				var q := p + Vector2((j % 4 - 1.5) * px / 5.0, (j / 4 - 1.5) * px / 5.0)
				if q.x < 0 or q.y < 0 or q.x >= im.get_width() or q.y >= im.get_height():
					continue
				var c := im.get_pixelv(Vector2i(q))
				sum += Vector3(c.r, c.g, c.b)
				n += 1
	if n == 0:
		return "none"
	sum /= n
	return Color(sum.x, sum.y, sum.z).to_html(false)

func _wait(t: float) -> void:
	await create_timer(t).timeout
