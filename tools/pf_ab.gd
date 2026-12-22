extends SceneTree
## Lane perf5-pf: Pathfind A/B in one process. The lane's sim/pathfind.gd against main's copy at
## tools/_perf5_base/sim/pathfind.gd (uncommitted, as for tools/cloud_perf5_bench.sh), on the same worlds and the
## same calls in the same order: random path asks, component checks (full and budgeted), reach_area and area_sig
## round several landings, with buildings (blocked tiles) and passability edits between rounds. Every answer and
## counter must match (PFAB bad=0); usec per call and per A* node for each side.
## godot --headless --path . -s tools/pf_ab.gd [-- --seeds=3,7,11 --asks=400]

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const T = Defs.Terrain

var L
var B
var bad := 0
var us := {}
var W                               # the seed's world
var slot := [null, null]            # World.path_cache of the base side and of the lane side (space-w0)

func _init() -> void:
	var seeds := [3, 7, 11, 1, 2]
	var asks := 400
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = []
			for s in a.substr(8).split(","):
				seeds.append(int(s))
		elif a.begins_with("--asks="):
			asks = int(a.substr(7))
	# Packed arrays: a local copy of a static shares its data (the lane's A* relies on it only for speed).
	var p := PackedInt32Array([1])
	var q := p
	q.append(2)
	print("PFAB packed_shared=%s" % (p.size() == 2))
	L = load("res://sim/pathfind.gd")
	if not FileAccess.file_exists("res://tools/_perf5_base/sim/pathfind.gd"):
		print("PFAB no base copy")
		quit(1)
		return
	B = load("res://tools/_perf5_base/sim/pathfind.gd")
	for sd in seeds:
		_seed(int(sd), asks)
	var keys := us.keys()
	keys.sort()
	for k in keys:
		var e: Array = us[k]
		print("PFAB time %s calls=%d base_us=%d lane_us=%d per_call base=%.1f lane=%.1f ratio=%.2f" % [k, e[0], e[1], e[2],
			float(e[1]) / maxi(e[0], 1), float(e[2]) / maxi(e[0], 1), float(e[2]) / maxi(e[1], 1)])
	for k2 in ["find", "win_nocheck"]:
		var nd: Array = us.get(k2, [0, 0, 0, 0])
		print("PFAB astar %s nodes=%d us_per_node base=%.2f lane=%.2f" % [k2, nd[3], float(nd[1]) / maxi(nd[3], 1),
			float(nd[2]) / maxi(nd[3], 1)])
	print("PFAB result bad=%d" % bad)
	quit(0 if bad == 0 else 1)

func _t(k: String, b_us: int, l_us: int, nodes: int = 0) -> void:
	var e: Array = us.get(k, [0, 0, 0, 0])
	e[0] += 1
	e[1] += b_us
	e[2] += l_us
	e[3] += nodes
	us[k] = e

func _same(a, b) -> bool:
	return typeof(a) == typeof(b) and a == b

func _counters(P) -> Array:
	return [P.last_expanded, P.proved, P.relabels, P.border_calls, P.reach_calls, P.orc_res.duplicate(), P._serial,
		P.calls, P.fails]

func _bad(what: String) -> void:
	bad += 1
	if bad <= 12:
		print("PFAB MISMATCH ", what)

## Calls f on base and lane (order alternating by `flip`), compares answers and counters.
func _both(k: String, flip: bool, f: Callable, nodes_from_last: bool = false) -> void:
	var rb = null
	var rl = null
	var tb := 0
	var tl := 0
	for side in 2:
		var use_b := (side == 0) != flip
		var P = B if use_b else L
		W.path_cache = slot[0 if use_b else 1]     # each side its own cache, also when both keep it in the world
		var t0 := Time.get_ticks_usec()
		var r = f.call(P)
		var dt := Time.get_ticks_usec() - t0
		slot[0 if use_b else 1] = W.path_cache
		if use_b:
			rb = r
			tb = dt
		else:
			rl = r
			tl = dt
	var cb := _counters(B)
	var cl := _counters(L)
	if not _same(rb, rl) or cb != cl:
		_bad("%s: base %s %s lane %s %s" % [k, str(rb).left(120), cb, str(rl).left(120), cl])
	_t(k, tb, tl, int(L.last_expanded) if nodes_from_last else 0)

## Both sides forget everything: no labels, all counters 0. new_game asks only the sim's own Pathfind (the lane), so
## without this the lane starts with labels, serials and counters the base copy lacks, and every later counter and
## area_sig value differs with all answers equal (bad=7865). Replaying new_game's calls on the base copy broke when
## new_game got another one (5280830b3: crate_reach in add_colonists).
func _fresh(w) -> void:
	W = w
	slot = [null, null]
	w.path_cache = null
	for P in [B, L]:
		if P.get("_ow") != null:        # a copy from before space-w0 keeps its caches in statics: drop them
			P._ow = 0
			P._warm_calls = 0
			P._warm_i = 0
		P.last_expanded = 0
		P.proved = 0
		P.relabels = 0
		P.border_calls = 0
		P.reach_calls = 0
		P.orc_res = PackedInt32Array([0, 0, 0, 0, 0])
		P._serial = 0
		P.calls = 0
		P.fails = 0

func _seed(sd: int, asks: int) -> void:
	var s = Sim.new()
	s.new_game(sd)
	var w = s.world
	var home: Vector2i = s.colony.home
	_fresh(w)
	var n := Defs.CHUNK_SIZE
	# Every chunk the asks can touch generated up front: neither side generates terrain the other then finds cached.
	for dy in range(-13, 14):
		for dx in range(-13, 14):
			var cy := floori(float(home.y) / n) + dy
			if cy >= 0 and cy < Defs.WORLD_HEIGHT_CHUNKS:
				w.get_chunk(posmod(home.x, Defs.WORLD_W) / n + dx, cy)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7000 + sd
	var gen0: int = w.gen_count
	var feet: Array = []                # placed footprints [x, y, fw, fh]
	for i in asks:
		if i % 20 == 0:
			_edit(w, home, rng, feet)
		var far := i % 20 == 19
		var r := 150 if far else 45
		var st := home + Vector2i(rng.randi_range(-r, r), rng.randi_range(-r, r))
		var g := home + Vector2i(rng.randi_range(-r, r), rng.randi_range(-r, r))
		var goals := {}
		match i % 4:
			0:
				goals[Defs.tkey(g.x, g.y)] = true
			1:
				for oy in range(-1, 2):
					for ox in range(-1, 2):
						if w.passable(g.x + ox, g.y + oy):
							goals[Defs.tkey(g.x + ox, g.y + oy)] = true
			2:
				if not feet.is_empty():
					var ft: Array = feet[rng.randi_range(0, feet.size() - 1)]
					for t in _ring(ft):
						goals[Defs.tkey(t.x, t.y)] = true
					g = Vector2i(ft[0] + 1, ft[1] + 1)
			3:
				goals[Defs.tkey(g.x, g.y)] = true
				goals[Defs.tkey(g.x + 7, g.y - 3)] = true
		if goals.is_empty() or goals.has(Defs.tkey(st.x, st.y)):
			continue
		var budget: int = [40, 300, 1000, 4000, 6000][rng.randi_range(0, 4)]
		if far:
			budget = 6000
		var cf := rng.randi_range(0, 1) == 1
		var flip := i % 2 == 1
		_both("find", flip, func(P): return P.find(w, st, goals, g, budget, cf), true)
		_both("win_nocheck", flip, func(P): return P._find_win(w, st, goals, g, budget, false, false), true)
		_both("sync", flip, func(P): P._sync(w); return 0)
		if i % 3 == 0:
			_both("connected", flip, func(P): return P.connected(w, st, goals))
		if i % 5 == 0:
			_both("connected_full", flip, func(P): return P.connected(w, st, goals, true))
		if i % 4 == 2 and not feet.is_empty():
			var ft: Array = feet[rng.randi_range(0, feet.size() - 1)]
			var starts: Array = _ring(ft)
			var rr := rng.randi_range(2, 32)
			var c := Vector2i(ft[0] + 1, ft[1] + 1)
			var rect := Rect2i(c.x - rr, c.y - rr, 2 * rr + 1, 2 * rr + 1)
			_both("area_sig", flip, func(P): return P.area_sig(w, starts, rect))
			_both("reach_area", flip, func(P): return P.reach_area(w, starts, rect))
	print("PFAB seed=%d asks=%d chunks_generated_during=%d bad_so_far=%d" % [sd, asks, w.gen_count - gen0, bad])

func _ring(ft: Array) -> Array:
	var out: Array = []
	for y in range(ft[1] - 1, ft[1] + ft[3] + 1):
		for x in range(ft[0] - 1, ft[0] + ft[2] + 1):
			if x < ft[0] or x >= ft[0] + ft[2] or y < ft[1] or y >= ft[1] + ft[3]:
				out.append(Vector2i(x, y))
	return out

## Buildings come and go (blocked tiles), and now and then a tile turns to water or back (passability edits) or a
## tree to a stump (bytes change, passability doesn't).
func _edit(w, home: Vector2i, rng: RandomNumberGenerator, feet: Array) -> void:
	for j in rng.randi_range(1, 4):
		var fw := rng.randi_range(1, 4)
		var fh := rng.randi_range(1, 4)
		var x := home.x + rng.randi_range(-40, 40)
		var y := home.y + rng.randi_range(-40, 40)
		var ft := [x, y, fw, fh]
		feet.append(ft)
		for yy in range(y, y + fh):
			for xx in range(x, x + fw):
				w.blocked[Defs.tkey(xx, yy)] = 900 + feet.size()
	if feet.size() > 12 and rng.randi_range(0, 1) == 1:
		var ft: Array = feet.pop_at(rng.randi_range(0, feet.size() - 1))
		for yy in range(ft[1], ft[1] + ft[3]):
			for xx in range(ft[0], ft[0] + ft[2]):
				w.blocked.erase(Defs.tkey(xx, yy))
	for j in 3:
		var x := home.x + rng.randi_range(-45, 45)
		var y := home.y + rng.randi_range(-45, 45)
		var t: int = w.tile(x, y)
		if t == T.FOREST:
			w.set_tile(x, y, T.STUMP)
		elif t == T.WATER:
			w.set_tile(x, y, T.GRASS)
		elif rng.randi_range(0, 3) == 0:
			w.set_tile(x, y, T.WATER)
