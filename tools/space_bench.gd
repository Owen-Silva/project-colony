extends SceneTree
## What does a colony on another planet cost (lane space-wire)? One game, saved once and loaded three times: home alone, home
## with the other planet awake, home with it asleep. They step in turn, BLOCK ticks each, in one process, so all three see the
## same machine. Then the other planet sleeps and wakes ROUNDS times at the pace of play (30 ticks a second), every step timed.
##   godot --headless --path . -s tools/space_bench.gd     env: SP_HOME (200 people at home, two towns) SP_AWAY (60)
##     SP_WARM (300) SP_TICKS (600 of each) SP_ROUNDS (3) SP_SHIPS (8 that wait over the sleeping planet)
## Lines:  SPB cost home= away= n= alone_us= awake_us= asleep_us= awake_pct= asleep_pct= same_home=
##         SPB ships n= none_us= ships_us= hash_us=
##         SPB round (each one), then SPB wake rounds= sleep_max_ms= wake_max_ms= after_max_ms= plain_max_ms= read_ms= text_kb=

const Universe = preload("res://sim/space/universe.gd")
const Rest = preload("res://sim/space/rest.gd")
const Books = preload("res://sim/space/books.gd")
const Town = preload("res://tools/bigtown_bench.gd")
const RestTest = preload("res://tests/test_space_rest.gd")
const F = preload("res://tests/test_space_flights.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const BLOCK := 100

## A script error ends _main without a word: the bench stops then too, it does not hang until the time is up.
func _init() -> void:
	var ok = _main()
	quit(0 if ok is bool and ok else 1)

func _main() -> bool:
	var people := _env("SP_HOME", 200)
	var away := _env("SP_AWAY", 60)
	var g: Array = RestTest._away()
	var u = g[0]
	var to: int = g[1]
	for pid in 2:
		Town._build_town(u.home.player(pid).colony, people / 2)
	Town._build_town(u.bodies[to].player(0).colony, away)
	var text := SaveSystem.to_json(u, 1)
	var all: Array = []
	for i in 3:
		var w = Universe.new()
		var err: String = SaveSystem.from_json(text, w)
		if err != "":
			print("SPB BAD load: ", err)
			return false
		all.append(w)
	print("SPB loaded s=%d text_kb=%d" % [Time.get_ticks_msec() / 1000, text.length() / 1024])
	all[0] = Universe.around(all[0].home)
	Rest._row(all[1], to).stay = 1 << 40
	Rest.put_to_sleep(all[2], to)
	for i in 3:
		var warm := _env("SP_WARM", 300)
		print("SPB warm case=%d us=%d s=%d" % [i, _run(all[i], warm) / warm, Time.get_ticks_msec() / 1000])
	var us := [0, 0, 0]
	var n := 0
	while n < _env("SP_TICKS", 600):
		for k in 3:                              # another one first each time
			var i: int = (k + n / BLOCK) % 3
			us[i] += _run(all[i], BLOCK)
		n += BLOCK
		print("SPB block n=%d alone_us=%d awake_us=%d asleep_us=%d s=%d" % [n, us[0] / n, us[1] / n, us[2] / n, Time.get_ticks_msec() / 1000])
	if all[0].has_space() or not all[1].bodies.has(to) or not all[2].asleep(to):
		print("SPB BAD not alone, awake and asleep any more: '%s'" % Rest.why_awake(all[2], to))
	var h: int = all[0].home.state_hash()
	print("SPB cost home=%d away=%d n=%d alone_us=%d awake_us=%d asleep_us=%d awake_pct=%.2f asleep_pct=%.2f same_home=%s" % [
		all[0].home.player(0).colony.population() + all[0].home.player(1).colony.population(), all[1].population(0, to), n,
		us[0] / n, us[1] / n, us[2] / n, 100.0 * us[1] / us[0] - 100.0, 100.0 * us[2] / us[0] - 100.0,
		all[1].home.state_hash() == h and all[2].home.state_hash() == h])
	_ships(all[2], to)
	return _wakes(all[2], to)

## What ships that wait over a sleeping planet cost: a step, and the hash of all that is in space (once a turn in a net game).
## They belong to a player who is not in the game, have nowhere to land and carry ten people each.
func _ships(u, to: int) -> void:
	var n := _env("SP_SHIPS", 8)
	var none := _run(u, 300) / 300
	var rows: Array = u.fleet.rows.duplicate()
	var man := {"id": 0, "a": 20, "name": "Somebody", "inv": [[0, 1], [1, 2]], "sk": [1, 2, 3, 4, 5, 6]}
	for i in n:
		var load_ := {"people": range(10).map(func(_k): return man.duplicate(true)), "goods": [[0, 50], [1, 50]]}
		u.fleet.rows.append({"id": 900 + i, "pid": 1, "from": 0, "to": to, "t0": 0, "t1": u.tick - 100, "at": [], "ph": 1, "load": load_})
	var away = u.away.get(1)
	u.away[1] = [0, false]
	var with := _run(u, 300) / 300
	var t := Time.get_ticks_usec()
	for i in 200:
		u.space_hash()
	print("SPB ships n=%d none_us=%d ships_us=%d hash_us=%d asleep=%s" % [n, none, with, (Time.get_ticks_usec() - t) / 200, u.asleep(to)])
	u.fleet.rows = rows
	if away == null:
		u.away.erase(1)
	else:
		u.away[1] = away

func _run(w, n: int) -> int:
	var t := Time.get_ticks_usec()
	for i in n:
		w.step()
	return Time.get_ticks_usec() - t

## One step at the pace of play, timed.
func _paced(u) -> int:
	var t := Time.get_ticks_usec()
	u.step()
	t = Time.get_ticks_usec() - t
	OS.delay_usec(maxi(0, 33333 - t))
	return t

func _wakes(u, to: int) -> bool:
	var worst := {"sleep": 0, "wake": 0, "after": 0, "plain": 0}
	var rounds := _env("SP_ROUNDS", 3)
	var kb: int = String(u.naps[to].text).length() / 1024
	var t := Time.get_ticks_usec()
	Books.read(u.naps[to].text)
	var read := Time.get_ticks_usec() - t
	for r in rounds:
		for i in 90:
			worst.plain = maxi(worst.plain, _paced(u))
		F._do(u, RestTest._order(to, r % 2 == 0), 0, to)
		var left := 200
		while u.asleep(to) and left > 0:
			left -= 1
			t = _paced(u)
			var k := "plain" if u.asleep(to) else "wake"
			worst[k] = maxi(worst[k], t)
		if left == 0:
			print("SPB BAD round %d: it does not wake" % r)
			return false
		for i in 90:
			worst.after = maxi(worst.after, _paced(u))
		Rest._row(u, to).stay = 0
		left = 600
		while not u.asleep(to) and left > 0:
			left -= 1
			t = _paced(u)
			if u.asleep(to):
				worst.sleep = maxi(worst.sleep, t)
		if left == 0:
			print("SPB BAD round %d: it does not sleep: '%s'" % [r, Rest.why_awake(u, to)])
			return false
		print("SPB round %d sleep_ms=%.1f wake_ms=%.1f after_ms=%.1f plain_ms=%.1f s=%d" % [r, worst.sleep / 1000.0, worst.wake / 1000.0,
			worst.after / 1000.0, worst.plain / 1000.0, Time.get_ticks_msec() / 1000])
	print("SPB wake rounds=%d sleep_max_ms=%.1f wake_max_ms=%.1f after_max_ms=%.1f plain_max_ms=%.1f read_ms=%.1f text_kb=%d" % [
		rounds, worst.sleep / 1000.0, worst.wake / 1000.0, worst.after / 1000.0, worst.plain / 1000.0, read / 1000.0, kb])
	return true

func _env(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d
