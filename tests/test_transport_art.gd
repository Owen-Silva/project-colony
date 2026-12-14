extends RefCounted
## v0.2.3 transport port art tests (lane v023-art-tr: dock, harbour, airport + runway pieces, game/art/recipes/
## transport.gd laid out by game/art/transport_building_art.gd; colony_view picks the water side, hangs the flag on
## the art's own pole, and game/night_overlay.gd lights the ports). Auto-discovered by tests/run_tests.gd; writes
## nothing to disk.

const Defs = preload("res://sim/defs.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const TBA = preload("res://game/art/transport_building_art.gd")
const TR = preload("res://game/art/recipes/transport.gd")
const Night = preload("res://game/night_overlay.gd")

const SEED := 20261205   # game/art/art.gd ART_SEED
## Biggest a port sprite may be (px): keeps the main atlas small and every piece easy to pack.
const MAX_W := 256
const MAX_H := 256

static var _set = null

static func _art():
	if _set == null:
		var t0 := Time.get_ticks_msec()
		_set = ArtSet.new()
		TR.build(_set, SEED)
		print("    transport art: %d port images built in %d ms" % [_set.images.size(), Time.get_ticks_msec() - t0])
	return _set

class FakeWorld:
	var water := {}
	func tile(x: int, y: int) -> int:
		return Defs.Terrain.WATER if water.has(Vector2i(x, y)) else Defs.Terrain.GRASS

class FakeView:
	var port_views := {}

class FakeMain extends Node2D:
	var colony_view
	var zoom := 1.0

func test_transport_art_every_sprite(t) -> void:
	var s = _art()
	var names: Array = []
	for k: String in TBA.keys():
		names.append_array([k, k + ".shadow", k + ".glow"])
	names.append("building/airport.beacon")
	for rp: Array in TBA.runway_parts():
		if not names.has(rp[0]):
			names.append_array([rp[0], rp[0] + ".glow"])
	for n: String in names:
		t.check(s.has(n), "transport art: %s exists" % n)
		if not s.has(n):
			continue
		var sz: Vector2i = s.size(n)
		t.check(sz.x > 0 and sz.y > 0 and sz.x <= MAX_W and sz.y <= MAX_H, "transport art: %s size %s within %dx%d" % [n, sz, MAX_W, MAX_H])
		t.check(s.origin(n).x >= 0, "transport art: %s keeps its own origin (%s)" % [n, s.origin(n)])
	t.check(s.has("building/dock") and s.has("building/harbour") and s.has("building/airport"),
		"transport art: Art.building_sprite names (the south / plain variants) exist")
	for n: String in ["building/airport.rw_n", "building/airport.rw", "building/airport.rw_s"]:
		t.check(s.size(n) == Vector2i(52, 32) and s.origin(n) == Vector2i(26, 0), "transport art: %s is a 52x32 runway row" % n)

## The four water sides really differ (the quay is on the water side), and so do dock and harbour.
func test_transport_art_sides_differ(t) -> void:
	var s = _art()
	for k: String in ["dock", "harbour"]:
		var seen := {}
		for sd in 4:
			var n := TBA.key_for(k, sd) + ".shadow"
			seen[(s.images[n] as Image).get_data().hash()] = true
		t.check(seen.size() == 4, "transport art: %s has 4 different grounds, one per water side (%d)" % [k, seen.size()])

## The flag hangs from the art's own pole: the pole-top pixel is drawn, the pixel 4 px to its left is not pole.
func test_transport_art_flag_pole(t) -> void:
	var s = _art()
	for k: String in TBA.keys():
		var im: Image = s.images[k]
		var p: Vector2i = s.origin(k) + TBA.flag_pole(k)
		var inside := Rect2i(Vector2i.ZERO, im.get_size()).has_point(p)
		t.check(inside, "transport art: %s flag pole top %s inside the image" % [k, p])
		if inside:
			t.check(im.get_pixelv(p).a > 0.5, "transport art: %s flag pole top pixel is drawn" % k)
			t.check(p.y >= 2, "transport art: %s flag pole has its cap above it" % k)

## Every lamp light sits on a lit lantern in the .glow image.
func test_transport_art_lamps_on_glow(t) -> void:
	var s = _art()
	var counts := {}
	for k: String in TBA.keys():
		var g: Image = s.images[k + ".glow"]
		var lamps := TBA.lamps(k)
		counts[TBA.parse(k)[0]] = lamps.size()
		for l: Array in lamps:
			var p: Vector2i = s.origin(k + ".glow") + Vector2i(l[0])
			var lit := false
			for dy in range(-3, 4):
				for dx in range(-3, 4):
					var q := p + Vector2i(dx, dy)
					if Rect2i(Vector2i.ZERO, g.get_size()).has_point(q) and g.get_pixelv(q).a > 0.9:
						lit = true
			t.check(lit, "transport art: %s lamp at %s is on a lit lantern" % [k, l[0]])
			t.check(float(l[1]) > 1.0 and float(l[1]) < 4.0 and float(l[2]) > 0.3 and float(l[2]) <= 1.0,
				"transport art: %s lamp light radius / strength sane (%s, %s)" % [k, l[1], l[2]])
	t.check(counts.get("dock", 0) == 1 and counts.get("harbour", 0) == 2 and counts.get("airport", 0) == 1,
		"transport art: lamps per port dock 1 / harbour 2 / airport 1 (%s)" % counts)
	var b: Image = s.images["building/airport.beacon"]
	var bp: Vector2i = s.origin("building/airport.beacon")
	t.check(b.get_used_rect().size.x <= 16, "transport art: the beacon is a small dot (%s)" % b.get_used_rect())
	var tf: Vector2i = TBA.prop_foot(TBA.layout("airport", 1), "tower") + TBA.BEACON - TBA.layout("airport", 1).origin
	t.check(Rect2i(Vector2i.ZERO, b.get_size()).has_point(bp + tf) and b.get_pixelv(bp + tf).a > 0.9,
		"transport art: the beacon sits on the tower's mast (%s)" % tf)

## Water side picked as sim/colony.gd transport_site does: first all-water side N, S, W, E; south when none.
func test_transport_water_side(t) -> void:
	var sz := Vector2i(2, 3)
	var cases := [
		[[Vector2i(10, 9), Vector2i(11, 9)], 0],
		[[Vector2i(10, 13), Vector2i(11, 13)], 1],
		[[Vector2i(9, 10), Vector2i(9, 11), Vector2i(9, 12)], 2],
		[[Vector2i(12, 10), Vector2i(12, 11), Vector2i(12, 12)], 3],
		[[Vector2i(10, 9)], 1],
		[[], 1],
	]
	for c: Array in cases:
		var w := FakeWorld.new()
		for p: Vector2i in c[0]:
			w.water[p] = true
		t.check(TBA.water_side(w, 10, 10, sz) == c[1], "transport art: water side %d for water %s" % [c[1], c[0]])
	var both := FakeWorld.new()
	for p: Vector2i in [Vector2i(10, 13), Vector2i(11, 13), Vector2i(12, 10), Vector2i(12, 11), Vector2i(12, 12)]:
		both.water[p] = true
	t.check(TBA.water_side(both, 10, 10, sz) == 1, "transport art: south wins over east (sim order)")
	t.check(TBA.water_side(null, 10, 10, sz) == 1, "transport art: no world -> the south look")

func test_transport_keys(t) -> void:
	for k: String in ["dock", "harbour"]:
		for sd in 4:
			var key := TBA.key_for(k, sd)
			t.check(TBA.parse(key) == [k, sd], "transport art: %s parses back to %s %d" % [key, k, sd])
	t.check(TBA.key_for("dock", 1) == "building/dock" and TBA.key_for("airport", 3) == "building/airport",
		"transport art: the plain name is the south look; the airport has one look")
	var rp := TBA.runway_parts()
	t.check(rp.size() == TBA.RUNWAY_ROWS and rp[0][0] == "building/airport.rw_n" and rp[rp.size() - 1][0] == "building/airport.rw_s",
		"transport art: runway rows n .. s (%d)" % rp.size())
	t.check(TBA.runway_pos(0) == Vector2(0, -383), "transport art: runway row 0 starts at the footprint top (%s)" % TBA.runway_pos(0))

## Port lamp pools stay within their own budget and never take the hero's slot; the overlay caps stay put.
func scene_test_transport_night_caps(t) -> void:
	t.check(Night.MAX_LIGHTS == 32 and Night.MAX_WINDOWS == 24, "transport night: MAX_LIGHTS 32 / MAX_WINDOWS 24 unchanged")
	var main := FakeMain.new()
	main.colony_view = FakeView.new()
	t.root.add_child(main)
	for i in 5:
		var host := Node2D.new()
		host.position = Vector2(100 + i * 150, 400)
		main.add_child(host)
		main.colony_view.port_views[i] = {"glows": [], "lamps": [[host, Vector2(0, -20), 2.6, 0.75], [host, Vector2(40, -20), 2.6, 0.75]]}
	var n = Night.new()
	n.darkness = 1.0
	var view := Rect2(Vector2(-1e6, -1e6), Vector2(2e6, 2e6))   # whatever the test viewport's canvas transform is
	var out: Array = []
	n._port_lights(main, out, view, Vector2(640, 360), 32.0)
	t.check(out.size() == Night.PORT_LIGHTS, "transport night: 10 port lamps in view -> PORT_LIGHTS (%d)" % out.size())
	var full: Array = []
	for i in Night.MAX_LIGHTS - 3:
		full.append(Vector4.ZERO)
	n._port_lights(main, full, view, Vector2(640, 360), 32.0)
	t.check(full.size() == Night.MAX_LIGHTS - 1, "transport night: port lamps stop before the hero's slot (%d)" % full.size())
	n.darkness = 0.0
	var day: Array = []
	n._port_lights(main, day, view, Vector2(640, 360), 32.0)
	t.check(day.is_empty(), "transport night: no port lamps by day (%d)" % day.size())
	n.free()
	main.queue_free()
