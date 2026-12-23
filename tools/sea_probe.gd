extends SceneTree
## Lane war-l7: which civs would come by sea in real worlds, and whether a beach and a way to it are found.
## godot --headless --path . -s tools/sea_probe.gd -- --seeds=77,4242,9001 ; read the "SEA PROBE" lines.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Landing = preload("res://sim/civs/civ_landing.gd")
const Ships = preload("res://sim/army/ship.gd")

func _initialize() -> void:
	var seeds := [77, 4242, 9001, 5, 11, 1]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = Array(a.substr(8).split(",")).map(func(x): return int(x))
	for sd in seeds:
		_one(sd)
	quit()

func _q() -> Dictionary:
	var q := {}
	for k in Landing.K_INT:
		q[k] = 0
	for k in Landing.K_ARR:
		q[k] = []
	return q

func _one(sd: int) -> void:
	var s = Sim.new()
	s.new_game(sd, -1, -1, 2)
	var g = s.world.gen
	var h: Vector2i = s.colony.home
	var hl: int = g.land_label(h.x, h.y)
	print("SEA PROBE seed %d home %s land %d gen %d" % [sd, h, hl, g.gen_ver])
	print("SEA PROBE   home sides: %s" % [_sides(s, h)])
	for cid in s.civs.civ_ids():
		var c = s.civs.life.civ[cid]
		var x := posmod(c.x, Defs.WORLD_W)
		var far := CivWar._dist(c.x, c.y, h.x, h.y)
		print("SEA PROBE   civ %d at %d,%d land %d tech %d away %d%s" % [cid, x, c.y, g.land_label(x, c.y), c.tech, far,
			" IN REACH" if far <= CivWar.REACH_TILES else ""])
	# towns a player could have: every dry 128 grid point, its nearest civ on other land
	var cnt := {"dry": 0, "no_label": 0, "sea_civ": 0, "looked": 0, "with_a_way": 0}
	var why := {}
	for y in range(256, Defs.WORLD_H - 256, 128):
		for x in range(0, Defs.WORLD_W, 128):
			var lab: int = g.land_label(x, y)
			if not Landing._dry(s, x, y):
				continue
			if lab < 0:
				cnt.no_label += 1
				continue
			cnt.dry += 1
			var ok := false
			var by = null
			for cid in s.civs.civ_ids():
				var c = s.civs.life.civ[cid]
				var cl: int = g.land_label(posmod(c.x, Defs.WORLD_W), c.y)
				if not ok and cl >= 0 and cl != lab and CivWar._dist(c.x, c.y, x, y) <= CivWar.REACH_TILES:
					ok = true
					by = [cid, c]
			if not ok:
				continue
			cnt.sea_civ += 1
			if cnt.sea_civ % 40 != 1:
				continue
			cnt.looked += 1
			_time(s, by, Vector2i(x, y))
			_beside(s, Vector2i(x, y))
			var sd16 := _sides(s, Vector2i(x, y))
			cnt.with_a_way += int(sd16.has("ok"))
			for k: String in sd16:
				why[k] = int(why.get(k, 0)) + 1
	print("SEA PROBE   ms a call: %d calls, worst %.1f %s, over 15 ms: %d, no beach this side at all worst %.1f" % [_calls, _worst / 1000.0, _at, _over, _none / 1000.0])
	print("SEA PROBE   sides with a beach %d, no way from its first water tile %d, a way from another one %d; worst ms of the others %.1f, of beach and first %.1f" % [
		_bs[0], _bs[1], _bs[2], _bs[3] / 1000.0, _bs[4] / 1000.0])
	print("SEA PROBE   grid %s, sides of every 40th: %s" % [cnt, why])

var _calls := 0
var _over := 0
var _worst := 0
var _none := 0
var _at := ""

## Every landing() call a scan would make for a town at h, timed, before anything else looked at that ground.
func _time(s, by: Array, h: Vector2i) -> void:
	var l = s.civ_war.sea
	l.rows.clear()
	for i in 20:
		if l.rows.has(by[0]):
			l.rows[by[0]].told = 1          # (no news)
		var n: int = int(l.rows[by[0]].next) if l.rows.has(by[0]) else 0
		var t0 := Time.get_ticks_usec()
		var b: Vector2i = l.landing(s, {"cid": by[0], "pid": 0}, by[1], h, 1000000 + i)
		var us := Time.get_ticks_usec() - t0
		_calls += 1
		_over += int(us > 15000)
		if us > _worst:
			_worst = us
			_at = "(town %s, sides %d to %d, answer %s)" % [h, n, int(l.rows[by[0]].next), b]
		if b.x == -1:
			_none = maxi(_none, us)
		if b.x != -2:
			break
	l.rows.clear()

var _bs := [0, 0, 0, 0, 0]

## Would another water tile beside the same beach tile have a way in where the first has none, and what does that cost?
func _beside(s, h: Vector2i) -> void:
	var l := Landing.new()
	for d in Landing.DIRS:
		var t0 := Time.get_ticks_usec()
		var b: Array = l._beach(s, h, d)
		if b.is_empty():
			continue
		_bs[0] += 1
		var ok: bool = l._route(s, _q(), b, d)
		var t1 := Time.get_ticks_usec()
		_bs[4] = maxi(_bs[4], t1 - t0)
		if ok:
			continue
		_bs[1] += 1
		for n in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
			var wx := posmod(int(b[0]) + int(n[0]), Defs.WORLD_W)
			var wy: int = int(b[1]) + int(n[1])
			if (wx != int(b[2]) or wy != int(b[3])) and s.world.gen.is_ocean(wx, wy) and Landing.open_water(s, wx, wy) \
					and l._route(s, _q(), [b[0], b[1], wx, wy], d):
				_bs[2] += 1
				break
		_bs[3] = maxi(_bs[3], Time.get_ticks_usec() - t1)

## What each side of a town gives: none / nosea (no open sea beyond) / plan<code> / back / ok.
func _sides(s, h: Vector2i) -> Array:
	var l := Landing.new()
	var out := []
	for d in Landing.DIRS:
		var b: Array = l._beach(s, h, d)
		if b.is_empty():
			out.append("none")
			continue
		if l._route(s, _q(), b, d):
			out.append("ok")
			continue
		var r := "nosea"
		for far in Landing.OFFSHORE:
			var p := Vector2i(posmod(int(b[2]) + int(d[0]) * int(far) / 4, Defs.WORLD_W), int(b[3]) + int(d[1]) * int(far) / 4)
			if Landing.open_water(s, p.x, p.y) and s.world.gen.is_ocean(p.x, p.y):
				var pl: Dictionary = Ships.plan(s.world, p, [Vector2i(int(b[2]), int(b[3]))])
				r = "plan%d" % int(pl.code) if int(pl.code) != Ships.P_OK else "back"
				break
		out.append(r)
	return out
