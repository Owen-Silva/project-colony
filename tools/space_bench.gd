extends SceneTree
## What does a colony on another planet cost (lane space-wire)? One game, saved once and loaded three times: home alone, home
## with the other planet awake, home with it asleep. They step in turn, BLOCK ticks each, in one process, so all three see the
## same machine. Then the other planet sleeps and wakes ROUNDS times at the pace of play (30 ticks a second), every step timed.
##   godot --headless --path . -s tools/space_bench.gd     env: SP_HOME (200 people at home, two towns) SP_AWAY (60)
##     SP_WARM (900) SP_TICKS (6000 of each) SP_ROUNDS (20)
## Lines:  SPB cost home= away= n= alone_us= awake_us= asleep_us= awake_pct= asleep_pct= same_home=
##         SPB wake rounds= sleep_max_ms= wake_max_ms= after_max_ms= plain_max_ms= read_ms= text_kb=

const Universe = preload("res://sim/space/universe.gd")
const Rest = preload("res://sim/space/rest.gd")
const Books = preload("res://sim/space/books.gd")
const Town = preload("res://tools/bigtown_bench.gd")
const RestTest = preload("res://tests/test_space_rest.gd")
const F = preload("res://tests/test_space_flights.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const BLOCK := 100

func _init() -> void:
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
			quit(1)
			return
		all.append(w)
	print("SPB loaded s=%d text_kb=%d" % [Time.get_ticks_msec() / 1000, text.length() / 1024])
	all[0] = Universe.around(all[0].home)
	all[1].awake_rows[to].stay = 1 << 40
	Rest.put_to_sleep(all[2], to)
	for w in all:
		_run(w, _env("SP_WARM", 900))
	print("SPB warm s=%d" % (Time.get_ticks_msec() / 1000))
	var us := [0, 0, 0]
	var n := 0
	while n < _env("SP_TICKS", 6000):
		for k in 3:                              # another one first each time
			var i: int = (k + n / BLOCK) % 3
			us[i] += _run(all[i], BLOCK)
		n += BLOCK
	if all[0].has_space() or not all[1].bodies.has(to) or not all[2].asleep(to):
		print("SPB BAD not alone, awake and asleep any more: '%s'" % Rest.why_awake(all[2], to))
	var h: int = all[0].home.state_hash()
	print("SPB cost home=%d away=%d n=%d alone_us=%d awake_us=%d asleep_us=%d awake_pct=%.2f asleep_pct=%.2f same_home=%s" % [
		all[0].home.player(0).colony.population() + all[0].home.player(1).colony.population(), all[1].population(0, to), n,
		us[0] / n, us[1] / n, us[2] / n, 100.0 * us[1] / us[0] - 100.0, 100.0 * us[2] / us[0] - 100.0,
		all[1].home.state_hash() == h and all[2].home.state_hash() == h])
	_wakes(all[2], to)
	quit(0)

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

func _wakes(u, to: int) -> void:
	var worst := {"sleep": 0, "wake": 0, "after": 0, "plain": 0}
	var rounds := _env("SP_ROUNDS", 20)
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
			return
		for i in 90:
			worst.after = maxi(worst.after, _paced(u))
		u.awake_rows[to].stay = 0
		left = 600
		while not u.asleep(to) and left > 0:
			left -= 1
			t = _paced(u)
			if u.asleep(to):
				worst.sleep = maxi(worst.sleep, t)
		if left == 0:
			print("SPB BAD round %d: it does not sleep: '%s'" % [r, Rest.why_awake(u, to)])
			return
	print("SPB wake rounds=%d sleep_max_ms=%.1f wake_max_ms=%.1f after_max_ms=%.1f plain_max_ms=%.1f read_ms=%.1f text_kb=%d" % [
		rounds, worst.sleep / 1000.0, worst.wake / 1000.0, worst.after / 1000.0, worst.plain / 1000.0, read / 1000.0, kb])

func _env(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d
