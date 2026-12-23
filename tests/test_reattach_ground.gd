extends RefCounted
## Lane join-hitch: a re-attach after a join keeps the drawn ground up and makes it again from the re-loaded world a few
## chunks per frame (chunk_renderer.setup(world, true)), instead of building it twice in one frame.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const View = preload("res://tests/test_mp_view.gd")
const DT := 1.0 / 60.0

static func _reload(s):
	var s2 = Sim.new()
	SaveSystem.from_json(SaveSystem.to_json(s, 0), s2)
	return s2

## Frames until the ground on the screen is complete and made from the World of now; -1: never.
static func _settle(m) -> int:
	for i in 3000:
		m._process(DT)
		if i > 5 and m.chunks._stale.is_empty() and m.chunks._live.size() > 0 and m.objects.pending() == 0:
			return i
	return -1

## A headless run keeps the picture a texture was made with and drops every update() of it: nothing drawn again could be
## read back. There the drawn chunks lose their textures, so each one made again gets a new one ("no picture" = it was not).
static func _drop_pictures(r) -> void:
	var img := Image.create_empty(1, 1, false, Image.FORMAT_R8)
	var tex := ImageTexture.create_from_image(img)
	img.fill(Color.WHITE)
	tex.update(img)
	if tex.get_image().get_data() != img.get_data():
		for spr: Sprite2D in r._live.values():
			spr.texture = null

static func _screen(r) -> Array:
	var out: Array = r._live.keys()
	out.sort()
	return out

## Drawn chunks that differ from what chunk_renderer would make from its World now, and in what.
static func _wrong(r) -> Array:
	var bad: Array = []
	for k: Vector2i in r._live:
		var spr: Sprite2D = r._live[k]
		var img: Image = (spr.texture as ImageTexture).get_image() if spr.texture != null else null
		var want: PackedByteArray = r.id_map(k)
		var what := ""
		if img == null:
			what += " no picture"
		elif img.get_data() != want:
			var got := img.get_data()
			var n := 0
			for i in mini(got.size(), want.size()):
				n += int(got[i] != want[i])
			what += " %d tiles" % n
		if spr.get_child(0).items != r._deposit_items(k, spr.get_child(0)):
			what += " deposits"
		if spr.get_child(1).items != r._road_items(k):
			what += " roads"
		if what != "":
			bad.append(str(k) + what)
	return bad

func scene_test_reattach_keeps_the_ground_up(t) -> void:
	var m = View.new()._new_main(t)
	var s = View._mp_sim(2)
	s.paused = true                # (nothing may change a tile between the drawing and the look at it)
	m._attach(s, true)
	t.check(_settle(m) >= 0, "first world drawn")
	var r = m.chunks
	t.check(_wrong(r).is_empty(), "first world, wrong: %s" % [_wrong(r)])
	var before := _screen(r)
	var s2 = _reload(s)
	# One tile differs in the re-loaded world (as after a real step out): the ground must show the new one in the end.
	var h: Vector2i = s2.players[0].colony.home
	var at := Vector2i(h.x, h.y)
	var now: int = s2.world.tile(at.x, at.y)
	s2.world.set_tile(at.x, at.y, Defs.Terrain.SAND if now != Defs.Terrain.SAND else Defs.Terrain.GRASS)
	s2.world.dirty_chunks.clear()
	var made: int = s2.world.cached_count()
	m._net_attached(s2, false)
	t.check(s2.world.cached_count() == made, "the attach itself made %d chunks" % (s2.world.cached_count() - made))
	t.check(_screen(r) == before and r._stale.size() == before.size(), "the ground stays up: %d of %d, %d to make again" % [r._live.size(), before.size(), r._stale.size()])
	t.check(r._live.values().all(func(x): return x.visible), "nothing hidden")
	_drop_pictures(r)
	var n := _settle(m)
	t.check(n >= 0, "every kept chunk was made again")
	t.check(r.world == s2.world and _wrong(r).is_empty(), "the re-loaded world, wrong: %s" % [_wrong(r)])
	# A second one while the first is still being made again.
	m._net_attached(_reload(s2), false)
	m._process(DT)
	var s4 = _reload(s2)
	m._net_attached(s4, false)
	_drop_pictures(r)
	t.check(_settle(m) >= 0 and r.world == s4.world and _wrong(r).is_empty(), "two in a row, wrong: %s" % [_wrong(r)])
	m.queue_free()

## Drawn for another player: the old picture is dropped, not kept (it may show what this player has not explored).
func scene_test_reattach_for_another_player_drops_it(t) -> void:
	var m = View.new()._new_main(t)
	var s = View._mp_sim(2)
	m._attach(s, true)
	t.check(_settle(m) >= 0, "first world drawn")
	var r = m.chunks
	var s2 = _reload(s)
	r.me = 1 - r.me
	m.sim = s2
	r.setup(s2.world, true)
	t.check(r._live.is_empty() and r._stale.is_empty(), "kept %d chunks of another player" % r._live.size())
	m.queue_free()
