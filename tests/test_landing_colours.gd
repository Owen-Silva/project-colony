extends RefCounted
## The window that picks a landing place shows a planet that is not on the screen. Its ground there has the colours of that
## planet's OWN map: every landscape, every ground and the deep sea, in every palette, before and after its pictures are
## painted. It used to take the colours of the planet he stands on (an autumn wood was mud brown, its lakes light blue).

const Defs = preload("res://sim/defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const MapView = preload("res://game/map_view.gd")
const LandingPicker = preload("res://ui/landing_picker.gd")
const Look = preload("res://tests/planet_shore_look.gd")
const N := Defs.CHUNK_SIZE
const T = Defs.Terrain

## Every ground of every landscape of the set in one row of tiles each; the sea is deep in every second chunk.
class Ground:
	var ids: PackedByteArray
	var pals: PackedByteArray
	var gen = self
	var gen_ver := 2                    # as every planet in space (sim.gd: World.new(seed, 2, ...))
	func biome_set() -> PackedByteArray:
		return ids
	func planet_pal() -> PackedByteArray:
		return pals
	func tile(x: int, _y: int) -> int:
		return x % MapView.MAP_COLORS.size()
	func biome(_x: int, y: int) -> int:
		return ids[y % ids.size()]
	func passable(x: int, y: int) -> bool:       # as World.passable, no building stands here
		return Defs.is_passable(tile(x, y))
	func _tile2(x: int, y: int) -> int:          # as WorldGen._tile2: ground * 256 + landscape
		return tile(x, y) << 8 | biome(x, y)
	func ocean_deep_rect(x0: int, _y0: int, w: int, h: int) -> PackedByteArray:
		var out := PackedByteArray()
		out.resize(w * h)
		out.fill(x0 / N % 2)
		return out

class Found:
	var world = null
	var spots: Array = []
	var done := true
	func step() -> void:
		pass

class All:
	func is_explored(_x: int, _y: int) -> bool:
		return true

## What differs between the window's ground and `pal` (rows = biomes, columns = grounds): "" = nothing.
func _differs(pk, w, pal: Image) -> String:
	var bad := {}
	for cx in [4, 5, 6, 7]:
		var im: Image = pk._chunk(Vector2i(cx, 3))
		for y in N:
			for x in N:
				var tt: int = w.tile(cx * N + x, 0)
				if tt == T.WATER and cx % 2 == 1:
					tt = MapView.OCEAN_DEEP
				var b: int = w.biome(0, 3 * N + y)
				var want := pal.get_pixel(tt, b)
				if im.get_pixel(x, y).to_rgba32() != Color(want, 1.0).to_rgba32():
					bad["%d:%d" % [b, tt]] = true
	return "" if bad.is_empty() else "%d differ (landscape:ground): %s" % [bad.size(), ", ".join(bad.keys().slice(0, 8))]

## The planet's own small map, measured anew from the pictures on the screen.
func _own_map(w) -> Image:
	Bake.finish(Bake.begin_for(w))
	MapView._pal_known.clear()
	MapView._pal_planet = null
	for i in 2000:
		MapView.refresh_palette()
		if not MapView.palette_waits():
			break
	return MapView._palette_img.duplicate()

func scene_test_landing_colours_are_the_planets_own(t) -> void:
	Bake.reset()
	for b in [0, 1, 11]:
		t.check(MapView.planet_row(null, b) == MapView.palette_row_fallback(b), "no planet yet: landscape %d has its first colours" % b)
	Bake.recipes()
	var pals := [Params.pal_pack(1, 1, 1), Params.pal_pack(2, 2, 2), Params.pal_pack(0, 1, 3), 0]
	for turn in 2:
		for g in Look.GROUPS.size():
			var who := "set %d, turn %d" % [g, turn]
			var home = Bake.planet(PackedByteArray([1, 4, 11, 20]))
			MapView.refresh_palette()
			MapView._pal_known.clear()
			var w := Ground.new()
			w.ids = PackedByteArray(Look.GROUPS[g])
			for i in w.ids.size():
				w.pals.append(pals[(i + turn) % pals.size()])
			var f := Found.new()
			f.world = w
			var pk := LandingPicker.new()
			t.root.add_child(pk)
			pk.open({"to": 1, "planet": "There"}, f, All.new(), func(_x: int, _y: int) -> String: return "", [])
			# Nothing is painted yet: the colours a map of that planet starts with.
			var first := Image.create_empty(256, MapView.PAL_ROWS, false, Image.FORMAT_RGBA8)
			for i in w.ids.size():
				var row := MapView.palette_row_fallback(w.ids[i], w.pals[i])
				for k in row.size():
					first.set_pixel(k, w.ids[i], row[k])
				first.set_pixel(MapView.OCEAN_DEEP, w.ids[i], MapView._palette_img.get_pixel(MapView.OCEAN_DEEP, 0))
			for i in 3:
				pk._process(0.016)
			var d := _differs(pk, w, first)
			t.check(d == "", "%s: before it is painted: %s" % [who, d])
			t.check(not pk._known and not pk._tex.is_empty(), "%s: the ground is there, its colours are not final" % who)
			var drawn: Dictionary = pk._tex.duplicate()
			# Painted ahead, not on the screen: its real colours, and the screen keeps its own planet.
			Bake.begin_for(w)
			Bake.wait_tasks()
			for i in 2000:
				pk._process(0.016)
				if pk._known:
					break
			t.check(pk._known, "%s: its colours are measured" % who)
			t.check(is_same(Bake.current(), home), "%s: the planet on the screen stays" % who)
			for i in 20:
				pk._process(0.016)
			var late: Array = pk._chunks_in_view().filter(func(c): return is_same(pk._tex.get(c), drawn.get(c)))
			t.check(late.is_empty(), "%s: %d chunks in view still have the first colours" % [who, late.size()])
			var own := _own_map(w)
			d = _differs(pk, w, own)
			t.check(d == "", "%s: painted: %s" % [who, d])
			t.check(_differs(pk, w, first) != "", "%s: the real colours are not the first ones" % who)
			pk.close()
			pk.queue_free()
			w.gen = null                 # it points at itself
	Bake.reset()
	MapView._pal_planet = null

## The biomes' drawing scripts are not loaded yet (a start without the title screen): the window waits for them with the game
## running, a few scripts a frame, offers nothing until then, and ends with the ground it shows when they were there.
func scene_test_landing_window_waits_for_the_recipes(t) -> void:
	Bake.reset()
	var all: int = Bake.recipes().size()
	var w := Ground.new()
	w.ids = PackedByteArray(Look.GROUPS[0])
	for i in w.ids.size():
		w.pals.append(Params.pal_pack(1, 1, 1))
	var f := Found.new()
	f.world = w
	f.spots = [Vector2i(300, 200), Vector2i(900, 220)]
	var what := {"to": 1, "planet": "There"}
	var ask := func(_x: int, _y: int) -> String: return ""
	var pics: Array = []
	for cold in [false, true, true]:
		if cold:
			Bake._recipes = null
			Bake._tints.clear()
			Bake._lava.clear()
		var closed: bool = pics.size() == 2      # the last time it is closed and opened again in the middle
		var pk := LandingPicker.new()
		t.root.add_child(pk)
		pk.set_process(false)
		var had := 0 if cold else all
		var most := 0
		var tints := Bake._tints.size()
		var most_tints := 0
		var early := false
		var n := 0
		pk.open(what, f, All.new(), ask, [])
		while n < 3000:
			var now: int = Bake._got.size() if Bake._recipes == null else all
			most = maxi(most, now - had)
			had = now
			most_tints = maxi(most_tints, Bake._tints.size() - tints)
			tints = Bake._tints.size()
			if Bake._recipes == null or pk._world == null:
				early = early or not pk.looking() or not pk.ok_btn.disabled or not pk.spots.is_empty() or not pk._tex.is_empty()
			if closed and now > 0 and now < all:
				closed = false
				pk.close()
				t.check(not pk.is_open(), "closed in the middle")
				pk.open(what, f, All.new(), ask, [])
				continue
			if not pk.looking():
				break
			pk._process(0.016)
			OS.delay_msec(2)
			n += 1
		if cold:
			t.check(most > 0 and most <= Bake.GATHER, "%d of %d scripts in one frame, %d frames" % [most, all, n])
			t.check(most_tints == 1, "%d landscapes' colours in one frame" % most_tints)
			t.check(not early, "nothing is offered before they are there")
			t.check(not closed, "it was closed in the middle where it was to be")
		t.check(not pk.looking() and pk.spots == f.spots and pk.spot == f.spots[0], "then the places, the first one picked: %s" % [pk.spots])
		var im: Array = pk._chunks_in_view().map(func(c): return pk._chunk(c).get_data())
		pics.append(var_to_bytes(im).hex_encode().sha256_text())
		for i in 400:                                # a frame that drew ground for long enough leaves the words to the next one
			if not pk.lines.has(""):
				break
			pk._process(0.016)
		t.check(not im.is_empty() and pk.lines.size() == 2 and pk.lines.all(func(l): return l.ends_with(".")), "%d chunks, and a line about each place: %s" % [im.size(), pk.lines])
		pk.close()
		pk.free()
	t.check(pics[0] == pics[1] and pics[0] == pics[2], "the same ground however it was opened: %s" % [pics])
	w.gen = null
	Bake.reset()
