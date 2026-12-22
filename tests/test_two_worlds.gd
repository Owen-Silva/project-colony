extends RefCounted
## Lane space-w0: several live worlds in one process. Pathfind's caches (component labels, borders, building tiles) belong
## to each World (World.path_cache): Sims stepped in turn play exactly as each would alone, whoever's cache is warm or
## cold, one world's asks never touch another's cache, and a freed World takes its cache with it.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Det = preload("res://tests/test_lockstep_det.gd")

const TICKS := 1200
const EVERY := 100

## state_hash every EVERY ticks and the md5 of the whole save at the end, for Sims stepped in turn.
static func _run(sims: Array, ticks: int) -> Array:
	var out: Array = []
	for s in sims:
		out.append([])
	for i in ticks:
		for k in sims.size():
			sims[k].step()
			if (i + 1) % EVERY == 0:
				out[k].append(sims[k].state_hash())
	for k in sims.size():
		out[k].append(Det._full(sims[k]))
	return out

func test_two_worlds_in_turn_play_as_alone(t) -> void:
	var alone: Array = []
	for sd in [4242, 91]:
		alone.append(_run([Det._town(sd)], TICKS)[0])
	var both := _run([Det._town(4242), Det._town(91)], TICKS)
	t.check(alone[0] != alone[1], "the two seeds are different games")
	for k in 2:
		t.check(both[k] == alone[k], "world %d stepped in turn with another: same hashes and save as alone" % k)

## A player who joins starts with a cold cache while the host's is warm, beside another live world: same game.
func test_two_worlds_cold_joiner_matches_warm_host(t) -> void:
	var host = Det._town(4242)
	var other = Det._town(91)
	for i in 600:
		host.step()
		other.step()
	var join = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(host, 1), join) == "", "the host's save loads")
	t.check(join.world.path_cache != host.world.path_cache, "the joiner's cache is its own")
	var r := _run([host, other, join], 600)
	t.check(r[0] == r[2], "cold joiner and warm host: same hashes and save")

static func _ask(s, dx: int) -> int:
	var h: Vector2i = s.colony.home
	return Pathfind.connected(s.world, Vector2i(h.x + 2, h.y + 2),
		{Defs.tkey(posmod(h.x + dx, Defs.WORLD_W), h.y + 5): true}, true)

func test_two_worlds_keep_their_own_labels(t) -> void:
	var a = Sim.new()
	a.new_game(3)
	var b = Sim.new()
	b.new_game(7)
	var ra := _ask(a, 20)
	var rb := _ask(b, 20)
	var ca = a.world.path_cache
	var n0: int = Pathfind.relabels
	for i in 5:
		t.check(_ask(a, 20) == ra and _ask(b, 20) == rb, "same answers on every switch (%d)" % i)
	t.check(Pathfind.relabels == n0, "switching worlds relabels nothing (%d)" % (Pathfind.relabels - n0))
	t.check(a.world.path_cache == ca and ca != b.world.path_cache, "each world keeps its own cache")
	# LAB_MAX empties the full world's cache only, and its answers stay the same.
	var nb: int = b.world.path_cache.lab.size()
	for i in Pathfind.LAB_MAX:
		ca.lab[-1 - i] = PackedInt32Array()
	Pathfind._sync(a.world)
	t.check(ca.lab.is_empty(), "a full cache is emptied")
	t.check(nb > 0 and b.world.path_cache.lab.size() == nb, "the other world's labels stay")
	t.check(_ask(a, 20) == ra, "same answer from the emptied cache")

func test_two_worlds_freed_world_frees_its_cache(t) -> void:
	var w = World.new(5)
	Pathfind.connected(w, Vector2i(100, 200), {Defs.tkey(110, 200): true}, true)
	var ww: WeakRef = weakref(w)
	var wc: WeakRef = weakref(w.path_cache)
	t.check(wc.get_ref() != null and w.path_cache.lab.size() > 0, "the check made a cache")
	w = null
	t.check(ww.get_ref() == null and wc.get_ref() == null, "a freed World frees its cache")
	var s = Det._town(12)
	for i in 60:
		s.step()
	ww = weakref(s.world)
	wc = weakref(s.world.path_cache)
	t.check(wc.get_ref() != null, "a played Sim's world has a cache")
	s = null
	t.check(ww.get_ref() == null and wc.get_ref() == null, "a dropped Sim frees its World and the cache")
