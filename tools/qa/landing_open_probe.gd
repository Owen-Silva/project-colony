extends "res://tools/qa/space_flight_qa.gd"
## What the landing window's frames are made of, part by part ("LANDO .." lines): a planet nobody has been to, one with a town
## of mine (awake, then asleep), and a town with no clear ground near it. Every _process() of the window is timed from outside, and in it
## the step of the search, what "the ground is there" starts, and the question whether a ship may land. Closes with a
## hash of the places, their lines and the ground's pictures, to compare two builds. tools/qa/cloud_landing_open.sh

const Fly = preload("res://tests/test_space_flights.gd")
const Commands = preload("res://sim/commands.gd")
const Sim = preload("res://sim/sim.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const MapView = preload("res://game/map_view.gd")

## The search with a clock round each step.
class Timed:
	var of
	var us := 0
	var kind := ""
	var world:
		get: return of.world
	var spots:
		get: return of.spots
	var done:
		get: return of.done
	func waits() -> bool:
		return of.waits()
	func step() -> void:
		if of.done:
			return
		var ready: bool = of._reader != null and of._reader.done()
		kind = "take" if ready else "wait" if of._reader != null else "step"
		var t0 := Time.get_ticks_usec()
		of.step()
		us += Time.get_ticks_usec() - t0

func _ms(t0: int) -> float:
	return (Time.get_ticks_usec() - t0) / 1000.0

func _say(what: String) -> void:
	print("LANDO ", what)

## ui/landing_picker.gd _process() once more, with a clock in it: [measure_ahead, chunks, longest chunk, textures, line].
func _parts(pk) -> Array:
	var out := [0.0, 0.0, 0.0, 0.0, 0.0]
	pk._look_on()
	if pk._world == null:
		return out
	var t0 := Time.get_ticks_usec()
	if not pk._known and MapView.measure_ahead(pk._look, pk._work):
		pk._known = true
		pk._pal = MapView.palette_of(pk._look)
		for c: Vector2i in pk._tex:
			pk._stale[c] = true
	out[0] = _ms(t0)
	for c: Vector2i in pk._chunks_in_view():
		if pk._tex.has(c) and not pk._stale.has(c):
			continue
		pk._stale.erase(c)
		var t := Time.get_ticks_usec()
		var im: Image = pk._chunk(c)
		out[1] += _ms(t)
		out[2] = maxf(out[2], _ms(t))
		t = Time.get_ticks_usec()
		pk._tex[c] = ImageTexture.create_from_image(im)
		out[3] += _ms(t)
		pk.ground.queue_redraw()
		if Time.get_ticks_usec() - t0 > pk.BUDGET_USEC:
			return out
	var i: int = pk.lines.find("")
	if i >= 0:
		var t := Time.get_ticks_usec()
		pk.lines[i] = pk.place_line(pk._world, pk.spots[i], pk._mine)
		pk._rows[i].text = "%d. %s" % [i + 1, pk.lines[i]]
		pk._say()
		out[4] = _ms(t)
	return out

## Opens the window on planet `to` and drives it by hand, one _process() a frame.
func _look_at(what: String, to: int) -> void:
	var su = main.space_ui
	var pk = su.picker
	su._finds.erase(to)
	await qa.frames(20)
	var part := {"found": 0, "check": 0}
	var t0 := Time.get_ticks_usec()
	su.pick_place(to, 0)
	var opened := _ms(t0)
	pk.set_process(false)
	var tm := Timed.new()
	tm.of = pk._search
	pk._search = tm
	var paint := Callable(su, "_paint_picked")
	pk.found_world.disconnect(paint)
	var found := func(w) -> void:
		var t := Time.get_ticks_usec()
		paint.call(w)
		part.found += Time.get_ticks_usec() - t
	pk.found_world.connect(found)
	var ask: Callable = pk._check
	pk._check = func(x: int, y: int) -> String:
		var t := Time.get_ticks_usec()
		var why: String = ask.call(x, y)
		part.check += Time.get_ticks_usec() - t
		return why
	_say("%s: open %.1f ms" % [what, opened])
	if pk.looking():
		await qa.shot("probe-%s-looking" % what.replace(" ", "-"))
	_rec_on()
	var n := 0
	var sum := 0.0
	var top := 0.0
	var quiet := 0
	while n < 400 and quiet < 30:
		await process_frame
		n += 1
		tm.us = 0
		tm.kind = ""
		part.found = 0
		part.check = 0
		var had: int = pk._tex.size()
		var lines: int = pk.lines.count("")
		var t := Time.get_ticks_usec()
		var own := _parts(pk)
		var ms := _ms(t)
		sum += ms
		top = maxf(top, ms)
		if ms > 12.0:
			_say("%s: frame %d %.1f ms: search %s %.1f, ground is there %.1f, may a ship land %.1f, own %.1f (%d pictures, %d lines, known %s), measure %.1f chunks %.1f (longest %.1f) textures %.1f line %.1f" % ([
				what, n, ms, tm.kind, tm.us / 1000.0, part.found / 1000.0, part.check / 1000.0,
				ms - (tm.us + part.found + part.check) / 1000.0, pk._tex.size() - had, lines - pk.lines.count(""), pk._known] + own))
		quiet = quiet + 1 if not pk.looking() and pk._known and not pk._chunks_in_view().any(func(c): return pk._stale.has(c) or not pk._tex.has(c)) and not pk.lines.has("") else 0
	_say("%s: %d frames, %.1f ms in all, longest %.1f, quiet %s" % [what, n, sum, top, quiet >= 30])
	_rec_off("%s (window driven by hand)" % what)
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	var cs: Array = pk._chunks_in_view()
	for c: Vector2i in cs:
		h.update(pk._chunk(c).get_data())
	_say("%s: known %s, places %s" % [what, pk._known, pk.spots])
	_say("%s: HASH list %s picture %s (%d)" % [what, str([pk.spots, pk.lines, pk.spot, pk.why]).sha256_text().left(16), h.finish().hex_encode().left(16), cs.size()])
	pk.found_world.disconnect(found)
	pk.found_world.connect(paint)
	await qa.shot("probe-" + what.replace(" ", "-"))
	pk.close()
	await qa.frames(5)

## make_body() in its parts, a second time (what is made once in a game is there by now).
func _body_parts(to: int) -> void:
	var b: Dictionary = uni.gal().body(to)
	var t0 := Time.get_ticks_usec()
	var made: Dictionary = Sim.planet_ground(int(b.seed), (b.params as Dictionary).duplicate(true))
	_say("parts: planet_ground %.1f (a worker's)" % _ms(t0))
	t0 = Time.get_ticks_usec()
	var s = uni.make_body(to, made)
	_say("parts: make_body %.1f" % _ms(t0))
	t0 = Time.get_ticks_usec()
	Sim.new()
	_say("parts: Sim.new %.1f" % _ms(t0))
	t0 = Time.get_ticks_usec()
	s._wx_start(false)
	_say("parts: weather %.1f" % _ms(t0))
	t0 = Time.get_ticks_usec()
	s._reveal()
	_say("parts: reveal %.1f" % _ms(t0))
	t0 = Time.get_ticks_usec()
	var plan = Bake.plan_for(s.world)
	_say("parts: plan_for %.1f" % _ms(t0))
	t0 = Time.get_ticks_usec()
	MapView.palette_of(plan)
	_say("parts: palette_of %.1f" % _ms(t0))
	t0 = Time.get_ticks_usec()
	Bake.recipes()
	_say("parts: recipes %.1f" % _ms(t0))
	for i in uni.STARTS:
		t0 = Time.get_ticks_usec()
		uni.Landing.report(s, made.p0.x, made.p0.y, null)
		_say("parts: report %d %.1f" % [i, _ms(t0)])

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = main.uni
	var s = main.sim
	if not _town(s):
		_end()
		return
	_light(s, false)
	main._set_zoom(1.0)
	s.paused = false
	await qa.wait(3.0)
	_rec_on()
	await qa.wait(4.0)
	_idle_ms = _rec_off("quiet town")
	var to: int = uni.target()
	# "cold": nobody asked for the biome recipes yet, as in space_flight_qa.gd. Else they are loaded, as after the title screen.
	var cold: bool = "--cold" in OS.get_cmdline_user_args()
	_say("== %s, asked for %d recipes, loaded %s, async %s, pending %s" % ["cold" if cold else "after the title", Bake._preloading.size(), Bake._recipes != null, main.chunks.async_bake, main.chunks.bake_pending()])
	if not cold:
		var t0 := Time.get_ticks_usec()
		Bake.preload_recipes()
		_say("preload_recipes() %.1f" % _ms(t0))
		await qa.until(func(): return Bake.recipes_preloaded(), 20.0)
	print("LANDO where %d, ready %s" % [uni.where(main.me), "-" if cold else str(Bake.recipes_ready())])
	await _look_at("nobody there", to)
	for p in [Bake._pending] + Bake._orphans + [Bake._current]:
		if p != null:
			_say("parts: planet %s plan_ms %.1f, jobs %d" % [p.keys, p.plan_ms, p.jobs.size()])
	_body_parts(to)
	if cold:
		_end()
		return
	var at: Vector2i = uni.good_spots(to, main.me)[0]
	Fly._do(uni, Commands.space_load(0, int(pad.id), {"people": Fly._people(uni, 3), "goods": [[Defs.Res.BREAD, 40]]}))
	Fly._do(uni, Commands.space_launch(0, int(pad.id), to, at.x, at.y))
	if not check("setup: a ship leaves", not uni.ships(main.me).is_empty(), str(s.events)):
		_end()
		return
	Fly._arrive(uni, int(_ship().id))
	await qa.wait(1.0)
	if check("setup: a town of mine is there", uni.bodies.has(to) and uni.population(main.me, to) > 0):
		await _look_at("my town", to)
		var c = uni.bodies[to].player(main.me).colony
		var w = uni.bodies[to].world
		var r: int = Manifest.NEAR + 6
		for y in range(-r, r + 1, 4):
			for x in range(-r, r + 1, 4):
				if absi(x) > 4 or absi(y) > 4:
					w.set_tile(posmod(c.home.x + x, Defs.WORLD_W), c.home.y + y, Defs.Terrain.MOUNTAIN)
		await _look_at("full ground", to)
		if uni.bodies.has(to):
			Rest.put_to_sleep(uni, to)
		uni._looks.erase(to)
		await _look_at("asleep", to)
	_end()
