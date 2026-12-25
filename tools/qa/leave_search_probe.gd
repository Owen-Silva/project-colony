extends SceneTree
## How long leaving a world waits for the search of landing places (game/landing_search.gd), and how long its worker runs on:
## the search is started and let go again, as when the world is left with the landing map just opened.
##   godot --headless --path . -s tools/qa/leave_search_probe.gd     env: LS_PLANETS (12)
## Lines:  LSP parts planet= .. (what the search is made of, ms, here on the main thread)
##         LSP planet= whole= (to its end, on a worker) then per moment: after= blocks= (letting go) ended= (the worker, from then)
##         LSP three .. (three planets looked at one after the other, all let go at once)
##         LSPSAME planet= .. (LS_SAME=1: only the answers, to compare two builds)
##         LSP DONE worst_blocks= worst_ended= planets=

const Rest = preload("res://sim/space/rest.gd")
const Sim = preload("res://sim/sim.gd")
const Landing = preload("res://sim/space/landing.gd")
const LandingSearch = preload("res://game/landing_search.gd")
const World = preload("res://sim/world.gd")
const Player = preload("res://sim/player.gd")
const Civs = preload("res://sim/civs/civs.gd")
const F = preload("res://tests/test_space_flights.gd")

func _init() -> void:
	var u = F._game()[0]
	var ids: Array = []
	var same := _env("LS_SAME", 0) == 1
	for id in range(1, 400):
		if ids.size() < _env("LS_PLANETS", 24 if same else 12) and u.gal().has_body(id) and u.can_make(id):
			ids.append(id)
	print("LSP cores=%d planets=%s" % [OS.get_processor_count(), ids])
	if same:
		_same(u, ids)
		quit(0)
		return
	var worst := [0.0, 0.0]
	for id: int in ids:
		_parts(u, id)
		var t0 := Time.get_ticks_usec()
		u.look_ahead(id).take()
		var line := "LSP planet=%d whole=%.0f" % [id, _ms(t0)]
		for after: int in [0, 50, 200, 500]:
			var r := _leave(u, [id], after)
			line += "  after=%d blocks=%.1f ended=%.1f" % [after, r[0], r[1]]
			worst = [maxf(worst[0], r[0]), maxf(worst[1], r[1])]
		print(line)
	for i in range(0, ids.size() - 2, 3):
		var r := _leave(u, ids.slice(i, i + 3), 50)
		worst = [maxf(worst[0], r[0]), maxf(worst[1], r[1])]
		print("LSP three from=%d after=50 blocks=%.1f ended=%.1f" % [ids[i], r[0], r[1]])
	print("LSP DONE worst_blocks=%.1f worst_ended=%.1f planets=%d" % [worst[0], worst[1], ids.size()])
	quit(0 if not ids.is_empty() else 1)

func _ms(t0: int) -> float:
	return (Time.get_ticks_usec() - t0) / 1000.0

## The searches in `box`, and weak looks at their readers in `refs`. (Its own function: what a call gives back is held until
## the function that called ends.)
func _start(box: Array, refs: Array, u, id: int) -> void:
	box.append(LandingSearch.new(u, id, 0))
	refs.append(weakref(box[-1]._reader))

func _gone(ref) -> bool:
	return ref.get_ref() == null

## [ms that letting go took, ms until every worker had ended]
func _leave(u, ids: Array, after: int) -> Array:
	var box: Array = []
	var refs: Array = []
	for id: int in ids:
		_start(box, refs, u, id)
	OS.delay_msec(after)
	var t0 := Time.get_ticks_usec()
	box.clear()
	var out := [_ms(t0), 0.0]
	while not refs.all(_gone):
		OS.delay_msec(1)
	out[1] = _ms(t0)
	return out

func _parts(u, id: int) -> void:
	Sim.warm_ground()
	var b: Dictionary = u.gal().body(id)
	var ms: Array = []
	var t0 := Time.get_ticks_usec()
	var w = World.new(int(b.seed), 2, PackedByteArray(), (b.params as Dictionary).duplicate(true))
	ms.append(_ms(t0)); t0 = Time.get_ticks_usec()
	w.gen.land_label(0, Sim.Defs.WORLD_H / 2)
	ms.append(_ms(t0)); t0 = Time.get_ticks_usec()
	var p0 := Player.land_point(int(b.seed), 0, w.gen)
	ms.append(_ms(t0)); t0 = Time.get_ticks_usec()
	var f: Dictionary = Landing.find(w, p0.x, p0.y)
	ms.append(_ms(t0)); t0 = Time.get_ticks_usec()
	if f.spot.x >= 0:
		w.gen.home_land = w.gen.land_label(f.spot.x, f.spot.y)
		Civs.new().setup_new(int(b.seed), w, f.spot)
	ms.append(_ms(t0)); t0 = Time.get_ticks_usec()
	for i in 5:
		Landing.find(w, Sim.Defs.WORLD_W * i / 5, Sim.Defs.WORLD_H / 2)
	ms.append(_ms(t0))
	print("LSP parts planet=%d world=%.0f lands=%.0f point=%.0f find=%.0f peoples=%.0f far=%.0f" % ([id] + ms))

## Every answer of the search: the planet as the worker makes it, its five places, and the whole report from ten starts.
func _same(u, ids: Array) -> void:
	var n := 0
	for id: int in ids:
		var made: Dictionary = u.look_ahead(id).take()
		var civs: String = JSON.stringify(made.civs.to_save()).sha256_text().left(16) if made.civs != null else "none"
		print("LSPSAME planet=%d p0=%s water=%s spot=%s home=%d civs=%s far=%s" % [id, made.p0, made.water, made.spot, made.world.gen.home_land, civs, made.far])
		for i in 10:
			n += 1
			print("LSPSAME planet=%d start=%d %s" % [id, i, Landing.find(made.world, Sim.Defs.WORLD_W * i / 10, Sim.Defs.WORLD_H / (2 + i % 2))])
	print("LSPSAME DONE planets=%d searches=%d" % [ids.size(), n + ids.size() * 6])

func _env(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d
