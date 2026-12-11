extends Node
## Lane v021-farzoom: proof shots of the far-view cache (chunk_renderer.gd FarTile) against the direct path.
##   <godot> --path . --seed=S --worldgen=2 --bench=60 --bench-farshots=DIR --resolution 1280x720
## bench.gd adds this node (and stops itself). Waits for the planet bake, finds a coast (water beside land) near
## the hero, teleports there, then at 0.25x and 0.5x saves DIR/<seed>_<zoom>_<cache>_<what>.png:
##   still: cache on, then off right after (same spot, same frame time); pan_a / pan_b: walking right, 2 frames
##   apart; night (0.25x and 0.5x, on and off). Prints FARSHOT diff lines: on vs off (still) next to the
##   off-vs-off noise floor 2 frames apart (water, units and sway move by themselves), and writes the on-vs-off
##   difference x4 as DIR/<seed>_<zoom>_diff.png. Then quits.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const BiomeBake = preload("res://game/art/biome_bake.gd")

var main
var out_dir := ""
var _tag := ""

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	get_viewport().gui_disable_input = true
	_run.call_deferred()

func _run() -> void:
	var sim = main.sim
	_tag = str(sim.seed)
	main.mouse_override = Vector2(-4000, -4000)
	await _wait(2.0)
	for i in 60:                                   # the landing bake (worker threads) swaps in when done
		var p = BiomeBake.current()
		if p != null and (p.gen1 or sim.world.gen_ver < 2 or p.baked.size() > 0) and main.chunks.get("_bake") == null:
			break
		await _wait(0.5)
	var spot := _coast(sim)
	print("FARSHOT %s: coast spot %s (hero %s)" % [_tag, spot, sim.hero_tile()])
	sim.enqueue(Commands.cheat(sim.tick, "tp", [spot.x, spot.y]))
	await _wait(1.0)
	var h: Vector2i = sim.hero_tile()
	sim.explore.reveal_disc(sim.world, h.x, h.y, 700)
	await _wait(4.0)
	for z in [0.25, 0.5]:
		var zn := "z%03d" % int(z * 100)
		main._set_zoom(z)
		await _wait(2.5)
		await _pair(zn, "still")
		for on in [true, false]:
			_cache(on)
			await _wait(0.4)
			main._held[KEY_D] = true               # walk right: the camera pans with the hero
			await _wait(0.8)
			var cn := "on" if on else "off"
			await _shot("%s_%s_pan_a" % [zn, cn])
			await _frames(2)
			await _shot("%s_%s_pan_b" % [zn, cn])
			main._held[KEY_D] = false
			await _wait(0.4)
		print("FARSHOT %s %s: far=%s tiles=%d renders=%d drops=%d period=%d" % [_tag, zn, str(main.chunks.far),
			main.chunks._ftiles.size(), main.chunks.far_renders, main.chunks.far_drops, main.chunks.far_period()])
	sim.day_time = Defs.NIGHT_START + 900          # night (view only: the shot run is no sim record)
	await _wait(3.0)
	for z in [0.25, 0.5]:
		var zn := "z%03d" % int(z * 100)
		main._set_zoom(z)
		await _wait(2.5)
		await _pair(zn, "night")
	_cache(true)
	print("FARSHOT done")
	get_tree().quit()

## Cache on, then off at the same spot: both saved, the difference measured against the off-vs-off floor.
func _pair(zn: String, what: String) -> void:
	_cache(true)
	await _frames(3)
	var a: Image = await _shot("%s_on_%s" % [zn, what])
	_cache(false)
	await _frames(3)
	var b: Image = await _shot("%s_off_%s" % [zn, what])
	await _frames(2)
	var c: Image = await _grab()
	var d := _diff(a, b, true)
	var f := _diff(b, c, false)
	_save(d[2], "%s_%s_diff" % [zn, what])
	print("FARSHOT %s %s %s: on vs off: %.3f%% px differ (>24), mean %.3f | off vs off 2 frames later: %.3f%%, mean %.3f" % [
		_tag, zn, what, d[0], d[1], f[0], f[1]])
	_cache(true)

func _cache(on: bool) -> void:
	main.chunks.farcache_on = on
	main.chunks._set_far(on and main.zoom < main.chunks.FAR_ZOOM)

## [% pixels whose largest channel differs by more than 24, mean abs channel difference, diff image x4].
func _diff(a: Image, b: Image, img: bool) -> Array:
	var da := a.get_data()
	var db := b.get_data()
	var n := mini(da.size(), db.size())
	var bpp := 4 if a.get_format() == Image.FORMAT_RGBA8 else 3
	var out := PackedByteArray()
	if img:
		out.resize(n / bpp * 3)
	var big := 0
	var sum := 0
	var i := 0
	var o := 0
	while i + 2 < n:
		var r := absi(da[i] - db[i])
		var g := absi(da[i + 1] - db[i + 1])
		var bl := absi(da[i + 2] - db[i + 2])
		sum += r + g + bl
		if maxi(r, maxi(g, bl)) > 24:
			big += 1
		if img:
			out[o] = mini(255, r * 4)
			out[o + 1] = mini(255, g * 4)
			out[o + 2] = mini(255, bl * 4)
		o += 3
		i += bpp
	var px := maxf(1.0, n / bpp)
	var im: Image = Image.create_from_data(a.get_width(), a.get_height(), false, Image.FORMAT_RGB8, out) if img else null
	return [100.0 * big / px, sum / (px * 3.0), im]

## The water / land coast nearest the hero (coarse search): a spot whose 9x9 sample (6 tiles apart) is 30-70% water.
func _coast(sim) -> Vector2i:
	var ch = main.chunks
	ch._far_kinds()
	var h: Vector2i = sim.hero_tile()
	if ch._fkind.is_empty():
		return h
	var best := h
	var bd := 1e18
	for dy in range(-1536, 1537, 48):
		for dx in range(-1536, 1537, 48):
			var d := float(dx * dx + dy * dy)
			if d >= bd:
				continue
			var x := posmod(h.x + dx, Defs.WORLD_W)
			var y := clampi(h.y + dy, Defs.POLAR_BAND + 200, Defs.WORLD_H - 1 - Defs.POLAR_BAND - 200)
			var w := 0
			for j in range(-4, 5):
				for i in range(-4, 5):
					if ch._fkind[sim.world.tile(posmod(x + i * 6, Defs.WORLD_W), y + j * 6) & 127] != 0:
						w += 1
			if w >= 24 and w <= 57:
				bd = d
				best = Vector2i(x, y)
	return best

func _frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw

func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout

func _grab() -> Image:
	await RenderingServer.frame_post_draw
	return get_viewport().get_texture().get_image()

func _shot(name: String) -> Image:
	var img: Image = await _grab()
	_save(img, name)
	return img

func _save(img: Image, name: String) -> void:
	if img == null:
		return
	var p := out_dir.path_join("%s_%s.png" % [_tag, name])
	img.save_png(p)
	print("FARSHOT shot " + p)
