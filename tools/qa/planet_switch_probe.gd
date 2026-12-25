extends "res://tools/qa/space_flight_qa.gd"
## What a press on the planet button costs ("SWP .." lines): the call, then every frame until the planet stands in its own
## colours, each in its parts (main.prof, the drawing, the rest), there and back, first and later times, by day and by
## night, beside the quiet frame of the same planet. Then the pieces one at a time in a standing picture, what the finished
## looks of a planet weigh, and a hash of everything the ground is drawn from, to compare two builds.
## tools/qa/cloud_planet_switch.sh

const Fly = preload("res://tests/test_space_flights.gd")
const Commands = preload("res://sim/commands.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Art = preload("res://game/art/art.gd")
const TM = preload("res://game/art/terrain_material.gd")
const MapView = preload("res://game/map_view.gd")
const PARTS := ["view", "sim", "chunks", "layers", "sprites", "night", "hud"]

var _pre_t := 0
var _draw_us := 0
var _quiet := {}                      # "planet light" -> middle of the drawing alone, ms
var _hashes := {}                     # planet -> the hash of its looks the first time

func _say(what: String) -> void:
	print("SWP ", what)

func _pre() -> void:
	_pre_t = Time.get_ticks_usec()

func _post() -> void:
	_draw_us += Time.get_ticks_usec() - _pre_t

func _mid(a: Array) -> float:
	var b := a.duplicate()
	b.sort()
	return b[b.size() / 2] if not b.is_empty() else 0.0

## One frame: [ms, drawing ms, {part: ms}, rest ms]. Starts and ends right after process_frame.
func _one(t0: int) -> Array:
	var was: Dictionary = main.prof.duplicate()
	_draw_us = 0
	await process_frame
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var parts := {}
	var rest := ms - _draw_us / 1000.0
	for k: String in PARTS:
		parts[k] = (int(main.prof.get(k, 0)) - int(was.get(k, 0))) / 1000.0
		rest -= parts[k]
	return [ms, _draw_us / 1000.0, parts, rest]

func _parts_line(f: Array) -> String:
	var s := "%.0f ms = draw %.0f" % [f[0], f[1]]
	for k: String in PARTS:
		if f[2][k] >= 0.5:
			s += ", %s %.1f" % [k, f[2][k]]
	return s + ", rest %.1f" % f[3]

func _name(id: int) -> String:
	return "home" if id == 0 else "planet"

func _quiet_frames(what: String, n := 25) -> void:
	var all: Array = []
	var draws: Array = []
	for i in n:
		var f: Array = await _one(Time.get_ticks_usec())
		all.append(f[0])
		draws.append(f[1])
	_quiet[what] = [_mid(all), _mid(draws)]
	_say("quiet %s: frame %.0f (longest %.0f), draw %.0f (longest %.0f)" % [what, _mid(all), all.max(), _mid(draws), draws.max()])

func _objects_wait() -> int:
	return int(main.chunks.objects.pending()) if main.chunks.objects != null else 0

## Everything stands: own ground, no cover, no square or object missing, the map in its own colours.
func _stands() -> bool:
	return not main.chunks.bake_pending() and main.chunks.cover == null and _objects_wait() == 0 \
		and not MapView.palette_waits() and MapView._pal_planet == Bake.current()

## Squares on the screen without their ground.
func _holes() -> int:
	var c = main.chunks
	var px := float(Defs.CHUNK_SIZE * Defs.TILE_PX)
	var half: Vector2 = root.get_visible_rect().size / float(main.zoom) * 0.5
	var at: Vector2 = main.camera.position + Vector2(c.origin_x, c.origin_y)
	var n := 0
	for y in range(maxi(floori((at.y - half.y) / px), 0), mini(floori((at.y + half.y) / px), Defs.WORLD_HEIGHT_CHUNKS - 1) + 1):
		for x in range(floori((at.x - half.x) / px), floori((at.x + half.x) / px) + 1):
			n += int(not c._live.has(Vector2i(x, y)))
	return n

## A press and what follows until all stands (or `most` frames).
func _press_one(what: String, light: String, most := 900) -> Dictionary:
	var c = main.chunks
	var want: int = uni.target() if main.space_ui.here() == 0 else 0
	var b0: int = Bake.bakes
	var n0: int = c.built_total
	var t0 := Time.get_ticks_usec()
	main.space_ui.view.button.pressed.emit()
	var call := (Time.get_ticks_usec() - t0) / 1000.0
	var steps := ", ".join(PackedStringArray(main._att_steps))
	var pend: bool = c.bake_pending()
	var cover: bool = c.cover != null
	var set = Art.get_set()
	var first := {}
	var quiet: Array = _quiet.get("%s %s" % [_name(want), light], [0.0, 0.0])
	var out := {"call": call, "own": 0.0, "stands": 0.0, "frame": 0.0}
	_say("%s to %s: call %.1f (%s), looks there %s, cover %s, swap %.1f, extras %.1f" % [what, _name(want), call, steps, not pend, cover, 0.0 if pend else c.landing_swap_ms, 0.0 if pend else float(set.ms.get("extras", 0.0))])
	if main.space_ui.here() != want:               # it was asleep: the press wakes it first
		await qa.until(func(): return main.space_ui.here() == want, 30.0)
		_say("%s to %s: asleep, there after %.0f ms" % [what, _name(want), (Time.get_ticks_usec() - t0) / 1000.0])
		t0 = Time.get_ticks_usec()
		call = 0.0
	var from := t0
	var rows: Array = []
	var worst := [0.0, -1, null]
	for i in most:
		var built: int = c.built_total
		var was: bool = c.bake_pending()
		var f: Array = await _one(from)
		from = Time.get_ticks_usec()
		if i == 0:
			out.frame = f[0]
			f = [f[0] - call, f[1], f[2], f[3] - call]
			first = {"built": c.built_total - built, "holes": _holes(), "trees": _objects_wait()}
		elif f[0] > worst[0]:
			worst = [f[0], i + 1, f]
		if i < 5 or (was and not c.bake_pending()):
			rows.append("frame %d%s: %s, %d squares, %d live, %d objects wait" % [i + 1, " (own looks come, swap %.1f, extras %.1f)" % [c.landing_swap_ms, float(set.ms.get("extras", 0.0))] if was and not c.bake_pending() else "",
				_parts_line(f), c.built_total - built, c.loaded_count(), _objects_wait()])
		if out.own == 0.0 and not c.bake_pending():
			out.own = (Time.get_ticks_usec() - t0) / 1000.0
		if _stands():
			out.stands = (Time.get_ticks_usec() - t0) / 1000.0
			rows.append("stands after %d frames" % (i + 1))
			break
	for r: String in rows:
		_say("%s to %s: %s" % [what, _name(want), r])
	if worst[2] != null:
		_say("%s to %s: longest later frame %d: %s" % [what, _name(want), worst[1], _parts_line(worst[2])])
	_say("SUM %s to %s: press + frame %.0f (quiet %.0f, draw %.0f), own ground after %.0f, all stands after %.0f, bakes %d, squares %d, first frame %d, holes in it %d, trees wait %d" % [
		what, _name(want), out.frame, quiet[0], quiet[1], out.own, out.stands, Bake.bakes - b0, c.built_total - n0, first.built, first.holes, first.trees])
	check("%s to %s arrives and stands" % [what, _name(want)], main.space_ui.here() == want and out.stands > 0.0)
	return out

## What the ground, the sprites and the map are drawn from.
func _looks_hash(id: int) -> void:
	var set = Art.get_set()
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(set.atlas_image.get_data())
	var one := h.finish().hex_encode().left(12)
	h.start(HashingContext.HASH_SHA256)
	for im: Image in set.ground_images:
		h.update(im.get_data())
	var two := h.finish().hex_encode().left(12)
	var three := HashingContext.new()
	three.start(HashingContext.HASH_SHA256)
	three.update(MapView._palette_img.get_data())
	var p = Bake.current()
	var now := "atlas %s ground %s map %s rows %s names %s species %s" % [one, two, three.finish().hex_encode().left(12), str([p.rows, p.kinds, p.extras, p.lut]).sha256_text().left(12),
		str([set.regions, set.ground_names]).sha256_text().left(12), str(p.species).sha256_text().left(12)]
	_say("HASH %s: %s" % [_name(id), now])
	if _hashes.has(id):
		check("%s has the same looks as the first time" % _name(id), _hashes[id] == now)
	_hashes[id] = now

func _mb(im: Image) -> float:
	return im.get_data().size() / 1e6 if im != null else 0.0

func _weight() -> void:
	var set = Art.get_set()
	var layers := 0.0
	for im: Image in set.ground_images:
		layers += _mb(im)
	_say("weight on %s: atlas %s %.1f MB, base atlas %.1f MB, %d ground layers %.1f MB, sprites of the planet %d, texture memory %.1f MB, memory %.1f MB" % [
		_name(main.space_ui.here()), set.atlas_image.get_size(), _mb(set.atlas_image), _mb(set._base_atlas), set.ground_images.size(), layers, set.extra_names().size(),
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1e6, OS.get_static_memory_usage() / 1e6])

## One piece of a switch alone, in a standing picture: its own time and the frame after it.
func _piece(what: String, f: Callable) -> void:
	var own: Array = []
	var draw: Array = []
	var frame: Array = []
	for i in 3:
		await qa.frames(6)
		var t0 := Time.get_ticks_usec()
		f.call()
		own.append((Time.get_ticks_usec() - t0) / 1000.0)
		var r: Array = await _one(t0)
		draw.append(r[1])
		frame.append(r[0])
		await qa.until(_stands, 10.0)
	_say("piece %s: own %.1f, with its frame %.0f, draw %.0f" % [what, _mid(own), _mid(frame), _mid(draw)])

func _pieces() -> void:
	var c = main.chunks
	var set = Art.get_set()
	await _piece("nothing", func(): pass)
	await _piece("atlas upload", func(): set.atlas.set_image(set.atlas_image))
	var table := func() -> void:
		var p = Bake.current()
		if p.gen1:
			TM.make(set, c._draw_zoom())
		else:
			TM.make(set, c._draw_zoom(), p.rows, p.kinds, p.extras)
	await _piece("material table (TM.make)", table)
	var dress := func() -> void:
		for k in c._live:
			c._live[k].material = c._live[k].material.duplicate()
	await _piece("a new material on every square", dress)
	await _piece("index of the sprites", func(): c.objects._index_sprites())
	var again := func() -> void:
		c.clear()
		c.setup(main.sim.world)
	await _piece("all squares again", again)
	await _piece("fresh view", func(): main._fresh_view(main.sim))
	await _piece("top bar", func(): main._show_now())

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	RenderingServer.frame_pre_draw.connect(_pre)
	RenderingServer.frame_post_draw.connect(_post)
	uni = main.uni
	var s = main.sim
	if not _town(s):
		_end()
		return
	_light(s, false)
	main._set_zoom(1.0)
	s.paused = false
	await qa.wait(3.0)
	var to: int = uni.target()
	var at: Vector2i = uni.good_spots(to, main.me)[0]
	Fly._do(uni, Commands.space_load(0, int(pad.id), {"people": Fly._people(uni, 3), "goods": [[Defs.Res.BREAD, 40]]}))
	Fly._do(uni, Commands.space_launch(0, int(pad.id), to, at.x, at.y))
	if not check("setup: a ship leaves", not uni.ships(main.me).is_empty(), str(s.events)):
		_end()
		return
	Fly._arrive(uni, int(_ship().id))
	await qa.wait(2.0)
	if not check("setup: a town of mine is there", uni.bodies.has(to) and uni.population(main.me, to) > 0):
		_end()
		return
	for w in [["home", s], ["planet", uni.bodies[to]]]:
		var pl = Bake.plan_for(w[1].world)
		_say("%s: gen1 %s, looks %s, cores %d, window %s" % [w[0], pl.gen1, pl.keys, OS.get_processor_count(), root.size])
	await _quiet_frames("home day")
	_weight()
	_looks_hash(0)
	await _press_one("first", "day")
	await qa.wait(1.0)
	_light(uni.bodies[to], false)
	await _quiet_frames("planet day")
	_weight()
	_looks_hash(to)
	await qa.shot("swp-planet-first")
	await _press_one("first", "day")
	await qa.wait(1.0)
	_looks_hash(0)
	await qa.shot("swp-home-first")
	for light in ["day", "night"]:
		_light(uni.home, light == "night")
		_light(uni.bodies[to], light == "night")
		if light == "night":
			await qa.wait(1.0)
			await _quiet_frames("home night")
		for i in 5:
			await _press_one("later %s %d" % [light, i], light)
			await qa.frames(10)
			if light == "night" and i == 0:
				await _quiet_frames("planet night")
				await qa.shot("swp-planet-night")
			await _press_one("later %s %d" % [light, i], light)
			await qa.frames(10)
	_looks_hash(0)
	await qa.shot("swp-home-last")
	_light(uni.home, false)
	_light(uni.bodies[to], false)
	# Pressed again before the ground stands, as the 100 switches of space_flight_qa.gd do.
	var there: Array = []
	var back: Array = []
	var b0: int = Bake.bakes
	for i in 40:
		var home: bool = main.space_ui.here() == 0
		var t0 := Time.get_ticks_usec()
		main.space_ui.view.button.pressed.emit()
		var call := (Time.get_ticks_usec() - t0) / 1000.0
		var f: Array = await _one(t0)
		(there if home else back).append(f[0])
		if f[0] > 1.4 * maxf(200.0, float(_quiet["home day"][0])):
			_say("quick %d to %s: call %.1f (%s), %s" % [i, "planet" if home else "home", call, ", ".join(PackedStringArray(main._att_steps)), _parts_line(f)])
		await qa.frames(3)
	_say("SUM quick: there middle %.0f longest %.0f, back middle %.0f longest %.0f, bakes finished %d" % [_mid(there), there.max(), _mid(back), back.max(), Bake.bakes - b0])
	await qa.until(_stands, 20.0)
	for z: float in [0.5, 0.25]:                   # further away: many more squares on the screen
		main._set_zoom(z)
		await qa.wait(1.0)
		await qa.until(_stands, 20.0)
		await _quiet_frames("home z%.2f" % z)
		for i in 2:
			await _press_one("far %.2f %d" % [z, i], "z%.2f" % z)
			await qa.frames(10)
			if i == 0:
				await _quiet_frames("planet z%.2f" % z)
			await _press_one("far %.2f %d" % [z, i], "z%.2f" % z)
			await qa.frames(10)
	main._set_zoom(1.0)
	await qa.wait(1.0)
	await _pieces()
	await _press_one("last", "day")
	await qa.wait(1.0)
	_weight()
	_looks_hash(to)
	await qa.shot("swp-planet-last")
	await _pieces()
	_end()
