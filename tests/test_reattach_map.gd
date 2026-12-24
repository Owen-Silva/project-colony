extends RefCounted
## Lane join-hitch: a re-attach after a join keeps the drawn map (minimap and full map share it) up and stamps it again
## from the re-loaded world, instead of going blank. In the end it is byte for byte the map a fresh cache draws.

const Defs = preload("res://sim/defs.gd")
const MapView = preload("res://game/map_view.gd")
const MeView = preload("res://game/me_view.gd")
const Ground = preload("res://tests/test_reattach_ground.gd")
const View = preload("res://tests/test_mp_view.gd")

static func _settle(r, at: Vector2i) -> bool:
	for i in 400:
		r.update(at.x, at.y, 20000)
		if i > 2 and r.pending.is_empty():
			return true
	return false

## What the kept regions draw differently from a cache made new from the same world.
static func _wrong(r, s, at: Vector2i) -> Array:
	var f = MapView.Regions.new()
	f.me = r.me
	f.reset(s)
	if not _settle(f, at):
		return ["the fresh map never finished"]
	var bad: Array = []
	for rk: Vector2i in f.regions:
		if not r.regions.has(rk):
			bad.append("%s missing" % rk)
			continue
		var a: Array = r.regions[rk]
		var b: Array = f.regions[rk]
		for q in [[0, "terrain"], [2, "ore"], [4, "fog"]]:
			if (a[q[0]] as Image).get_data() != (b[q[0]] as Image).get_data():
				bad.append("%s %s" % [rk, q[1]])
		if a[6] != b[6]:
			bad.append("%s fog bits" % rk)
		if a[8] != b[8]:
			bad.append("%s ore marks" % rk)
	if r.regions.size() != f.regions.size():
		bad.append("%d regions, fresh %d" % [r.regions.size(), f.regions.size()])
	return bad

func scene_test_reattach_keeps_the_map_up(t) -> void:
	var m = View.new()._new_main(t)
	var s = View._mp_sim(2)
	s.paused = true
	m._attach(s, true)
	var r = m.map_view.regions
	var h: Vector2i = s.players[0].colony.home
	t.check(_settle(r, h) and not r.regions.is_empty(), "first map drawn (%d regions)" % r.regions.size())
	t.check(_wrong(r, s, h).is_empty(), "first map, wrong: %s" % [_wrong(r, s, h)])
	var before := {}
	for rk: Vector2i in r.regions:
		before[rk] = [r.regions[rk][1], (r.regions[rk][0] as Image).get_data()]
	var s2 = Ground._reload(s)
	# The re-loaded world differs in one tile and in land explored far away: both must show in the end.
	var now: int = s2.world.tile(h.x, h.y)
	s2.world.set_tile(h.x, h.y, Defs.Terrain.SAND if now != Defs.Terrain.SAND else Defs.Terrain.GRASS)
	s2.world.dirty_chunks.clear()
	s2.world.map_dirty.clear()
	var ex = MeView.explore(s2, r.me)
	ex.reveal_disc(s2.world, posmod(h.x + 70, Defs.WORLD_W), h.y, 12)
	ex.fog_dirty.clear()
	ex.view_chunks.clear()
	m._net_attached(s2, false)
	var gone: Array = before.keys().filter(func(k): return not r.regions.has(k))
	t.check(r == m.map_view.regions and gone.is_empty(), "the map stays up: %d of %d regions gone" % [gone.size(), before.size()])
	if gone.is_empty():
		t.check(before.keys().all(func(k): return r.regions[k][1] == before[k][0] and (r.regions[k][0] as Image).get_data() == before[k][1]),
				"the same picture in the attach frame")
	t.check(r.sim == s2 and m.minimap.regions == r, "drawn from the re-loaded world from now on")
	t.check(_settle(r, h), "every chunk was stamped again")
	t.check(_wrong(r, s2, h).is_empty(), "the re-loaded world, wrong: %s" % [_wrong(r, s2, h)])
	# Once more while the first is still being stamped.
	m._net_attached(Ground._reload(s2), false)
	r.update(h.x, h.y, 1)
	var s4 = Ground._reload(s2)
	m._net_attached(s4, false)
	t.check(_settle(r, h) and r.sim == s4 and _wrong(r, s4, h).is_empty(), "two in a row, wrong: %s" % [_wrong(r, s4, h)])
	m.queue_free()

## Drawn for another player: dropped, never kept (it may show land this player has not explored).
func scene_test_reattach_map_for_another_player_drops_it(t) -> void:
	var m = View.new()._new_main(t)
	var s = View._mp_sim(2)
	m._attach(s, true)
	var r = m.map_view.regions
	t.check(_settle(r, s.players[0].colony.home) and not r.regions.is_empty(), "first map drawn")
	r.me = 1 - r.me
	m.map_view.reset(Ground._reload(s), true)
	t.check(r.regions.is_empty(), "kept %d regions of another player" % r.regions.size())
	m.queue_free()
