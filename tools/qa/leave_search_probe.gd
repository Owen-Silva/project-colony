extends SceneTree
## How long leaving a world waits for the search of landing places (Universe.look_ahead): the search is started and let go
## again, as when the world is left with the landing map just opened.
##   godot --headless --path . -s tools/qa/leave_search_probe.gd     env: LS_PLANETS (12)
## Lines:  LSP planet= after= wait_ms= (one search, let go `after` ms after its start)
##         LSP three wait_ms= (three planets looked at one after the other, all let go at once)
##         LSP whole planet= ms= (the same search to its end, alone)
##         LSPSAME planet= .. (LS_SAME=1: only the answers, to compare two builds)
##         LSP DONE worst_ms= planets=

const Rest = preload("res://sim/space/rest.gd")
const Sim = preload("res://sim/sim.gd")
const Landing = preload("res://sim/space/landing.gd")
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
	var worst := 0.0
	for id: int in ids:
		for after: int in [0, 50, 200]:
			var rd = u.look_ahead(id)
			if rd == null:
				print("LSP BAD planet=%d: nothing to look for" % id)
				quit(1)
				return
			OS.delay_msec(after)
			var t := Time.get_ticks_usec()
			rd = null
			var ms := (Time.get_ticks_usec() - t) / 1000.0
			worst = maxf(worst, ms)
			print("LSP planet=%d after=%d wait_ms=%.1f" % [id, after, ms])
		var whole = u.look_ahead(id)
		var t0 := Time.get_ticks_usec()
		var made: Dictionary = whole.take()
		print("LSP whole planet=%d ms=%.1f places=%s" % [id, (Time.get_ticks_usec() - t0) / 1000.0, made.far])
	for i in range(0, ids.size() - 2, 3):
		var three: Array = [u.look_ahead(ids[i]), u.look_ahead(ids[i + 1]), u.look_ahead(ids[i + 2])]
		var t := Time.get_ticks_usec()
		three.clear()
		var ms := (Time.get_ticks_usec() - t) / 1000.0
		worst = maxf(worst, ms)
		print("LSP three from=%d wait_ms=%.1f" % [ids[i], ms])
	print("LSP DONE worst_ms=%.1f planets=%d" % [worst, ids.size()])
	quit(0 if not ids.is_empty() else 1)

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
