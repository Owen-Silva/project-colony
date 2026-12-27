extends RefCounted
## Going from planet to planet and back paints each of them once: the planet on the screen and the one before it keep their
## finished looks (game/art/biome_bake.gd). The looks put back are the painted ones to the pixel, the older planet is let
## go, and nothing of one planet is left on the other.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Art = preload("res://game/art/art.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const Ambient = preload("res://game/art/ambient.gd")
const ObjectLayer = preload("res://game/object_layer.gd")
const A := [1, 4, 11]                    # landscapes of three planets
const B := [0, 7, 9]
const C := [2, 20]
const HOME := [0]                        # an old world: nothing is painted for it

func _ids(who: Array) -> PackedByteArray:
	return PackedByteArray(who)

func _pal(who: Array) -> PackedByteArray:
	var pv := PackedByteArray()
	pv.resize(who.size())
	pv.fill(0 if who == HOME else Params.pal_pack(1, 1, 1))
	return pv

## To planet `who` as the game goes there (painted by the workers). True = its looks were there at once.
func _go(who: Array) -> bool:
	var p = Bake.begin(_ids(who), _pal(who))
	var there: bool = p.task < 0 and Bake.ready(p)
	Bake.finish(p)
	return there

func _sha(bytes: Array) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	for b: PackedByteArray in bytes:
		h.update(b)
	return h.finish().hex_encode().left(16)

## Everything the ground, the objects and the map of the planet on the screen are drawn from.
func _looks() -> Dictionary:
	var set = Art.get_set()
	var p = Bake.current()
	var names: Array = set.extra_names().duplicate()
	var pics: Array = names.map(func(n): return set.images[n].get_data())
	return {"atlas": _sha([set.atlas_image.get_data()]), "ground": _sha(set.ground_images.map(func(im): return im.get_data())),
		"layers": set.ground_tex.get_layers(), "names": names, "pics": _sha(pics) if not pics.is_empty() else "",
		"regions": str(set.regions).sha256_text(), "windows": str(set.windows).sha256_text(), "anims": set.anims.keys(),
		"grounds": Array(set.ground_names), "rows": str([p.rows, p.kinds, p.lut, p.row_of]).sha256_text(),
		"extras": str(p.extras).sha256_text(), "species": str(p.species).sha256_text(), "biomes": p.biomes}

## The atlas picture the planet packed, as the screen holds it: with level sprites drawn, the atlas on the screen is that
## picture with the level band added under it (game/art/levels_atlas.gd restore), so the picture is the one under the band.
func _drawn(set) -> Image:
	return set.levels.below_image(set.atlas_image) if set.levels != null else set.atlas_image

func _differ(a: Dictionary, b: Dictionary) -> String:
	return ", ".join(PackedStringArray(a.keys().filter(func(k): return a[k] != b[k])))

func test_there_and_back_paints_each_planet_once(t) -> void:
	Bake.reset()
	var b0: int = Bake.bakes
	t.check(not _go(A) and not _go(B), "two new planets are painted")
	var b := _looks()
	var pack = Bake.current().get("packed")
	t.check(pack is Dictionary and is_same(pack.get("atlas"), _drawn(Art.get_set())), "the planet holds the picture the worker packed")
	t.check(_go(A), "back: the looks of the planet before are there at once")
	var a := _looks()
	for i in 3:
		t.check(_go(B) and _differ(b, _looks()) == "", "turn %d there: at once, the same looks (%s)" % [i, _differ(b, _looks())])
		t.check(_go(A) and _differ(a, _looks()) == "", "turn %d back: at once, the same looks (%s)" % [i, _differ(a, _looks())])
	_go(B)
	pack = Bake.current().get("packed")
	t.check(pack is Dictionary and is_same(pack.get("atlas"), _drawn(Art.get_set())), "put back from that picture, not packed again")
	t.check(Bake.bakes == b0 + 2, "ten turns, two planets, two paintings (%d)" % (Bake.bakes - b0))
	Bake.reset()
	_go(A)
	t.check(_differ(a, _looks()) == "", "the looks put back are those of a fresh painting (%s)" % _differ(a, _looks()))
	Bake.reset()

## A game that never leaves home: what its planet holds for a way back is what the screen is drawn from anyway, but for the
## ground layers with their smaller copies.
func test_one_planet_holds_nothing_big_twice(t) -> void:
	Bake.reset()
	_go(A)
	var set = Art.get_set()
	var pack = Bake.current().get("packed")
	t.check(pack is Dictionary and pack.has("atlas"), "the planet has the pack the worker made")
	if not (pack is Dictionary and pack.has("atlas")):
		return
	var twice := 0 if is_same(pack.atlas, _drawn(set)) else (pack.atlas as Image).get_data().size()   # the band's own copy is not the planet's
	for im: Image in pack.layers:
		twice += im.get_data().size()
	for j in Bake.current().jobs:
		for n: String in j.part.images:
			twice += 0 if is_same(set.images.get(n), j.part.images[n]) else (j.part.images[n] as Image).get_data().size()
	print("  held twice: %.2f MB" % (twice / 1e6))
	t.check(twice < 5000000, "one planet holds under 5 MB twice (%.2f MB)" % (twice / 1e6))
	Bake.reset()

func test_an_old_home_keeps_the_planet(t) -> void:
	Bake.reset()
	_go(HOME)
	var home := _looks()
	var b0: int = Bake.bakes
	_go(A)
	var a := _looks()
	for i in 2:
		t.check(_go(HOME) and _differ(home, _looks()) == "", "home has its own looks, nothing of the planet (%s)" % _differ(home, _looks()))
		t.check(_go(A) and _differ(a, _looks()) == "", "the planet again: at once, the same looks (%s)" % _differ(a, _looks()))
	t.check(Bake.bakes == b0 + 1, "painted once (%d)" % (Bake.bakes - b0))
	Bake.reset()

## (its own function: a value on the way out would hold the planet)
func _weak() -> WeakRef:
	return weakref(Bake.current())

func test_the_older_planet_is_let_go(t) -> void:
	Bake.reset()
	_go(A)
	var a := _weak()
	_go(B)
	var b := _weak()
	t.check(a.get_ref() != null, "the planet before is kept")
	_go(C)
	t.check(a.get_ref() == null and b.get_ref() != null, "a third planet: the oldest is let go, the one before is kept")
	var b0: int = Bake.bakes
	t.check(_go(B) and not _go(A) and Bake.bakes == b0 + 1, "the one before is there at once, the oldest is painted anew")
	Bake.reset()
	t.check(b.get_ref() == null, "reset lets go of both")
	b0 = Bake.bakes
	t.check(not _go(A) and Bake.bakes == b0 + 1, "after reset everything is painted anew")
	Bake.reset()

## What a window sees of a planet that is kept and not on the screen (its map, ui/landing_picker.gd).
func test_a_kept_planet_shows_its_own_pictures(t) -> void:
	Bake.reset()
	_go(A)
	var a = Bake.current()
	var want: Array = range(a.keys.size()).map(func(r): return Bake.looks(a, r))
	for who in [HOME, B]:
		_go(who)
		t.check(is_same(Bake.painted(a), a), "on %s: the kept planet counts as painted" % [who])
		for r in a.keys.size():
			t.check(Bake.looks(a, r) == want[r], "on %s: row %s of the kept planet looks as on the screen" % [who, a.keys[r]])
	Bake.reset()
	t.check(Bake.painted(a) == null, "reset: not painted any more")

## The same with a band of level sprites in the atlas, as a game that has drawn a level icon has (and as the shared art set
## is after tests/test_levels_view.gd): the planet still holds its packed picture, and nothing big twice.
func test_a_kept_planet_under_a_level_band(t) -> void:
	var set = Art.get_set()
	if set.levels == null:
		set.levels = load("res://game/art/levels_atlas.gd").new(set)
	load("res://ui/inventory.gd").level_icon("woodcutter", 3)   # asks the atlas for the L3 sprite
	set.levels.flush()
	t.check(not set.levels.names().is_empty(), "setup: a level band is in the atlas")
	test_there_and_back_paints_each_planet_once(t)
	test_one_planet_holds_nothing_big_twice(t)

## The renderer: no cover and no wait on the second visit, every square in the planet's own material.
func scene_test_second_visit_stands_at_once(t) -> void:
	Bake.reset()
	var w1 = World.new(424242, 2, _ids(A))
	var w2 = World.new(77, 2, _ids(B))
	t.check(w1.biome_set() == _ids(A) and w2.biome_set() == _ids(B), "setup: two different planets")
	var r = ChunkRenderer.new()
	r.async_gen = false
	t.root.add_child(r)
	var mats := {}
	for w in [w1, w2]:
		r.setup(w)
		r.drain_bake()
		mats[w] = r._base.get_shader_parameter("layer_of")
	var b0: int = Bake.bakes
	for i in 2:
		for w in [w1, w2]:
			r.clear()
			r.setup(w)
			t.check(not r.bake_pending() and r.cover == null, "visit %d: the own ground at once, no cover" % (i + 2))
			t.check(r.planet.biomes == w.biome_set() and r._base.get_shader_parameter("layer_of") == mats[w], "visit %d: the planet's own table" % (i + 2))
	t.check(Bake.bakes == b0, "nothing is painted again (%d)" % (Bake.bakes - b0))
	r.queue_free()
	Bake.reset()
	Ambient.view_biome = 0

const CPX := float(Defs.CHUNK_SIZE * Defs.TILE_PX)
const VIEW := Vector2(1920, 1080)

## Squares on the screen without their ground, counted here and not by the renderer.
func _holes(r, at: Vector2, view: Vector2) -> int:
	var n := 0
	for y in range(maxi(floori((at.y - view.y * 0.5) / CPX), 0), mini(floori((at.y + view.y * 0.5) / CPX), Defs.WORLD_HEIGHT_CHUNKS - 1) + 1):
		for x in range(floori((at.x - view.x * 0.5) / CPX), floori((at.x + view.x * 0.5) / CPX) + 1):
			n += int(not r._live.has(Vector2i(x, y)))
	return n

func _make_land(w, at: Vector2, view: Vector2) -> void:
	for y in range(floori((at.y - view.y * 0.5) / CPX) - 2, floori((at.y + view.y * 0.5) / CPX) + 3):
		for x in range(floori((at.x - view.x * 0.5) / CPX) - 2, floori((at.x + view.x * 0.5) / CPX) + 3):
			if y >= 0 and y < Defs.WORLD_HEIGHT_CHUNKS:
				w.get_chunk(x, y)

## Objects that note the time they are given.
class Trees extends ObjectLayer:
	var given := 0
	func update_view(view: Rect2, hold_usec := 0) -> void:
		given = hold_usec
		super(view, hold_usec)

## The frames after a turn or a landing are seen (no cover): however long the frame before was, none of them makes more than
## the everyday budget's squares, and ground and trees together get 8 ms. Under a cover a slow machine still gets more.
## (Counted, not timed: with a budget of 0 one square a frame; the frame before is said to have taken 0.4 s.)
func scene_test_no_long_frame_after_the_turn(t) -> void:
	Bake.reset()
	var w = World.new(424242, 2, _ids(A))
	var at := Vector2(150.5 * CPX, (Defs.WORLD_HEIGHT_CHUNKS / 2 + 0.5) * CPX)
	var r = ChunkRenderer.new()
	r.async_gen = false
	r.budget_usec = 0
	t.root.add_child(r)
	r.objects = Trees.new()
	r.objects.ysort = Node2D.new()
	t.root.add_child(r.objects.ysort)
	t.root.add_child(r.objects)
	r.setup(w)
	r.drain_bake()
	r.set_origin(at.x, at.y)
	_make_land(w, at, VIEW)
	r.clear()
	r.setup(w)
	r.at_once()
	r.update_view(at.x, at.y, VIEW)
	t.check(r.cover == null and r._hold_t0 > 0 and _holes(r, at, VIEW) == 0, "setup: the turn's own frame, all its ground, the trees to come")
	var most := 0
	var given := 0
	var n := 0
	while r._hold_t0 > 0 and n < 2000:
		var b0: int = r.built_total
		r._view_t = Time.get_ticks_usec() - 400000
		r.update_view(at.x, at.y, VIEW)
		most = maxi(most, r.built_total - b0)
		given = maxi(given, r.objects.given)
		n += 1
	print("  after the turn: %d frames, at most %d squares and %d us for the trees in one" % [n, most, given])
	t.check(n > 0 and most <= 1, "no frame makes more squares than the everyday budget (%d)" % most)
	t.check(given > 0 and given <= 8000, "no frame gives the trees more than 8 ms (%d us)" % given)
	r.clear()
	r.setup(w)
	r.cover_landing()
	t.check(r.cover != null and r.cover.covering(), "setup: a cover is up")   # (looked at before: a fast machine is done in one frame)
	r._view_t = Time.get_ticks_usec() - 400000
	var c0: int = r.built_total
	r.update_view(at.x, at.y, VIEW)
	print("  under a cover: %d squares and %d us for the trees in one frame" % [r.built_total - c0, r.objects.given])
	t.check(r.built_total - c0 > 1 or r.objects.given > 8000, "under a cover a slow machine still makes more in a frame")
	r.drain_bake()
	r.clear()
	r.objects.ysort.queue_free()
	r.objects.queue_free()
	r.queue_free()
	Bake.reset()
	Ambient.view_biome = 0

## The turn itself (main.show_body): no cover any more, so the first picture has all of its ground, however small the budget;
## the trees follow with the bigger budget; land that is not made yet comes in under the cover.
func scene_test_first_picture_has_all_its_ground(t) -> void:
	Bake.reset()
	var w1 = World.new(424242, 2, _ids(A))
	var w2 = World.new(77, 2, _ids(B))
	var at := Vector2(150.5 * CPX, (Defs.WORLD_HEIGHT_CHUNKS / 2 + 0.5) * CPX)
	var r = ChunkRenderer.new()
	r.async_gen = false
	r.budget_usec = 0
	t.root.add_child(r)
	r.objects = ObjectLayer.new()
	r.objects.ysort = Node2D.new()                 # (main.gd gives it its own)
	t.root.add_child(r.objects.ysort)
	t.root.add_child(r.objects)
	for w in [w1, w2]:
		r.setup(w)
		r.drain_bake()
	r.set_origin(at.x, at.y)
	_make_land(w1, at, VIEW * 2.0)
	for view: Vector2 in [VIEW, VIEW * 2.0]:       # the usual zoom, and further away
		r.clear()
		r.setup(w1)
		r.at_once()
		t.check(r.cover == null, "%s: no cover" % view)
		r.update_view(at.x, at.y, view)
		t.check(_holes(r, at, view) == 0, "%s: no hole in the first picture (%d)" % [view, _holes(r, at, view)])
		t.check(r.cover == null and r._hold_t0 > 0, "%s: the trees have the bigger budget" % view)
		var n := 0
		while r._hold_t0 > 0 and n < 2000:
			r.update_view(at.x, at.y, view)
			n += 1
		t.check(r._hold_t0 == 0 and r._screen_ready(at.x, at.y, view * 0.5), "%s: it ends when the screen stands (%d)" % [view, n])
		r.update_view(at.x, at.y, view)
		t.check(r._hold_t0 == 0, "%s: and does not begin again" % view)
	r.clear()
	r.setup(w2)                                    # none of its land is made
	r.at_once()
	r.update_view(at.x, at.y, VIEW)
	t.check(r.cover != null and r.cover.covering(), "land not made yet: the cover hides it")
	r.clear()
	r.objects.ysort.queue_free()
	r.objects.queue_free()
	r.queue_free()
	Bake.reset()
	Ambient.view_biome = 0
