extends SceneTree
## Lane v021-treefall: proof shots that a chopped biome tree keeps its own look standing, mid-fall and on the ground.
## Boots main.tscn on a gen-2 world, waits for the biome bake, then finds FOREST tiles whose standing sprite is a
## biome tree (bio/<key>/...): look A = a needle tree, look B = another biome's non-needle tree, look C = a third
## biome if there is one. For each: teleport the hero 3 tiles off, reveal around it, then
##   <look>_1_standing    the tree as it stands
##   <look>_2_fall_<ms>   the real fall (break_fx marks the work, then the sim's own hero_harvest fells the tree and
##                        drops the TRUNK pile; break_fx sees the tile change and drops the worked sprite)
##   <look>_3_ground      the lying trunk (ground_items_layer, after break_fx hands the tile back)
## Each shot is 1280x720 plus "<name>_crop.png": 360x240 around the tree's foot, x3 nearest.
## A falls east (worker west of it), B falls south (worker north), C falls north (worker south).
## Logs "TREEFALL LOOK <tag> <tile> <sprite>", "TREEFALL SHOT <name>" and "TREEFALL DONE".
## Usage: <godot> --path . --resolution 1280x720 -s tools/qa/treefall_shots.gd -- --no-title --worldgen=2 --seed=S --out=DIR
## Cloud: tools/qa/cloud_treefall_shots.sh

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const BiomeBake = preload("res://game/art/biome_bake.gd")
const T = Defs.Terrain
const TPX := Defs.TILE_PX
const NEEDLE := ["pine", "spruce", "fir", "larch", "juniper", "cypress"]
const FROM := [Vector2i(-1, 0), Vector2i(0, -1), Vector2i(0, 1)]   # worker offset per look: falls E, S, N
const FALL_MS := [120, 260, 420]

var main
var out := "shots"
var _shots := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _wait(s: float) -> void:
	await create_timer(s).timeout

func _frame() -> void:
	await process_frame

func _run() -> void:
	await _wait(3.0)
	var sim = main.sim
	main.mouse_override = Vector2(-4000, -4000)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	for i in 80:
		var p = BiomeBake.current()
		if p != null and (p.gen1 or sim.world.gen_ver < 2 or p.baked.size() > 0) and main.chunks.get("_bake") == null:
			break
		await _wait(0.5)
	print("TREEFALL gen %d seed %s" % [sim.world.gen_ver, sim.seed])
	var looks := _find(sim)
	if looks.is_empty():
		print("TREEFALL FAIL no biome trees found")
	for i in looks.size():
		await _look(sim, "abc"[i], looks[i], FROM[i])
	print("TREEFALL SHOTS %d" % _shots)
	print("TREEFALL DONE")
	quit()

## Up to 3 [tile, sprite name] in different biomes, the first a needle tree, all with the worker tile and 3 tiles
## around clear of other trees in the fall direction (so the trunk is not hidden behind a neighbour).
func _find(sim) -> Array:
	var h: Vector2i = sim.hero_tile()
	var needle := []
	var other := {}
	var r := 2
	while r < 500 and (needle.is_empty() or other.size() < 2):
		for k in 8 * r:
			var p := _ring(h, r, k)
			if p.y < 4 or p.y >= Defs.WORLD_H - 4 or sim.world.tile(p.x, p.y) != T.FOREST:
				continue
			var sp: Array = main.objects.object_sprite(p.x, p.y, T.FOREST)
			if sp.is_empty() or not String(sp[0]).begins_with("bio/"):
				continue
			var nm := String(sp[0])
			var key := nm.get_slice("/", 1)
			var word := nm.get_slice("/", 2).rstrip("0123456789").get_slice("_", 0)
			var nd := NEEDLE.has(word)
			if nd and needle.is_empty() and _clear(sim, p, FROM[0]):
				needle = [p, nm, key]
			elif not nd and not other.has(key) and (needle.is_empty() or key != needle[2]) and other.size() < 2 \
					and _clear(sim, p, FROM[1 + other.size()]):
				other[key] = [p, nm, key]
		r += 1
	var res := []
	if not needle.is_empty():
		res.append(needle)
	for k in other:
		res.append(other[k])
	return res

func _ring(c: Vector2i, r: int, k: int) -> Vector2i:
	var side := k / (2 * r)
	var o := k % (2 * r)
	match side:
		0: return c + Vector2i(-r + o, -r)
		1: return c + Vector2i(r, -r + o)
		2: return c + Vector2i(r - o, r)
	return c + Vector2i(-r, r - o)

## A lone tree: no other tree within 2 tiles of it nor of the 4 tiles it falls over (nothing hides it), and the
## worker tile is land.
func _clear(sim, p: Vector2i, from: Vector2i) -> bool:
	var w := p + from
	if sim.world.tile(w.x, w.y) == T.WATER:
		return false
	for i in range(0, 5):
		var q := p - from * i
		for dy in range(-3, 3):
			for dx in range(-2, 3):
				var e := q + Vector2i(dx, dy)
				if e != p and sim.world.tile(e.x, e.y) == T.FOREST:
					return false
	return true

func _look(sim, tag: String, look: Array, from: Vector2i) -> void:
	var p: Vector2i = look[0]
	print("TREEFALL LOOK %s %s %s (worker at %s)" % [tag, p, look[1], p + from])
	var stand := p + from * 3 + Vector2i(0, 2)                    # hero off to the side: not in front of the tree
	sim.enqueue(Commands.cheat(sim.tick, "tp", [stand.x, stand.y]))
	await _wait(1.0)
	var h: Vector2i = sim.hero_tile()
	sim.explore.reveal_disc(sim.world, h.x, h.y, 40)
	await _wait(2.5)
	await _shot(tag + "_1_standing", p, h)
	var w := p + from
	var who := Vector2(w.x * TPX + 16, w.y * TPX + 26)
	var key := Defs.tkey(p.x, p.y)
	for i in 20:                                                   # a worker chops for a moment (the tree shakes)
		main.break_fx.debug_work(key, 0.4 + i * 0.03, who)
		await _frame()
	main.break_fx.debug_work(key, 1.0, who)
	sim.colony.hero_harvest(p, w)                                  # the sim's own felling: tile changes + TRUNK pile
	print("TREEFALL felled %s -> tile %d" % [p, sim.world.tile(p.x, p.y)])
	var t0 := Time.get_ticks_msec()
	for ms in FALL_MS:
		while Time.get_ticks_msec() - t0 < ms:
			await _frame()
		await _shot("%s_2_fall_%d" % [tag, ms], p, h)
	await _wait(3.0)
	await _shot(tag + "_3_ground", p, h)

func _shot(name: String, p: Vector2i, h: Vector2i) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out, name])
	# crop around the tree's foot on screen (break_fx's own world -> local map, then its canvas transform)
	var z: float = root.get_viewport().get_canvas_transform().x.x
	var bf = main.break_fx
	var c: Vector2 = bf.get_global_transform_with_canvas() * bf._local(float(p.x * TPX + 16), float(p.y * TPX + 26))
	var rc := Rect2i(Vector2i(c) - Vector2i(180, 150), Vector2i(360, 240)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if rc.has_area():
		var cr := img.get_region(rc)
		cr.resize(cr.get_width() * 3, cr.get_height() * 3, Image.INTERPOLATE_NEAREST)
		cr.save_png("%s/%s_crop.png" % [out, name])
	_shots += 1
	print("TREEFALL SHOT %s (zoom %.2f, tree foot on screen %s)" % [name, z, c])
