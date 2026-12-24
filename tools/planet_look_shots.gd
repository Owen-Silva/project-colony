extends SceneTree
## Lane planet-look: the real game (main.tscn) on the home planet and four others, by day and by night, close, far out
## and on the big map. One contact sheet per view puts home beside the others.
##   <godot> --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/planet_look_shots.gd -- --no-title --out=shots --tag=720
## Files: <tag>_<planet>_<day|night|far|farnight|map>.png, sheet_<tag>_<view>.png (two across: home dry, cold wet, low red).
## Prints PLANETSHOT lines (mean luma of every shot; night luma beside home's says whether a sky makes it harder to see).

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const LookSim = preload("res://tests/planet_look_sim.gd")
const B = Biomes.B
const Mod = Biomes.Mod

## [name, seed, biomes, pal (one per biome), sky, warmth, moist, water, suns, moons, real sun on]
const PLANETS := [
	["home", 77, [], [], 0, 0, 0, 0, 0, 0, false],
	["dry", 102, [B.SAVANNA, B.DESERT, B.BADLANDS, B.STEPPE], [21, 21, 37, 26], 3, 1, -1, -1, 0, 0, false],
	["cold", 104, [B.TAIGA, B.TUNDRA, B.STEPPE], [42, 42, 21], 2, -2, 0, 0, 0, 2, false],
	["wet", 105, [B.JUNGLE, B.SWAMP, B.BAMBOO], [55, 23, 55], 1, 1, 1, 1, 0, 0, false],
	["low", 106, [B.AUTUMN, B.BLOSSOM, B.HIGHLANDS], [26, 38, 21], 0, 0, 0, -1, 0, 0, false],
	["red", 104, [B.TAIGA, B.TUNDRA, B.STEPPE], [42, 42, 21], 2, -2, 0, 0, 2, 2, true],
]

var main
var out := "shots"
var tag := "720"
var only := ""
var _tiles := {}                   # view -> [Image]

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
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

func _params(row: Array) -> Dictionary:
	if (row[2] as Array).is_empty():
		return {}
	var p := Params.neutral(PackedByteArray(row[2]))
	p.pal = PackedByteArray(row[3])
	p.sky = row[4]
	p.warmth = row[5]
	p.moist = row[6]
	p.water = row[7]
	p.mods = Biomes.mod_set(Biomes.mod_set(0, Mod.SUNS, row[8]), Mod.MOONS, row[9])
	var bad := Params.problem(p)
	if bad != "":
		print("PLANETSHOT BAD PARAMS %s: %s" % [row[0], bad])
	return p

func _run() -> void:
	main.mouse_override = Vector2(-4000, -4000)
	await _wait(1.5)
	for row in PLANETS:
		if only != "" and not only.split(",").has(row[0]):
			continue
		var s = LookSim.land(row[1], _params(row))
		s.sun_on = row[10]
		main._attach(s)
		await _wait(1.0)
		for i in 200:
			if not main.chunks.bake_pending():
				break
			await _wait(0.25)
		var h: Vector2i = s.hero_tile()
		s.explore.reveal_disc(s.world, h.x, h.y, 420)
		print("PLANETSHOT %s seed %d land %s sky %d pal %s biome here %d" % [row[0], row[1], h, s.world.planet_sky(),
			s.world.planet_pal().hex_encode(), s.world.gen.biome_at(h.x, h.y)])
		await _wait(4.0)
		await _pair(row[0], "day", "night", 1.0)
		await _pair(row[0], "far", "farnight", 0.5)
		main._set_zoom(1.0)
		_clock(Defs.NIGHT_START / 2)
		main.open_map()
		await _wait(3.0)
		await _shot(row[0], "map")
		main.close_map()
	for v in _tiles:
		_sheet(v)
	print("PLANETSHOT DONE %s" % tag)
	quit()

func _pair(who: String, day: String, night: String, z: float) -> void:
	main._set_zoom(z)
	_clock(Defs.NIGHT_START / 2)
	await _wait(2.5)
	await _shot(who, day)
	_clock(Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2)
	await _wait(1.0)
	await _shot(who, night)

## The LOCAL clock at the hero (the shot run is no sim record).
func _clock(t: int) -> void:
	var s = main.sim
	s.day_time = t
	if s.sun_on:
		s.day_time = posmod(t - (s.local_time_at(s.hero_tile().x) - t), Defs.DAY_TICKS)

func _shot(who: String, view: String) -> void:
	await RenderingServer.frame_post_draw
	var im: Image = root.get_texture().get_image()
	im.convert(Image.FORMAT_RGB8)
	im.save_png(out.path_join("%s_%s_%s.png" % [tag, who, view]))
	var t := im.duplicate() as Image
	t.resize(960, 540, Image.INTERPOLATE_LANCZOS)
	if not _tiles.has(view):
		_tiles[view] = []
	_tiles[view].append(t)
	var d := im.duplicate() as Image
	d.resize(64, 36, Image.INTERPOLATE_BILINEAR)
	var l := 0.0
	for y in 36:
		for x in 64:
			l += d.get_pixel(x, y).get_luminance()
	print("PLANETSHOT %s %s %s luma %.3f" % [tag, who, view, l / 2304.0])

func _sheet(view: String) -> void:
	var ts: Array = _tiles[view]
	var sh := Image.create_empty(960 * 2, 540 * ceili(ts.size() / 2.0), false, Image.FORMAT_RGB8)
	for i in ts.size():
		sh.blit_rect(ts[i], Rect2i(0, 0, 960, 540), Vector2i(960 * (i % 2), 540 * (i / 2)))
	sh.save_png(out.path_join("sheet_%s_%s.png" % [tag, view]))

func _wait(s: float) -> void:
	await create_timer(s).timeout
