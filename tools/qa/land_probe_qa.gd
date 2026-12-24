extends "res://tools/qa/space_left_qa.gd"
## What is in the longest picture of a landing (tools/qa/land_probe.gd)? Four landings of my hero, each looked at from 6 s
## before to 14 s after: the first on another planet, home again, the second on the same planet, the first on a second planet.
## Orders go straight to the sim and the way is cut short; the screens are the game's own. tools/qa/cloud_land_probe.sh.

const LandProbe = preload("res://tools/qa/land_probe.gd")
const AFTER := 14.0

var probe

## The ship `id` is on its way: seen up to the sky, then the way is cut short, and the landing is looked at.
func _way(what: String, id: int, to: int) -> bool:
	main.deselect()
	await qa.until(func(): return main.space_ui.flight.is_open(), 25.0)
	await qa.wait(2.0)
	var r: Dictionary = uni.fleet.ship(id)
	if not check(what + ": the ship is in the air", not r.is_empty() and int(r.ph) == 1, str(r.get("ph"))):
		return false
	r.t1 = uni.tick + 8 * 30
	r.t0 = r.t1 - 5400
	var t1 := int(r.t1)
	await qa.until(func(): return uni.tick >= t1 - 6 * 30, 30.0)
	_rec_on()
	probe.start(t1)
	var ok := check(what + ": he is there", await qa.until(func(): return uni.where(0) == to and main.space_ui.here() == to, 60.0), "%d" % uni.where(0))
	await qa.until(func(): return uni.tick >= t1 + int(AFTER * 30), 90.0)
	var p: Dictionary = probe.stop(what)
	_rec_off(what)
	check(what + ": looked at", int(p.n) >= 0 and float(p.mid) > 0.0, str(p))
	await qa.shot(what.replace(" ", "-"))
	return ok

func _out(what: String, to: int, load_: Dictionary, direct := false) -> int:
	var home := Fly._rocket(uni)
	Rig.stand(uni.home, 0, spot + Vector2i(6, 10))
	Fly._do(uni, Commands.space_load(0, home, load_))
	var id: int = uni.fleet.next_id - 1
	var town: bool = uni.population(0, to) >= 0
	var at := Vector2i(-1, -1) if town else uni.good_spots(to, 0)[0] as Vector2i
	uni.ground_ahead(to, at)
	if direct:                               # one town away from home at a time is the rule; the picture does not care
		Pad.take(uni.home, uni.home.colony.building(home))
		uni.fleet.launch(id, to, uni.tick, 5400)
		var r: Dictionary = uni.fleet.ship(id)
		r.at = [at.x, at.y]
		r["pad"] = 0
		r.erase("fuel")
	else:
		Fly._do(uni, Commands.space_launch(0, home, to, at.x, at.y))
	return id if await _way(what, id, to) else -1

func _home(what: String, id: int, from: int) -> bool:
	Fly._do(uni, Commands.space_load(0, -id, {"hero": true}), 0, from)
	var at: Vector2i = uni.good_spots(0, 0)[-1]
	Fly._do(uni, Commands.space_launch(0, -id, 0, at.x, at.y), 0, from)
	return await _way(what, id, 0)

## Another planet with ground: near home if there is one, else at the next stars.
func _second(not_this: int) -> int:
	for sys in 12:
		if uni.gal().has_system(sys):
			for id: int in uni.gal().body_ids(sys):
				if id != not_this and uni.can_make(id):
					return id
	return -1

## A game started with --no-title gets none of the start-up pictures a player's world gets (main._enter_world ->
## prewarm()): LAND_PREWARM=1 asks for them here, and says how long the cover was up and what each picture took.
func _prewarm() -> void:
	var t0 := Time.get_ticks_usec()
	var last := t0
	var each := []
	main.prewarm()
	var p = main.get_node_or_null("Prewarm")
	if not check("the start-up pictures run", p != null):
		return
	while is_instance_valid(p) and not p.is_queued_for_deletion() and each.size() < 60:
		await qa.frames(1)
		var now := Time.get_ticks_usec()
		each.append("%s:%.0f" % [str(p.stage) if is_instance_valid(p) else "end", (now - last) / 1000.0])   # (the stage just drawn)
		last = now
	print("LANDP start-up: cover up %.0f ms, %d pictures (stage:ms) %s" % [(last - t0) / 1000.0, each.size(), " ".join(each)])

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	if OS.get_environment("LAND_PREWARM") == "1":
		await _prewarm()
	probe = LandProbe.attach(main)
	await qa.wait(2.0)
	uni = main.uni
	var s = main.sim
	if _town(s):
		_light(s, false)
		main._set_zoom(1.0)
		s.paused = false
		await qa.wait(3.0)
		var one: int = uni.target()
		var id := await _out("first landing", one, {"hero": true, "people": Fly._people(uni, 3)})
		if id > 0 and await _home("home again", id, one) and await _out("second landing", one, {"hero": true}) > 0:
			var last: int = uni.fleet.next_id - 1
			if await _home("home again two", last, one):
				var two := _second(one)
				if check("there is a second planet", two > 0, str(two)):
					uni._goal = two
					await _out("first landing on another", two, {"hero": true, "people": Fly._people(uni, 3)}, true)
	_end()
